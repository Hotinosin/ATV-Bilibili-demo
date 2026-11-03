// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "BuildTools",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/nicklockwood/SwiftFormat", exact: "0.55.5"),
    ],
    targets: [.target(name: "BuildTools", path: "", sources: ["Empty.swift"])],
    swiftLanguageModes: [.v6]
)
