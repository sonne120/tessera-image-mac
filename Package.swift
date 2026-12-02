// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "image-processing-sdk-mac",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ImageProcessingKit", targets: ["ImageProcessingKit"]),
        .executable(name: "Tessera", targets: ["Tessera"]),
    ],
    targets: [
        .target(
            name: "CImageProcessingSDK",
            path: "Sources/CImageProcessingSDK",
            sources: ["src"],
            publicHeadersPath: "include",
            cxxSettings: [.headerSearchPath("internal")]
        ),
        .target(
            name: "CImageProcessingObserver",
            dependencies: ["CImageProcessingSDK"],
            path: "Sources/CImageProcessingObserver",
            publicHeadersPath: "include",
            cxxSettings: [.headerSearchPath("../CImageProcessingSDK/internal")]
        ),
        .target(
            name: "ImageProcessingKit",
            dependencies: ["CImageProcessingSDK", "CImageProcessingObserver"]
        ),
        .executableTarget(
            name: "Tessera",
            dependencies: ["ImageProcessingKit"]
        ),
        .testTarget(
            name: "ImageProcessingKitTests",
            dependencies: ["ImageProcessingKit", "CImageProcessingSDK"]
        ),
    ],
    cxxLanguageStandard: .cxx20
)
