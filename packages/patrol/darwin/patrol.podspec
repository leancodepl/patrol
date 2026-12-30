#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html
# Run `pod lib lint patrol.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'patrol'
  s.version          = '0.0.1'
  s.summary          = 'Adapter for integration tests using Patrol.'
  s.description      = <<-DESC
Runs tests that use flutter_test and patrol APIs as native macOS / iOS integration tests.
                       DESC
  s.homepage         = 'https://leancode.pl'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Patrol Team' => 'patrol@leancode.pl' }
  s.source           = { :http => 'https://github.com/leancodepl/patrol/tree/master/packages/patrol' }
  # Swift sources live in PatrolImpl; ObjC PatrolPlugin + runner macros in patrol/.
  # CocoaPods compiles them all into a single `patrol` module (DEFINES_MODULE),
  # so `@import patrol` exposes both — unlike SwiftPM, where PatrolImpl is a
  # separate module linked behind the Clang `patrol` interface (see Package.swift).
  s.source_files = 'patrol/Sources/patrol/**/*.{swift,h,m}', 'patrol/Sources/PatrolImpl/**/*.{swift,h,m}', 'patrol/Sources/HTTPParserC/**/*.{c,h}'
  s.public_header_files = 'patrol/Sources/patrol/include/**/*.h', 'patrol/Sources/HTTPParserC/include/**/*.h'
  # SwiftPM-only files must not be picked up by CocoaPods:
  #  - module.modulemap: CocoaPods generates its own.
  #  - patrol.h: SwiftPM umbrella with ObjC stubs for PatrolImpl @objc types.
  #    Under CocoaPods the Swift sources are in the same module, so those stubs
  #    would duplicate the generated interfaces.
  #  - include_without_cli: SwiftPM headers for builds without the patrol CLI,
  #    see user_target_xcconfig below for CocoaPods.
  s.exclude_files = 'patrol/Sources/patrol/include/module.modulemap', 'patrol/Sources/patrol/include/patrol.h', 'patrol/Sources/patrol/include_without_cli/**/*'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '13.0'
  s.osx.deployment_target = '10.15'
  s.ios.framework  = 'UIKit'
  s.osx.framework  = 'AppKit'

  # Flutter puts dev dependencies such as patrol into iOS and macOS release
  # builds (https://github.com/flutter/flutter/issues/163874). So that they
  # contain only an empty PatrolPlugin (which the plugin registrant needs):
  #  - Sources and resources are built only when the patrol CLI builds the
  #    app for tests (it sets PATROL_ENABLED=1, which Xcode also sees as a
  #    build setting). The CLI also links XCTest (-weak_framework XCTest).
  #  - The pod has no dependencies, as CocoaPods would embed them in every
  #    build.
  #  - A static framework, so no patrol.framework is embedded.
  s.static_framework = true

  # CocoaPods copies resources into every build, so they are in a resource
  # bundle, which is empty without PATROL_ENABLED (see below).
  s.resource_bundles = {
    'patrol_resources' => [
      'patrol/Sources/PatrolImpl/Resources/PrivacyInfo.xcprivacy',
      'patrol/Sources/PatrolImpl/Resources/*.lproj',
    ]
  }

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
    'EXCLUDED_SOURCE_FILE_NAMES' => '$(PATROL_EXCLUDED_SOURCES_$(PATROL_ENABLED))',
    'PATROL_EXCLUDED_SOURCES_' => '*.swift *.c *.lproj *.strings *.xcprivacy *-dummy.m',
    'GCC_PREPROCESSOR_DEFINITIONS' => '$(inherited) $(PATROL_DEFINES_$(PATROL_ENABLED))',
    'PATROL_DEFINES_1' => 'PATROL_ENABLED=1',
  }
  # RunnerUITests sees this define, so without PATROL_ENABLED the runner macros
  # don't use the Swift classes that aren't built.
  s.user_target_xcconfig = {
    'GCC_PREPROCESSOR_DEFINITIONS' => '$(inherited) $(PATROL_RUNNER_DEFINES_$(PATROL_ENABLED))',
    'PATROL_RUNNER_DEFINES_' => 'PATROL_NATIVE_CODE_DISABLED=1',
  }
  s.swift_version = '5.0'
end
