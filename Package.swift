// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "YTMusicKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "YTMusicKit", targets: ["YTMusicKit"]),
    ],
    dependencies: [
        // CryptoKit's API on Linux and Windows, for the SAPISIDHASH SHA-1.
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
    ],
    targets: [
        // Swift port of the parts of ytmusicapi a YouTube Music client needs.
        .target(
            name: "YTMusicKit",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux, .windows])),
            ]
        ),
        .testTarget(
            name: "YTMusicKitTests",
            dependencies: ["YTMusicKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
