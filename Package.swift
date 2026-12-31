// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Mouline",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "Sensors", linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "MoulineCore", dependencies: ["Sensors"]),
        .executableTarget(name: "Mouline", dependencies: ["MoulineCore"]),
        .testTarget(name: "MoulineCoreTests", dependencies: ["MoulineCore"]),
    ]
)
