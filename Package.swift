// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "nokey",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "nokey", targets: ["nokey"])],
    targets: [
        .target(name: "NokeyCore"),
        .executableTarget(name: "nokey", dependencies: ["NokeyCore"]),
        .testTarget(name: "NokeyCoreTests", dependencies: ["NokeyCore"])
    ]
)
