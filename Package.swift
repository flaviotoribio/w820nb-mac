// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "W820NB",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "W820NBKit"),
        .executableTarget(name: "W820NB", dependencies: ["W820NBKit"]),
        .testTarget(name: "W820NBKitTests", dependencies: ["W820NBKit"]),
    ]
)
