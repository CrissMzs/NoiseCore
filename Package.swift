// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NoiseCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "NoiseCore", targets: ["NoiseCore"]),
        .executable(name: "NoiseMac", targets: ["NoiseMac"])
    ],
    dependencies: [
        .package(url:"https://github.com/microsoft/onnxruntime-swift-package-manager.git", exact:"1.22.0")
    ],
    targets: [
        .target(name: "NoiseCore", dependencies: [
            .product(name:"onnxruntime",package:"onnxruntime-swift-package-manager")
        ]),
        .executableTarget(name: "NoiseMac", dependencies: ["NoiseCore"]),
        .testTarget(name: "NoiseCoreTests", dependencies: ["NoiseCore"])
    ]
)
