// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OwrxKit",
    platforms: [.iOS("27.1"), .macOS(.v15)],
    products: [
        .library(name: "OwrxKit", targets: ["OwrxKit"]),
        .executable(name: "owrx-probe", targets: ["OwrxProbe"]),
    ],
    targets: [
        .target(name: "OwrxKit"),
        .executableTarget(name: "OwrxProbe", dependencies: ["OwrxKit"]),
        .testTarget(name: "OwrxKitTests", dependencies: ["OwrxKit"]),
    ],
    swiftLanguageModes: [.v6]
)
