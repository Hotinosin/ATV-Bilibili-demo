// swift-tools-version: 6.1
import PackageDescription
let package = Package(
    name: "BiliNetwork",
    platforms: [.macOS(.v15), .tvOS(.v18)],
    products: [.library(name: "BiliNetwork", targets: ["BiliNetwork"])],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", exact: "2.103.0"),
        .package(url: "https://github.com/apple/swift-nio-transport-services.git", exact: "1.28.0")
    ],
    targets: [.target(name: "BiliNetwork", dependencies: [
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "NIOHTTP1", package: "swift-nio"),
        .product(name: "NIOTransportServices", package: "swift-nio-transport-services")
    ]), .testTarget(name: "BiliNetworkTests", dependencies: ["BiliNetwork", .product(name: "NIOCore", package: "swift-nio"), .product(name: "NIOEmbedded", package: "swift-nio")])]
)
