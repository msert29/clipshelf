// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Clipshelf",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ClipshelfCore",
            targets: ["ClipshelfCore"]
        ),
        .executable(
            name: "Clipshelf",
            targets: ["ClipshelfApp"]
        )
    ],
    targets: [
        .target(
            name: "ClipshelfCore",
            dependencies: [],
            path: "Sources/ClipshelfCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AppKit"),
                .linkedFramework("Vision"),
                .linkedFramework("LinkPresentation"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreImage"),
                .linkedFramework("Carbon"),
                .linkedFramework("CloudKit"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "ClipshelfApp",
            dependencies: ["ClipshelfCore"],
            path: "Sources/ClipshelfApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "ClipshelfTests",
            dependencies: ["ClipshelfCore"],
            path: "Tests/ClipshelfTests"
        )
    ]
)
