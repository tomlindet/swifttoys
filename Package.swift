// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwiftToys",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .executable(name: "SwiftToys", targets: ["SwiftToys"]),
        .library(name: "SwiftToysCore", targets: ["SwiftToysCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/soffes/HotKey.git", from: "0.2.1")
    ],
    targets: [
        .target(
            name: "SwiftToysCore",
            dependencies: [
                .product(name: "HotKey", package: "HotKey")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "SwiftToys",
            dependencies: ["SwiftToysCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "SwiftToysTests",
            dependencies: ["SwiftToysCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
