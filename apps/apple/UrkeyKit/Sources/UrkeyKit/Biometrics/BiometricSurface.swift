import Foundation
import LocalAuthentication
#if os(macOS)
import LocalAuthenticationEmbeddedUI
#endif

/// Where a biometric question is shown inside our own window instead of a second, system one (ADR 0030).
/// On the Mac `view` is Apple's embedded Touch ID view. It is made together with the context: a question
/// asked on a context without its view would open the system window. For one question at a time; after
/// `cancel()` it cannot be used again.
public final class BiometricSurface: @unchecked Sendable {   // LAContext may be used from any thread
    public let context: LAContext
    private let lock = NSLock()
    private var cancelled = false

    #if os(macOS)
    @MainActor public let view: LAAuthenticationView
    #endif

    @MainActor public init() {
        context = LAContext()
        #if os(macOS)
        view = LAAuthenticationView(context: context, controlSize: .regular)
        #endif
    }

    /// Ends a waiting question; it counts as cancelled.
    public func cancel() {
        lock.withLock { cancelled = true }
        context.invalidate()
    }

    public var isCancelled: Bool { lock.withLock { cancelled } }
}
