// swift-tools-version: 6.0
//
// EbbKit: the shared core of ebb, used by the app and the widgets.
// Plain SwiftUI and Foundation, no storage or networking of its own, so it builds and
// tests on the Mac with `swift test`.

import PackageDescription

let package = Package(
  name: "EbbKit",
  platforms: [.iOS(.v17), .macOS(.v14)],
  products: [
    .library(name: "EbbKit", targets: ["EbbKit"]),
  ],
  targets: [
    .target(name: "EbbKit", resources: [.process("Design/Fonts")]),
    .testTarget(
      name: "EbbKitTests",
      dependencies: ["EbbKit"],
      resources: [.copy("Fixtures")]
    ),
  ]
)
