// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Screenshot",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .executable(name: "Screenshot", targets: ["Screenshot"]),
        .library(name: "ScreenshotCore", targets: ["ScreenshotCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/soffes/HotKey.git", from: "0.2.1")
    ],
    targets: [
        .target(
            name: "ScreenshotCore",
            dependencies: [
                .product(name: "HotKey", package: "HotKey")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "Screenshot",
            dependencies: ["ScreenshotCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "ScreenshotTests",
            dependencies: ["ScreenshotCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
