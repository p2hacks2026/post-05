// swift-tools-version:5.9
// AL!VE のロジック層（UI・端末機能に依存しない純粋な Swift）。
// iOS アプリから使うほか、Mac / Linux で `swift test` だけ単体で回せる。
import PackageDescription

let package = Package(
    name: "AliveCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AliveCore", targets: ["AliveCore"]),
    ],
    targets: [
        .target(name: "AliveCore"),
        .testTarget(name: "AliveCoreTests", dependencies: ["AliveCore"]),
    ]
)
