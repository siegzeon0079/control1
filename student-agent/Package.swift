// swift-tools-version: 5.7
import PackageDescription

let package = Package(
    name: "ClassroomAgent",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "ClassroomAgent", targets: ["ClassroomAgent"])
    ],
    targets: [
        .executableTarget(
            name: "ClassroomAgent",
            path: "Sources/ClassroomAgent"
        )
    ]
)
