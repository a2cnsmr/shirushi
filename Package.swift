// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Shirushi",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Shirushi", targets: ["Shirushi"]),
    ],
    targets: [
        .target(name: "ShirushiCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Shirushi", dependencies: ["ShirushiCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ShirushiCoreTests", dependencies: ["ShirushiCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
