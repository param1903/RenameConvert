// swift-tools-version: 5.9
// RenameConvert — SwiftPM-only menu bar utility (no Xcode project by design).
import PackageDescription

let package = Package(
    name: "RenameConvert",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "RenameConvert", targets: ["RenameConvert"])
    ],
    targets: [
        .executableTarget(
            name: "RenameConvert",
            path: "Sources",
            sources: ["App", "Core", "Engines", "UI"]
        )
    ]
)
