// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "PlacardDepth",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation", exact: "0.9.20")],
    targets: [
        .target(name: "DepthCore", dependencies: ["ZIPFoundation"], path: "placard/DepthCore"),
        .testTarget(name: "DepthCoreTests", dependencies: ["DepthCore", "ZIPFoundation"], path: "Tests")
    ]
)
