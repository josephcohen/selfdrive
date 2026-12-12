// swift-tools-version: 6.0
// SelfDriveCore: the feedback models, the Changelog screen's sorting, and the bundled
// changelog's rules. Foundation only (no SwiftUI, no network client), so `swift test` runs on
// any Mac and on Linux. An app adds it as a local package: path `selfdrive/apple/SelfDriveCore`.
import PackageDescription

let package = Package(
    name: "SelfDriveCore",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "SelfDriveCore", targets: ["SelfDriveCore"])],
    targets: [
        .target(name: "SelfDriveCore", swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "SelfDriveCoreTests", dependencies: ["SelfDriveCore"], swiftSettings: [.swiftLanguageMode(.v6)]),
    ]
)
