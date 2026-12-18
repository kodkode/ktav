public struct UTType: Hashable {
    public init?(_ identifier: String) {}
    init() {}
    public func conforms(to: UTType) -> Bool { false }
    public static let rtf = UTType(), rtfd = UTType(), flatRTFD = UTType(), html = UTType(), plainText = UTType(), pdf = UTType(), image = UTType()
}
