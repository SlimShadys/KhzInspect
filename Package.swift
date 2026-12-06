// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "KhzInspect",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "KhzInspect",
            path: "Sources/KhzInspect"
        )
    ]
)
