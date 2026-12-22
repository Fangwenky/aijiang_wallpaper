// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "AijiangStage",
  platforms: [.macOS(.v13)],
  products: [
    .executable(name: "aijiang-stage", targets: ["AijiangStage"])
  ],
  targets: [
    .executableTarget(
      name: "AijiangStage",
      path: "Sources/AijiangStage",
      linkerSettings: [
        .linkedFramework("Cocoa"),
        .linkedFramework("WebKit"),
        .linkedFramework("AVFoundation"),
        .linkedFramework("Carbon"),
        .linkedFramework("IOKit"),
        .linkedLibrary("sqlite3")
      ]
    ),
    .testTarget(
      name: "AijiangStageTests",
      dependencies: ["AijiangStage"],
      path: "Tests/AijiangStageTests",
      linkerSettings: [.linkedLibrary("sqlite3")]
    )
  ]
)
