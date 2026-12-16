// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Momo",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "momo", targets: ["MomoApp"]),
        .library(name: "MomoCore", targets: ["MomoCore"])
    ],
    targets: [
        .target(
            name: "CMultitouch",
            path: "Sources/CMultitouch",
            publicHeadersPath: "include"
        ),
        .target(
            name: "MomoCore",
            dependencies: [],
            path: "Sources/MomoCore"
        ),
        .executableTarget(
            name: "MomoApp",
            dependencies: ["MomoCore", "CMultitouch"],
            path: "Sources/MomoApp"
        ),
        .testTarget(
            name: "MomoCoreTests",
            dependencies: ["MomoCore"],
            path: "Tests/MomoCoreTests"
        )
    ]
)
