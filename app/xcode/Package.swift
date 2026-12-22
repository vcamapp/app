// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "VCam",
    defaultLocalization: "en",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "VCam", targets: ["VCamUI", "VCamMedia", "VCamBridge"]),
        .library(name: "VCamCamera", targets: ["VCamCamera"]),

        .library(name: "VCamDefaults", targets: ["VCamDefaults"]),
        .library(name: "VCamMotionV1", targets: ["VCamMotionV1"]),
        .library(name: "VCamTracking", targets: ["VCamTracking"]),
        .library(name: "VCamTrackingCore", targets: ["VCamTrackingCore"]),
        .library(name: "VCamEntity", targets: ["VCamEntity"]),
        .library(name: "VCamLogger", targets: ["VCamLogger"]),
        .library(name: "VCamLibrary", targets: ["VCamLibrary"]),
        .library(name: "VCamControl", targets: ["VCamControl"]),
        .library(name: "VCamTextDesign", targets: ["VCamTextDesign"]),
        .library(name: "VCamTextDesignKit", targets: ["VCamTextDesignKit"]),
        .library(name: "FoundationCompat", targets: ["FoundationCompat"]),

        .library(name: "VCamStub", targets: ["VCamStub"]),
    ],
    dependencies: [
        .package(url: "https://github.com/tattn/VRMKit", branch: "main"),
        // Stands in for `simd`: `simd` itself on Apple platforms, the same types and functions elsewhere
        .package(url: "https://github.com/tattn/swift-simd-compat", from: "0.1.0"),
    ],
    targets: [
        .target(name: "VCamUI", dependencies: [
            "VCamTracking", "VCamCamera", "VCamData", "VCamBridge", "VCamControl", "VCamRemoteControl", "VCamTextDesignKit",
        ], resources: [
            .process("Resources"),
        ]),
        .target(name: "VCamControl", dependencies: ["VCamData", "VCamBridge", "VCamEntity", "VCamLogger", "VCamTrackingCore"]),
        .target(name: "VCamRemoteControl", dependencies: ["VCamControl", "VCamData", "VCamBridge", "VCamEntity", "VCamLogger", "VCamTrackingCore"], resources: [
            .copy("Resources/openrpc.json"),
        ]),
        .target(name: "VCamData", dependencies: ["VCamBridge", "VCamEntity", "VCamLibrary", "VCamLogger", "VCamTrackingCore"]),
        // Builds off Apple platforms too (without the settings in UserDefaults), so other apps can share the avatar types
        .target(name: "VCamEntity", dependencies: [
            "FoundationCompat",
            .target(name: "VCamDefaults", condition: .when(platforms: [.macOS, .iOS])),
            .product(name: "SIMDCompat", package: "swift-simd-compat"),
        ]),
        .target(name: "VCamMedia", dependencies: ["VCamEntity", "VCamLogger"]),
        .target(name: "VCamBridge", dependencies: ["VCamEntity", "VCamMotionV1", "VCamTrackingCore"]),
        .target(name: "VCamTracking", dependencies: ["VCamTrackingCore", "VCamCamera", "VCamMotionV1"]),
        // Platform-independent tracking math shared with other apps
        .target(name: "VCamTrackingCore", dependencies: [
            "FoundationCompat", "VCamEntity", "VCamMotionV1", "VCamLogger", .product(name: "SIMDCompat", package: "swift-simd-compat"),
        ]),
        .target(name: "VCamMotionV1", dependencies: ["FoundationCompat", .product(name: "SIMDCompat", package: "swift-simd-compat")]),
        // The look of styled text and where its lines go, platform-independent so every app lays text out the same
        .target(name: "VCamTextDesign", dependencies: [.product(name: "SIMDCompat", package: "swift-simd-compat")]),
        // Draws VCamTextDesign with Core Text
        .target(name: "VCamTextDesignKit", dependencies: ["VCamTextDesign"]),
        .target(name: "VCamCamera", dependencies: ["VCamMedia", "VCamData", "VCamLogger"]),

        // Keeps imported items in a directory each with their settings, platform-independent so every app stores them the same
        .target(name: "VCamLibrary", dependencies: ["FoundationCompat", "VCamLogger"]),
        .target(name: "VCamLogger", dependencies: ["FoundationCompat"]),
        .target(name: "VCamDefaults", dependencies: []),
        // Stands in for `Foundation` in the targets that build off Apple platforms too: `Foundation` itself on Apple
        // platforms, only its essentials elsewhere
        .target(name: "FoundationCompat", dependencies: []),

        .target(name: "VCamStub", dependencies: ["VCamUI"]),

        // Stands in for the renderer in the tests of what talks to the avatar
        .target(name: "VCamBridgeTesting", dependencies: ["VCamBridge"], path: "Tests/VCamBridgeTesting"),

        .testTarget(name: "VCamEntityTests", dependencies: ["VCamEntity"]),
        .testTarget(name: "VCamUITests", dependencies: ["VCamUI"]),
        .testTarget(name: "VCamControlTests", dependencies: ["VCamControl", "VCamBridge", "VCamBridgeTesting"]),
        .testTarget(name: "VCamRemoteControlTests", dependencies: ["VCamRemoteControl", "VCamBridge", "VCamBridgeTesting"]),
        .testTarget(name: "VCamDataTests", dependencies: ["VCamData"]),
        .testTarget(name: "VCamLibraryTests", dependencies: ["VCamLibrary"]),
        .testTarget(name: "VCamTrackingTests", dependencies: ["VCamTracking", "VCamTrackingCore", "VCamBridgeTesting"]),
        .testTarget(name: "VCamCameraTests", dependencies: ["VCamCamera", "VCamMedia"]),
        .testTarget(name: "VCamTextDesignTests", dependencies: ["VCamTextDesign", "FoundationCompat"]),
        .testTarget(name: "VCamTextDesignKitTests", dependencies: ["VCamTextDesignKit"]),
    ],
    swiftLanguageModes: [.v6]
)

