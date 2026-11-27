import Foundation

/// Owns a heap buffer holding a password, Secret Key or key seed, and wipes it in `deinit`.
///
/// This is the only Swift type that carries such secrets into the Rust core (design §1.1, §1.4).
/// It is immutable after `init`, so it is safely `Sendable`. It has no `CustomStringConvertible`
/// and an empty `customMirror`, so `print`, `dump` and string interpolation never show the bytes
/// (the Swift form of owner decision O-2). It does not stop copies made by the caller before it
/// was created (for example a `String` typed into a text field); view models convert at once and
/// clear the source.
public final class SecretBytes: @unchecked Sendable, CustomReflectable {
    private let pointer: UnsafeMutableRawPointer
    public let count: Int
    private let wipeHook: (@Sendable (UnsafeRawBufferPointer) -> Void)?

    /// Copies `data` into a fresh buffer. The caller should overwrite its own copy.
    public convenience init(_ data: Data) {
        self.init(data, wipeHook: nil)
    }

    /// For passwords typed by the user. The `String` itself cannot be wiped; see the type docs.
    public convenience init(utf8 string: String) {
        self.init(Data(string.utf8), wipeHook: nil)
    }

    /// `wipeHook` runs after the buffer is zeroed and before it is freed (tests only).
    init(_ data: Data, wipeHook: (@Sendable (UnsafeRawBufferPointer) -> Void)?) {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(data.count, 1), alignment: 1)
        data.withUnsafeBytes { source in
            if let base = source.baseAddress { buffer.copyMemory(from: base, byteCount: data.count) }
        }
        pointer = buffer
        count = data.count
        self.wipeHook = wipeHook
    }

    deinit {
        // memset_s is not optimised away, unlike a plain memset before a free.
        _ = memset_s(pointer, max(count, 1), 0, max(count, 1))
        wipeHook?(UnsafeRawBufferPointer(start: pointer, count: count))
        pointer.deallocate()
    }

    /// Calls `body` with a `Data` that views the buffer without copying it. Do not keep the
    /// `Data` (or copies of it) beyond the call.
    public func withData<R>(_ body: (Data) throws -> R) rethrows -> R {
        let view = Data(bytesNoCopy: pointer, count: count, deallocator: .none)
        return try body(view)
    }

    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}
