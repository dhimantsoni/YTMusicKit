// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "YTMusicKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "YTMusicKit", targets: ["YTMusicKit"]),
    ],
    targets: [
        // Swift port of the parts of ytmusicapi a YouTube Music client needs.
        .target(name: "YTMusicKit"),
        .testTarget(
            name: "YTMusicKitTests",
            dependencies: ["YTMusicKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
