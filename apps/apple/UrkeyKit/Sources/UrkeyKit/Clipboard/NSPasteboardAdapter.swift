#if os(macOS)
import AppKit

/// `NSPasteboard` with the concealed-type marker (design §4.13). Clipboard managers that honour
/// `org.nspasteboard.ConcealedType` (nspasteboard.org) do not record or show the value.
@MainActor
public struct NSPasteboardAdapter: SystemPasteboard {
    public static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    public var changeCount: Int { pasteboard.changeCount }

    public func writeConcealed(_ value: String) -> Int {
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, Self.concealedType], owner: nil)
        pasteboard.setString(value, forType: .string)
        pasteboard.setData(Data(), forType: Self.concealedType)
        return pasteboard.changeCount
    }

    public func clear() { pasteboard.clearContents() }
}
#endif
