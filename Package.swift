// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ClipPin",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ClipPin", targets: ["ClipPinApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.1")
    ],
    targets: [
        .target(
            name: "ClipPinCore",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .target(
            name: "ClipPinAnnotation",
            dependencies: ["ClipPinCore"]
        ),
        .target(
            name: "ClipPinClipboard",
            dependencies: ["ClipPinCore"]
        ),
        .target(
            name: "ClipPinCapture",
            dependencies: ["ClipPinCore", "ClipPinAnnotation"]
        ),
        .target(
            name: "ClipPinPinning",
            dependencies: ["ClipPinCore", "ClipPinAnnotation"]
        ),
        .executableTarget(
            name: "ClipPinApp",
            dependencies: [
                "ClipPinCore",
                "ClipPinAnnotation",
                "ClipPinClipboard",
                "ClipPinCapture",
                "ClipPinPinning",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "ClipPinAppTests",
            dependencies: ["ClipPinApp"]
        ),
        .testTarget(
            name: "ClipPinCoreTests",
            dependencies: ["ClipPinCore"]
        ),
        .testTarget(
            name: "ClipPinAnnotationTests",
            dependencies: ["ClipPinCore", "ClipPinAnnotation"]
        ),
        .testTarget(
            name: "ClipPinCaptureTests",
            dependencies: ["ClipPinCore", "ClipPinCapture", "ClipPinAnnotation"]
        ),
        .testTarget(
            name: "ClipPinClipboardTests",
            dependencies: ["ClipPinCore", "ClipPinClipboard"]
        ),
        .testTarget(
            name: "ClipPinPinningTests",
            dependencies: ["ClipPinCore", "ClipPinPinning", "ClipPinAnnotation", "ClipPinClipboard"]
        )
    ]
)
