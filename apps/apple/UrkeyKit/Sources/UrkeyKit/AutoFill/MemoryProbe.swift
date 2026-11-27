import Foundation
#if os(iOS)
import os
#endif

/// How much memory this process may still use. The AutoFill extension asks before it starts the
/// 64 MiB password hashing, so the system never kills it in the middle of an unlock (ios-app.md §6.3).
public protocol MemoryProbe: Sendable {
    func availableBytes() -> UInt64
}

/// The real probe: `os_proc_available_memory()` on iOS (the extension's limit is not documented).
/// Other platforms have no such limit and report plenty.
public struct LiveMemoryProbe: MemoryProbe {
    public init() {}

    public func availableBytes() -> UInt64 {
        #if os(iOS)
        UInt64(max(os_proc_available_memory(), 0))
        #else
        UInt64.max
        #endif
    }
}
