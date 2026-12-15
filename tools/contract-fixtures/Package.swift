// swift-tools-version: 6.0
// Writes JSON fixtures for the backend's contract tests from the real Swift core:
//   swift run contract-fixtures ../../backend/test/fixtures
import PackageDescription
let package = Package(
    name: "contract-fixtures",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../../Packages/FWordCore")],
    targets: [.executableTarget(name: "contract-fixtures", dependencies: ["FWordCore"])]
)
