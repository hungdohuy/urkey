// swift-tools-version: 6.0
// urkey core for the Apple apps (ADR 0019, ADR 0020).
// Build the binary target and the generated bindings first: `scripts/apple.sh build`.
import PackageDescription

let package = Package(
    name: "UrkeyCore",
    // Minimum OS versions (ADR 0020). Keep in sync with scripts/apple.sh.
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [
        .library(name: "UrkeyCore", targets: ["UrkeyCore"]),
    ],
    targets: [
        // Rust core (crates/apple-ffi) as a static library per platform. Generated, git-ignored.
        .binaryTarget(name: "UrkeyFFI", path: "Frameworks/UrkeyFFI.xcframework"),
        // Generated UniFFI Swift bindings (Sources/UrkeyCore/Generated) plus hand-written helpers.
        .target(name: "UrkeyCore", dependencies: ["UrkeyFFI"]),
        .testTarget(name: "UrkeyCoreTests", dependencies: ["UrkeyCore"]),
    ],
    swiftLanguageModes: [.v6]
)
