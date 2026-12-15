/// patrol.podspec and Package.swift build Patrol's native code only when
/// this is set to 1, see packages/patrol/darwin.
const String patrolEnabledEnvironmentKey = 'PATROL_ENABLED';

/// Environment for `xcodebuild build-for-testing` on iOS and macOS.
const Map<String, String> darwinEnvironment = {
  patrolEnabledEnvironmentKey: '1',
};
