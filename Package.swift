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
        .target(name: "NoiseCore",dependencies:["NoiseORT"]),
        .executableTarget(name: "NoiseMac", dependencies: ["NoiseCore"]),
        .testTarget(name: "NoiseCoreTests", dependencies: ["NoiseCore"])
    ]
)
