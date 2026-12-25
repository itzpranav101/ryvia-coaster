// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Coaster",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "Coaster", targets: ["Coaster"]),
        .library(name: "CoasterKit", targets: ["CoasterKit"]),
        .library(name: "CoasterSmart", targets: ["CoasterSmart"]),
        .library(name: "CoasterRemote", targets: ["CoasterRemote"]),
    ],
    targets: [
        .target(name: "CoasterKit"),
        .target(name: "CoasterSmart", dependencies: ["CoasterKit"]),
        .target(name: "CoasterRemote", dependencies: ["CoasterKit"]),
        .executableTarget(name: "Coaster", dependencies: ["CoasterKit"]),
        .testTarget(name: "CoasterKitTests", dependencies: ["CoasterKit"]),
        .testTarget(name: "CoasterRemoteTests", dependencies: ["CoasterRemote", "CoasterKit"]),
        .testTarget(name: "CoasterSmartTests", dependencies: ["CoasterSmart", "CoasterKit"]),
    ],
    swiftLanguageModes: [.v6]
)
