// swift-tools-version:5.9
// Open this file in Xcode to edit and run MickClean. Use build.sh to make the .app and .dmg.
import PackageDescription

let package = Package(
    name: "MickClean",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MickClean", path: "Sources/MickClean")
    ]
)
