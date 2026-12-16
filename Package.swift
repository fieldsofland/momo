// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MotionPad",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "motionpad", targets: ["MotionPadApp"]),
        .library(name: "MotionPadCore", targets: ["MotionPadCore"])
    ],
    targets: [
        .target(
            name: "CMultitouch",
            path: "Sources/CMultitouch",
            publicHeadersPath: "include"
        ),
        .target(
            name: "MotionPadCore",
            dependencies: [],
            path: "Sources/MotionPadCore"
        ),
        .executableTarget(
            name: "MotionPadApp",
            dependencies: ["MotionPadCore", "CMultitouch"],
            path: "Sources/MotionPadApp"
        ),
        .testTarget(
            name: "MotionPadCoreTests",
            dependencies: ["MotionPadCore"],
            path: "Tests/MotionPadCoreTests"
        )
    ]
)
