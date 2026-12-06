// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PhoneMediaCopier",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(
            name: "PhoneMediaCopier",
            targets: ["PhoneMediaCopier"]
        )
    ],
    targets: [
        .target(
            name: "PhoneMediaCore"
        ),
        .executableTarget(
            name: "PhoneMediaCopier",
            dependencies: ["PhoneMediaCore"],
            linkerSettings: [
                .linkedFramework("ImageCaptureCore"),
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "PhoneMediaCoreTests",
            dependencies: ["PhoneMediaCore"]
        )
    ]
)
