// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "StayAwakeApp",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "StayAwake",
            targets: ["StayAwakeApp"]
        )
    ],
    targets: [
        .executableTarget(
            name: "StayAwakeApp",
            path: "Sources/StayAwakeApp"
        )
    ]
)
