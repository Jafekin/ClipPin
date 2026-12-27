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
            dependencies: []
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
                "ClipPinPinning"
            ]
        ),
        .testTarget(
            name: "ClipPinCoreTests",
            dependencies: ["ClipPinCore"]
        ),
        .testTarget(
            name: "ClipPinAnnotationTests",
            dependencies: ["ClipPinAnnotation"]
        ),
        .testTarget(
            name: "ClipPinCaptureTests",
            dependencies: ["ClipPinCapture", "ClipPinAnnotation"]
        ),
        .testTarget(
            name: "ClipPinClipboardTests",
            dependencies: ["ClipPinClipboard"]
        ),
        .testTarget(
            name: "ClipPinPinningTests",
            dependencies: ["ClipPinPinning", "ClipPinAnnotation"]
        )
    ]
)
