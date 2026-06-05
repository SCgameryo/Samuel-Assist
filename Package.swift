// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SamuelAssist",
    platforms: [
        .iOS(.v17)
    ],
    targets: [
        .executableTarget(
            name: "SamuelAssist",
            path: ".",
            exclude: ["Package.swift", "iPhoneOS18.5.sdk", "SwiftToIPA.ps1", ".swiftpm", "app.swiftpm", "Assets.xcassets"]
        )
    ]
)