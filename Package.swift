// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Nabiz",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Sensors", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "Nabiz", dependencies: ["Sensors"])
    ]
)
