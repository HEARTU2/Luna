// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Luna",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Luna", targets: ["LunaApp"]),
        .executable(name: "luna-inspect", targets: ["LunaInspect"]),
    ],
    targets: [
        .target(name: "LunaCore"),
        .executableTarget(name: "LunaApp", dependencies: ["LunaCore"], exclude: ["Info.plist"]),
        .executableTarget(name: "LunaInspect", dependencies: ["LunaCore"]),
        .testTarget(name: "LunaCoreTests", dependencies: ["LunaCore"]),
    ]
)
