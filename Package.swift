// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "W820NBPlus",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "W820NBPlusKit"),
        .executableTarget(name: "W820NBPlus", dependencies: ["W820NBPlusKit"]),
        .testTarget(name: "W820NBPlusKitTests", dependencies: ["W820NBPlusKit"]),
    ]
)
