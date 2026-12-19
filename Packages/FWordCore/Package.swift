// swift-tools-version: 6.0
// FWordCore: platform-independent engine of F WORD.
// Contains the music data model, fretboard mapping, local generator, validation,
// editing with undo/redo, notation layout, guitar synthesis and exporters.
// It has no UI and no Apple-only dependencies, so it builds and tests on macOS, iOS and Linux.
import PackageDescription

let package = Package(
    name: "FWordCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "FWordCore", targets: ["FWordCore"])
    ],
    targets: [
        .target(name: "FWordCore", resources: [.copy("Resources/basic-pitch-nmp.bin"), .copy("Resources/openunmix-vocals.bin")]),
        .testTarget(name: "FWordCoreTests", dependencies: ["FWordCore"])
    ]
)
