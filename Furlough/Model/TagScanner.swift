import CoreNFC
import Foundation

final class TagScanner: NSObject, NFCTagReaderSessionDelegate, @unchecked Sendable {
    enum ScanError: LocalizedError, Equatable {
        case unavailable
        case cancelled
        case timedOut
        case failed(String)

        var isQuiet: Bool { self == .cancelled || self == .timedOut }

        var errorDescription: String? {
            switch self {
            case .unavailable: "NFC is not available on this device."
            case .cancelled: "Cancelled."
            case .timedOut: "The reader stopped listening."
            case .failed(let message): message
            }
        }
    }

    static var isAvailable: Bool { NFCTagReaderSession.readingAvailable }

    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, any Error>?
    private var session: NFCTagReaderSession?

    /// Shows the system NFC sheet with `prompt` and returns the first tag's identifier. Ends
    /// any scan already in flight first: Core NFC allows only one session at a time, and the
    /// Anchor screen arms one automatically, so a later button tap must be able to take the
    /// reader back.
    func scan(prompt: String) async throws -> Data {
        guard Self.isAvailable else { throw ScanError.unavailable }
        cancel()
        return try await withCheckedThrowingContinuation { continuation in
            guard let started = NFCTagReaderSession(pollingOption: [.iso14443, .iso15693], delegate: self, queue: nil) else {
                continuation.resume(throwing: ScanError.unavailable)
                return
            }
            lock.withLock {
                self.continuation = continuation
                self.session = started
            }
            started.alertMessage = prompt
            started.begin()
        }
    }

    func cancel() {
        let running = lock.withLock { () -> NFCTagReaderSession? in
            let current = session
            session = nil
            return current
        }
        running?.invalidate()
        finish(.failure(ScanError.cancelled))
    }

    private func finish(_ result: Result<Data, any Error>) {
        let pending = lock.withLock { () -> CheckedContinuation<Data, any Error>? in
            let current = continuation
            continuation = nil
            session = nil
            return current
        }
        pending?.resume(with: result)
    }

    // MARK: NFCTagReaderSessionDelegate

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: any Error) {
        switch (error as? NFCReaderError)?.code {
        case .readerSessionInvalidationErrorUserCanceled:
            finish(.failure(ScanError.cancelled))
        case .readerSessionInvalidationErrorSessionTimeout,
             .readerSessionInvalidationErrorSessionTerminatedUnexpectedly:
            finish(.failure(ScanError.timedOut))
        default:
            finish(.failure(ScanError.failed(error.localizedDescription)))
        }
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let tag = tags.first else { return }
        let identifier: Data
        switch tag {
        case .miFare(let mifare): identifier = mifare.identifier
        case .iso7816(let iso): identifier = iso.identifier
        case .iso15693(let iso): identifier = iso.identifier
        case .feliCa(let felica): identifier = felica.currentIDm
        @unknown default: identifier = Data()
        }
        guard !identifier.isEmpty else {
            session.invalidate(errorMessage: "Could not read that tag.")
            return
        }
        session.alertMessage = "Tag read."
        session.invalidate()
        finish(.success(identifier))
    }
}
