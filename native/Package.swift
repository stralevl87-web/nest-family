// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "NestCore", platforms: [.iOS(.v17), .macOS(.v13), .watchOS(.v10)], products: [.library(name: "NestCore", targets: ["NestCore"])], targets: [.target(name: "NestCore"), .testTarget(name: "NestCoreTests", dependencies: ["NestCore"])])
