// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "maproute",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "maproute", targets: ["maproute"])
    ],
    targets: [
        .executableTarget(
            name: "maproute"
        )
    ]
)
