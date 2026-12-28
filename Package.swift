// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LoongIsland",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LoongIsland", targets: ["LoongIsland"]),
        .executable(name: "LoongIslandBatteryHelper", targets: ["LoongIslandBatteryHelper"])
    ],
    targets: [
        .target(
            name: "BatteryShared",
            path: "Sources/Shared"
        ),
        .executableTarget(
            name: "LoongIsland",
            dependencies: ["BatteryShared"],
            path: "Sources/LoongIsland",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("Network"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "LoongIslandBatteryHelper",
            dependencies: ["BatteryShared"],
            path: "Sources/LoongIslandBatteryHelper",
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("IOKit"),
                .linkedFramework("Security")
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
