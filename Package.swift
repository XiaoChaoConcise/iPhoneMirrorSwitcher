// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "iPhoneMirrorSwitcher",
    platforms: [.macOS(.v14)],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "iPhoneMirrorSwitcher",
            path: "Sources",
            resources: [
                .process("../Resources")
            ],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
            ]
        ),
    ]
)
