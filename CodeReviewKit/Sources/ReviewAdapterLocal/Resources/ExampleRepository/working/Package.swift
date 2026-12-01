// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Ordering",
    products: [
        .library(name: "Ordering", targets: ["Ordering"])
    ],
    targets: [
        .target(name: "Ordering"),
        .testTarget(name: "OrderingTests", dependencies: ["Ordering"])
    ]
)
