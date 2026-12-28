// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NoiseCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "NoiseCore", targets: ["NoiseCore"]),
        .library(name: "NoiseStreamDSP", targets: ["NoiseStreamDSP"]),
        .executable(name: "NoiseMac", targets: ["NoiseMac"])
    ],
    targets: [
        .target(name: "NoiseORT"),
        .target(name: "NoiseMP3"),
        .target(name: "NoiseStreamDSP", linkerSettings:[.linkedFramework("MediaToolbox"),.linkedFramework("AudioToolbox"),.linkedFramework("CoreMedia")]),
        .target(name: "NoiseCore",dependencies:["NoiseORT","NoiseMP3"]),
        .executableTarget(name: "NoiseMac", dependencies: ["NoiseCore","NoiseStreamDSP"]),
        .testTarget(name: "NoiseCoreTests", dependencies: ["NoiseCore"]),
        .testTarget(name: "NoiseMacTests", dependencies: ["NoiseMac","NoiseCore"])
    ]
)
