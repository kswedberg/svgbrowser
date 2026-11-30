// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SVGBrowser",
    platforms: [.macOS("26.0")],  // string form: `.v26` needs tools version 6.2
    targets: [
        .executableTarget(name: "SVGBrowser"),
        .testTarget(name: "SVGBrowserTests", dependencies: ["SVGBrowser"]),
    ]
)
