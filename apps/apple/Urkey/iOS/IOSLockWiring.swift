#if os(iOS)
import UrkeyKit

/// The iOS auto-lock sources (R-IOS-6). `AppBootstrap` hands them to the `AutoLock`; the scene
/// forwards `scenePhase` and the device-lock notification to them (UrkeyApp-iOS.swift). They live
/// in app code, not in UrkeyKit, so the AutoFill extension can link UrkeyKit without UIApplication.
@MainActor
enum IOSLockWiring {
    static let idle = BackgroundIdleSource()
    static let events = ForwardedLockEvents()
}
#endif
