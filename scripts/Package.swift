// swift-tools-version: 5.10

import PackageDescription

// How to add/update packages?
//
// 1. Go to GitHub repository, the latest release.
// 2. Copy url of <*.artifactbundle.zip> and enter here as 'url'.
// 3. Download <*.artifactbundle.zip>, open terminal, go to the folder like '~/Downloads/'.
// 4. Run 'swift package compute-checksum <*.artifactbundle.zip>', copy the checksum and enter here as 'checksum'.
// 5. Save this file.
// 6. Go to repository './scripts/'.
// 7. Run `swift package update` to fetch new artifacts.

let package = Package(
    name: "Scripts",
    targets: [
        .executableTarget(
            name: "TrimStringCatalogs",
            path: "./TrimStringCatalogs",
            exclude: ["./Tests.swift", "./TestResources"],
            sources: ["./main.swift"]
        ),
        .testTarget(
            name: "TrimStringCatalogsTests",
            dependencies: ["TrimStringCatalogs"],
            path: "./TrimStringCatalogs",
            exclude: ["./main.swift"],
            sources: ["./Tests.swift"],
            resources: [
                .copy("./TestResources/Trimmed_xcstrings"),
                .copy("./TestResources/Untrimmed_xcstrings")
            ]
        ),

        .binaryTarget(
            name: "LicensePlist",
            url: "https://github.com/mono0926/LicensePlist/releases/download/3.28.3/LicensePlistBinary-macos.artifactbundle.zip",
            checksum: "549883d24dbe2fbfd4c4ad47ad378db4fc35792d0a873fdcf5d2272fa78d423c"
        ),
        .binaryTarget(
            name: "SwiftLintBinary",
            url: "https://github.com/realm/SwiftLint/releases/download/0.65.1/SwiftLintBinary.artifactbundle.zip",
            checksum: "c3a1d77647ca18c1b7e9be7dbc6cd4490d26422f28814b76370244ff61970869"
        ),
        .binaryTarget(
            name: "swiftformat",
            url: "https://github.com/nicklockwood/SwiftFormat/releases/download/0.64.7/swiftformat.artifactbundle.zip",
            checksum: "44b9cacf63d3a7d1610ad03b3b0556514df70bdcc6ba24cd9b3abad345c957f1"
        )
    ]
)
