/// One of the dashcam's two cameras, identified by the letter before the file extension.
public enum Camera: String, CaseIterable, Codable, Hashable, Sendable {
    case a = "A"
    case b = "B"

    public var opposite: Camera {
        self == .a ? .b : .a
    }
}
