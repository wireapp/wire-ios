// swift-tools-version: 6.0

import PackageDescription

let WireTestingPackage = Target.Dependency.product(name: "WireTestingPackage", package: "WireFoundation")

let package = Package(
    name: "WireMessaging",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v12)],
    products: [
        .library(name: "WireMessagingDomain", targets: ["WireMessagingDomain"]),
        .library(name: "WireMessagingAssembly", targets: ["WireMessagingAssembly"]),
        .library(name: "WireMessagingUI", targets: ["WireMessagingUI"])
    ],
    dependencies: [
        .package(url: "https://github.com/pydio/cells-sdk-swift.git", from: "0.1.1-alpha17"),
        // Pinned: newer versions depend on smithy-swift's SmithyCodeGeneratorPlugin,
        // which fails Xcode's build plugin validation on CI.
        .package(url: "https://github.com/awslabs/aws-sdk-swift.git", exact: "1.6.113"),
        // Pinned: swift-log is only used transitively (aws-sdk-swift, async-http-client, CocoaLumberjack, ...).
        // From 1.17.0 it uses the `@nonexhaustive` attribute, which Swift 6.2 (Xcode 26.1.1) can't compile.
        .package(url: "https://github.com/apple/swift-log", exact: "1.16.2"),
        // Pinned: swift-crypto is only used transitively (swift-certificates, swift-nio-extras, ...).
        // From 5.0.0 it uses the `@nonexhaustive` attribute, which Swift 6.2 (Xcode 26.1.1) can't compile.
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "4.5.2"),
        .package(url: "https://github.com/apple/swift-collections.git", from: "1.1.4"),
        .package(name: "WireFoundation", path: "../WireFoundation"),
        .package(path: "../WirePlugins"),
        .package(path: "../WireLogging"),
        .package(name: "WireUI", path: "../WireUI"),
        .package(path: "../WireData"),
        .package(path: "../WireAnalytics")
    ],
    targets: [
        .target(
            name: "WireMessagingDomain",
            dependencies: [
                .product(name: "CellsSDK", package: "cells-sdk-swift"),
                "WireFoundation",
                "WireLogging",
                "WireAnalytics"
            ]
        ),
        .target(
            name: "WireMessagingData",
            dependencies: [
                "WireData",
                "WireMessagingDomain",
                "WireLogging",
                .product(name: "AWSS3", package: "aws-sdk-swift"),
                .product(name: "CellsSDK", package: "cells-sdk-swift"),
                .product(name: "Collections", package: "swift-collections")
            ]
        ),
        .target(
            name: "WireMessagingAssembly",
            dependencies: [
                "WireMessagingDomain",
                "WireMessagingUI",
                "WireMessagingData"
            ]
        ),
        .target(
            name: "WireMessagingUI",
            dependencies: [
                "WireMessagingDomain",
                "WireMessagingDomainSupport",
                .product(name: "WireDesign", package: "WireUI"),
                .product(name: "WireReusableUIComponents", package: "WireUI"),
                .product(name: "WireAccountImageUI", package: "WireUI"),
                .product(name: "WireUtilitiesPackage", package: "WireFoundation"),
                "WireFoundation"
            ],
            plugins: [.plugin(name: "SwiftGenPlugin", package: "WirePlugins")]
        ),
        .target(
            name: "WireMessagingDomainSupport",
            dependencies: [
                "WireMessagingDomain",
                "WireMessagingData"
            ],
            plugins: [.plugin(name: "SourceryPlugin", package: "WirePlugins")]
        ),
        .testTarget(
            name: "WireMessagingTests",
            dependencies: [
                "WireMessagingData",
                "WireMessagingUI",
                "WireMessagingDomainSupport",
                .product(name: "WireDesign", package: "WireUI"),
                .product(name: "WireFoundationSupport", package: "WireFoundation"),
                "WireFoundation"
            ],
            resources: [
                .process("Resources/TestFiles/")
            ]
        ),
    ]
)

for target in package.targets {
    if target.isTest {
        target.dependencies += [WireTestingPackage]
    }
}

for target in package.targets {
    target.swiftSettings = (target.swiftSettings ?? []) + [
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("ExistentialAny")
    ]
}
