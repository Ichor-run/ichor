// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Ichor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Ichor",
            path: "IchorApp",
            exclude: ["Info.plist", "Ichor.entitlements", "AppIcon.icon"]
        ),
    ]
)
