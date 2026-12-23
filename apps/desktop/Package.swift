// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "AijiangStage",
  platforms: [.macOS(.v13)],
  products: [
    .executable(name: "aijiang-stage", targets: ["AijiangStage"]),
    .executable(name: "aijiang-agent", targets: ["AijiangAgent"])
  ],
  targets: [
    .target(
      name: "ConnectorCore",
      path: "Sources/ConnectorCore"
    ),
    .executableTarget(
      name: "AijiangStage",
      dependencies: ["ConnectorCore"],
      path: "Sources/AijiangStage",
      linkerSettings: [
        .linkedFramework("Cocoa"),
        .linkedFramework("Metal"),
        .linkedFramework("WebKit"),
        .linkedFramework("AVFoundation"),
        .linkedFramework("Carbon"),
        .linkedFramework("IOKit"),
        .linkedFramework("UserNotifications"),
        .linkedFramework("Security"),
        .linkedLibrary("sqlite3")
      ]
    ),
    .executableTarget(
      name: "AijiangAgent",
      dependencies: ["ConnectorCore"],
      path: "Sources/AijiangAgent"
    ),
    .testTarget(
      name: "AijiangStageTests",
      dependencies: ["AijiangStage", "ConnectorCore"],
      path: "Tests/AijiangStageTests",
      linkerSettings: [.linkedLibrary("sqlite3")]
    )
  ]
)
