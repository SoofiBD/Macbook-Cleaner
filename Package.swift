// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CleanMac",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "CleanMacApp", targets: ["CleanMacApp"]),
        .executable(name: "cleanmac", targets: ["cleanmac"]),
    ],
    targets: [
        .target(name: "CleanCore"),
        .executableTarget(name: "CleanMacApp", dependencies: ["CleanCore"]),
        .executableTarget(name: "cleanmac", dependencies: ["CleanCore"]),
        .testTarget(name: "CleanCoreTests", dependencies: ["CleanCore"]),
    ]
)
