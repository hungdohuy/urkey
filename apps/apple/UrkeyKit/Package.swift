// swift-tools-version: 6.0
// UrkeyKit: platform services for the Apple apps (ADR 0020, docs/architecture/native-apps.md §1).
// No SwiftUI/AppKit here except small #if-guarded adapters, so the iOS AutoFill extension
// (ADR 0022) can link it later. Apple frameworks only, no third-party packages (R-REL-3).
// Needs the Rust core first: `scripts/apple.sh build`.
import PackageDescription

let package = Package(
    name: "UrkeyKit",
    // Minimum OS versions (ADR 0020). Keep in sync with scripts/apple.sh.
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [
        .library(name: "UrkeyKit", targets: ["UrkeyKit"]),
    ],
    dependencies: [
        .package(path: "../UrkeyCore"),
    ],
    targets: [
        .target(
            name: "UrkeyKit",
            dependencies: [.product(name: "UrkeyCore", package: "UrkeyCore")]
        ),
        .testTarget(name: "UrkeyKitTests", dependencies: ["UrkeyKit"]),
    ],
    swiftLanguageModes: [.v6]
)
