// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BobClip",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "BobClipCore", targets: ["BobClipCore"]),
        .library(name: "SelectionEngine", targets: ["SelectionEngine"]),
        .library(name: "ExtensionsRuntime", targets: ["ExtensionsRuntime"]),
        .library(name: "PlatformServices", targets: ["PlatformServices"]),
        .library(name: "PopupUISystem", targets: ["PopupUISystem"]),
        .library(name: "UISystem", targets: ["UISystem"]),
        .library(name: "AppShell", targets: ["AppShell"]),
        .executable(name: "BobClip", targets: ["BobClip"]),
        .executable(name: "BobClipSettings", targets: ["BobClipSettings"]),
        .executable(name: "BobClipEventMonitor", targets: ["BobClipEventMonitor"])
    ],
    targets: [
        .target(
            name: "BobClipCore",
            path: "Sources/BobClipCore"
        ),
        .target(
            name: "SelectionEngine",
            dependencies: ["BobClipCore"],
            path: "Sources/SelectionEngine"
        ),
        .target(
            name: "ExtensionsRuntime",
            dependencies: ["BobClipCore"],
            path: "Sources/ExtensionsRuntime"
        ),
        .target(
            name: "PlatformServices",
            dependencies: ["BobClipCore"],
            path: "Sources/PlatformServices"
        ),
        .target(
            name: "PopupUISystem",
            dependencies: ["BobClipCore"],
            path: "Sources/PopupUISystem"
        ),
        .target(
            name: "UISystem",
            dependencies: ["BobClipCore", "PopupUISystem"],
            path: "Sources/UISystem"
        ),
        .target(
            name: "AppShell",
            dependencies: [
                "BobClipCore",
                "SelectionEngine",
                "ExtensionsRuntime",
                "PlatformServices",
                "PopupUISystem"
            ],
            path: "Sources/AppShell"
        ),
        .executableTarget(
            name: "BobClip",
            dependencies: ["AppShell", "BobClipCore"],
            path: "Sources/BobClip"
        ),
        .executableTarget(
            name: "BobClipSettings",
            dependencies: ["UISystem", "PopupUISystem", "BobClipCore"],
            path: "Sources/BobClipSettings"
        ),
        .executableTarget(
            name: "BobClipEventMonitor",
            dependencies: ["BobClipCore"],
            path: "Sources/BobClipEventMonitor"
        ),
        .testTarget(
            name: "BobClipCoreTests",
            dependencies: ["BobClipCore"],
            path: "Tests/BobClipCoreTests"
        ),
        .testTarget(
            name: "SelectionEngineTests",
            dependencies: ["SelectionEngine", "BobClipCore"],
            path: "Tests/SelectionEngineTests"
        ),
        .testTarget(
            name: "ExtensionsRuntimeTests",
            dependencies: ["ExtensionsRuntime", "BobClipCore"],
            path: "Tests/ExtensionsRuntimeTests"
        ),
        .testTarget(
            name: "PlatformServicesTests",
            dependencies: ["PlatformServices", "BobClipCore"],
            path: "Tests/PlatformServicesTests"
        ),
        .testTarget(
            name: "UISystemTests",
            dependencies: ["UISystem", "PopupUISystem", "BobClipCore"],
            path: "Tests/UISystemTests"
        ),
        .testTarget(
            name: "BobClipIntegrationTests",
            dependencies: [
                "AppShell",
                "BobClipCore",
                "SelectionEngine",
                "ExtensionsRuntime",
                "PlatformServices",
                "PopupUISystem",
                "UISystem"
            ],
            path: "Tests/BobClipIntegrationTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
