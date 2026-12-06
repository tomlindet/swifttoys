// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PowerToys",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .executable(name: "PowerToys", targets: ["PowerToys"]),
        .library(name: "PowerToysCore", targets: ["PowerToysCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/soffes/HotKey.git", from: "0.2.1")
    ],
    targets: [
        .target(
            name: "PowerToysCore",
            dependencies: [
                .product(name: "HotKey", package: "HotKey")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "PowerToys",
            dependencies: ["PowerToysCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "PowerToysTests",
            dependencies: ["PowerToysCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
