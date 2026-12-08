// swift-tools-version: 6.2

import Foundation
import PackageDescription

// Temporary local package replacing integration of AVS via Carthage
let package = Package(
    name: "WireAVS",
    platforms: [.iOS(.v17), .macOS(.v12)],
    products: [
        .library(
            name: "WireAVS",
            targets: ["WireAVS"]
        )
    ],
    dependencies: [],
    targets: [
        .binaryTarget(
            name: "WireAVS",
<<<<<<< HEAD
            url: "https://github.com/wireapp/wire-avs/releases/download/10.6.19/avs.xcframework.zip",
            checksum: "4f6b3e8293e658b0ee73c70477da9d9cdb3b45768a6acf95273576499d4cbc1f"
=======
            url: "https://github.com/wireapp/wire-avs/releases/download/10.5.53/avs.xcframework.zip",
            checksum: "cd14e779a63109cfb6f3236ccae05658340d2f205cd9700199b18e3f2d3baf5f"
>>>>>>> 050c43c474 (chore: bump AVS to 10.5.53 - WPB-25897 🍒 (#5673))
        )
    ]
)
