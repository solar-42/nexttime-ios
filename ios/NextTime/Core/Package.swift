// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NextTimeReleaseCore",
    platforms: [.macOS(.v14), .iOS(.v18)],
    products: [.library(name: "NextTimeReleaseCore", targets: ["NextTimeReleaseCore"])],
    targets: [
        .target(name: "NextTimeReleaseCore", resources: [.copy("Resources/fddm-validator.js"), .copy("Resources/Notices")]),
        .testTarget(name: "NextTimeReleaseCoreTests", dependencies: ["NextTimeReleaseCore"])
    ]
)