let isThree = Context.environment["VCAM_VARIANT"] != "2"

if isThree {
    package.dependencies.append(
        .package(url: "https://github.com/tattn/swift-vroid-sdk", from: "0.2.0")
    )
    // The platform-neutral part of the VRoid Hub integration (session, paging,
    // conditions of use, 3D preview) is shared with the iOS app as a product
    package.products.append(
        .library(name: "VCamVRoidHubCore", targets: ["VCamVRoidHubCore"])
    )
    package.targets.append(contentsOf: [
        .target(name: "VCamVRoidHubCore", dependencies: [
            "VCamEntity",
            .product(name: "VRoidSDK", package: "swift-vroid-sdk"),
            .product(name: "VRMRealityKit", package: "VRMKit"),
        ], resources: [
            .process("Resources"),
        ]),
        .target(name: "VCamVRoidHub", dependencies: [
            "VCamVRoidHubCore",
            "VCamData",
            "VCamEntity",
            "VCamLogger",
            .product(name: "VRoidSDK", package: "swift-vroid-sdk"),
        ], resources: [
            .process("Resources"),
        ]),
    ])
}

for target in package.targets {
    var swiftSettings = (target.swiftSettings ?? []) + [
        .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
        .enableUpcomingFeature("InferIsolatedConformances"),
    ]

    if isThree {
        swiftSettings.append(contentsOf: [
            .define("FEATURE_3"),
        ])
    } else {
        swiftSettings.append(contentsOf: [
            .define("ENABLE_ACCOUNT"),
        ])
    }

    target.swiftSettings = swiftSettings
}

if isThree {
    if let vcamDataTarget = package.targets.first(where: { $0.name == "VCamData" }) {
        vcamDataTarget.dependencies.append(contentsOf: [
            .product(name: "VRMKit", package: "VRMKit"),
        ])
    }
    if let vcamUITarget = package.targets.first(where: { $0.name == "VCamUI" }) {
        vcamUITarget.dependencies.append("VCamVRoidHub")
    }
}
