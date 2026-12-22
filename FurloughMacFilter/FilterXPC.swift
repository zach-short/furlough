import Foundation

enum FilterXPC {
    static let extensionID = "com.zachshort.furlough.mac.filter"
    /// macOS requires the Mach service name start with one of the extension's App Groups, hence the team prefix.
    static let serviceName = "X9V4L6HR2R.com.zachshort.furlough.filter"
}

@objc protocol FilterListening {
    func blocked(host: String, in app: String)
}

@objc protocol FilterControl {
    func hello(reply: @escaping @Sendable (Bool) -> Void)
}
