// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CharmeraKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "CharmeraKit", targets: ["CharmeraKit"]),
    ],
    targets: [
        .target(name: "CharmeraKit"),
        .testTarget(
            name: "CharmeraKitTests",
            dependencies: ["CharmeraKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
