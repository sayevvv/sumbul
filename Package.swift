// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MyNotch",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "MyNotch", targets: ["MyNotch"])
    ],
    targets: [
        .executableTarget(
            name: "MyNotch",
            path: "Sources/MyNotch",
            resources: [
                .copy("Resources/Companion"),
                .copy("Resources/Fonts")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "MyNotchTests",
            dependencies: ["MyNotch"],
            path: "Tests/MyNotchTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
