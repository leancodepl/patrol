// swift-tools-version: 5.9

import Foundation
import PackageDescription

// The patrol CLI sets PATROL_ENABLED=1 when it builds the app for tests. Only
// then is PatrolImpl built, see the `patrol` target below and patrol.podspec.
let patrolEnabled = ProcessInfo.processInfo.environment["PATROL_ENABLED"] == "1"

let patrolImplBaseLinkerSettings: [LinkerSetting] = [
  .linkedFramework("UIKit", .when(platforms: [.iOS])),
  .linkedFramework("AppKit", .when(platforms: [.macOS])),
]

let patrolImplLinkerSettings: [LinkerSetting] =
  patrolEnabled
  ? patrolImplBaseLinkerSettings + [.unsafeFlags(["-weak_framework", "XCTest"])]
  : patrolImplBaseLinkerSettings

let package = Package(
  name: "patrol",
  defaultLocalization: "en",
  platforms: [
    .iOS("13.0"),
    .macOS("10.15"),
  ],
  products: [
    .library(name: "patrol", targets: ["patrol"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "HTTPParserC",
      dependencies: [],
      path: "Sources/HTTPParserC",
      publicHeadersPath: "include"
    ),
    // Swift implementation (automator, server, …). SwiftPM does not allow
    // mixing Swift and ObjC in a single target, so this stays separate from
    // the public Clang `patrol` module. Linked as a dependency of `patrol`
    // but not `@import`ed into its umbrella — that would make `patrol`
    // unimportable from Swift (Flutter's macOS registrant). See
    // https://github.com/leancodepl/patrol/issues/3177.
    .target(
      name: "PatrolImpl",
      dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework"),
        "HTTPParserC",
      ],
      path: "Sources/PatrolImpl",
      resources: [
        .process("Resources/PrivacyInfo.xcprivacy"),
        .process("Resources/en.lproj"),
        .process("Resources/de.lproj"),
        .process("Resources/fr.lproj"),
        .process("Resources/pl.lproj"),
        .process("Resources/ja.lproj"),
        .process("Resources/ko.lproj"),
      ],
      linkerSettings: patrolImplLinkerSettings
    ),
    // Public module named `patrol`. Flutter's registrants import this
    // (`@import patrol` on iOS, `import patrol` on macOS) and users
    // `@import patrol` from RunnerUITests. Hosts ObjC PatrolPlugin, runner
    // macros, and ObjC interface stubs for PatrolImpl's @objc types so a
    // single `@import patrol` is enough — without re-exporting the Swift
    // module into the Clang interface.
    .target(
      name: "patrol",
      // Without PATROL_ENABLED (app builds not made by the patrol CLI) only
      // PatrolPlugin is built, see patrol.podspec.
      dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")]
        + (patrolEnabled ? ["PatrolImpl"] : []),
      path: "Sources/patrol",
      // SwiftPM can't pass a define to RunnerUITests, so the headers differ: these
      // make the runner macros build without PatrolImpl.
      publicHeadersPath: patrolEnabled ? "include" : "include_without_cli",
      cSettings: patrolEnabled ? [.define("PATROL_ENABLED", to: "1")] : []
    ),
  ]
)
