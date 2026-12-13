// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VMwareToUTM",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "vmware-to-utm", targets: ["VMwareToUTM"])
    ],
    targets: [
        .executableTarget(name: "VMwareToUTM"),
        .testTarget(name: "VMwareToUTMTests", dependencies: ["VMwareToUTM"]),
    ]
)
