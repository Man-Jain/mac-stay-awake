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
        ),
        .executable(
            name: "stay-awake-fan",
            targets: ["StayAwakeFanHelper"]
        )
    ],
    targets: [
        .target(
            name: "StayAwakeSMC",
            path: "Sources/StayAwakeSMC",
            linkerSettings: [
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "StayAwakeFanHelper",
            dependencies: ["StayAwakeSMC"],
            path: "Sources/StayAwakeFanHelper"
        ),
        .executableTarget(
            name: "StayAwakeApp",
            dependencies: ["StayAwakeSMC"],
            path: "Sources/StayAwakeApp",
            linkerSettings: [
                .linkedFramework("IOKit")
            ]
        )
    ]
)
