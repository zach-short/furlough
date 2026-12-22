import Foundation

extension AnchorProfile {
    enum TagReading: Equatable {
        case weigh(PairedTag)
        case drop(PairedTag)
        case pairFirst(Data)
        case pairAnother(Data)
        case refused(String)
    }

    func reading(of scanned: Data) -> TagReading {
        if let matched = tag(matching: scanned) {
            if isAnchored { return .weigh(matched) }
            guard hasSomethingToHold else { return .refused("Choose what the anchor holds first.") }
            return .drop(matched)
        }
        if let refusal = pairingRefusal { return .refused(refusal) }
        return isPaired ? .pairAnother(scanned) : .pairFirst(scanned)
    }

    var pairingRefusal: String? {
        if isAnchored { return "Unanchor first." }
        if !canPairMore { return "\(Furlough.maxAnchorTags) tags is the limit. Forget one to pair another." }
        return nil
    }
}
