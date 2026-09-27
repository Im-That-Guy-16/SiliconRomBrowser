// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "GameBrowser",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "GameBrowser", targets: ["GameBrowser"])
    ],
    targets: [
        .executableTarget(
            name: "GameBrowser",
            path: "Sources/GameBrowser",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "GameBrowserTests",
            dependencies: ["GameBrowser"],
            path: "Tests/GameBrowserTests",
            resources: [
                .copy("Fixtures")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
