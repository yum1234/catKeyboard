// swift-tools-version:5.7
// Lets `swift test` check the search code without Xcode. The app is built from project.yml.
import PackageDescription

let package = Package(
    name: "CatSearch",
    targets: [
        .target(name: "CatSearch", path: "Search"),
        .testTarget(name: "CatSearchTests", dependencies: ["CatSearch"], path: "SearchTests"),
    ]
)
