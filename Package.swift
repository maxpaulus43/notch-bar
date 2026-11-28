// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotchBar",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "NotchBar", targets: ["NotchBar"]),
    ],
    targets: [
        .executableTarget(
            name: "NotchBar",
            path: "Sources/NotchBar"
        ),
    ]
)
