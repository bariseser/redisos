// swift-tools-version: 5.10
import PackageDescription
let package = Package(name: "redisos", platforms: [.macOS(.v14)], targets: [
    .executableTarget(name: "redisos"),
    .testTarget(name: "redisosTests", dependencies: ["redisos"])
])
