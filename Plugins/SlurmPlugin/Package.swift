// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SlurmPlugin",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SlurmPlugin", targets: ["SlurmPlugin"])
    ],
    dependencies: [
        .package(path: "../../Packages/IsletCore")
    ],
    targets: [
        .target(name: "SlurmPlugin", dependencies: ["IsletCore"]),
        .testTarget(name: "SlurmPluginTests", dependencies: ["SlurmPlugin", .product(name: "IsletTestSupport", package: "IsletCore")], resources: [.copy("Resources/fake-slurm")])
    ]
)
