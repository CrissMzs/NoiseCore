// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NoiseCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "NoiseCore", targets: ["NoiseCore"]),
        .executable(name: "NoiseMac", targets: ["NoiseMac"])
    ],
    targets: [
        .target(name: "NoiseORT"),
        .target(name: "NoiseMP3"),
        .target(name: "NoiseCore",dependencies:["NoiseORT","NoiseMP3"]),
        .executableTarget(name: "NoiseMac", dependencies: ["NoiseCore"]),
        .testTarget(name: "NoiseCoreTests", dependencies: ["NoiseCore"])
    ]
)
