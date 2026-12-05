// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Psycho",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Psycho", targets: ["FocusMode"])
    ],
    targets: [
        .executableTarget(
            name: "FocusMode",
            linkerSettings: [
                .linkedFramework("EventKit"),
                .linkedFramework("Network"),
                .linkedFramework("Security")
            ]
        ),
        .testTarget(
            name: "FocusModeTests",
            dependencies: ["FocusMode"]
        )
    ]
)
