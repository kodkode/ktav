// swift-tools-version:5.7
// Ktav (כתב) — a native macOS word processor with first-class Hebrew (RTL) and English support.
import PackageDescription

let package = Package(
    name: "Ktav",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Ktav", targets: ["Ktav"]),
        .library(name: "KtavCore", targets: ["KtavCore"]),
    ],
    targets: [
        // Platform-independent logic (BiDi, statistics, DOCX writer, page geometry …).
        // Uses Foundation only, so it is unit-testable anywhere.
        .target(name: "KtavCore", path: "Sources/KtavCore"),
        // The AppKit application.
        .executableTarget(name: "Ktav", dependencies: ["KtavCore"], path: "Sources/Ktav"),
        .testTarget(name: "KtavCoreTests", dependencies: ["KtavCore"], path: "Tests/KtavCoreTests"),
        // Drives the real editor (document, window, text views) with AppKit.
        .testTarget(name: "KtavAppTests", dependencies: ["Ktav"], path: "Tests/KtavAppTests"),
    ]
)
