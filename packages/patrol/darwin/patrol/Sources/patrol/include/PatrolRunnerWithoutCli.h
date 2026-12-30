// The test runner used when the app is built without the patrol CLI. Patrol's native code is not built then (see
// Package.swift and patrol.podspec), so this runner must not reference it. RunnerUITests still builds, and its test
// fails with an explanation.
//
// PATROL_NATIVE_CODE_DISABLED selects it. It is set by include_without_cli/patrol.h with SwiftPM, and by patrol.podspec
// with CocoaPods.
#define PATROL_RUNNER_WITHOUT_CLI(__test_class)                                                                 \
  @interface __test_class : XCTestCase                                                                          \
  @end                                                                                                          \
                                                                                                                \
  @implementation __test_class                                                                                  \
                                                                                                                \
  -(void)testBuiltWithoutPatrolCli {                                                                            \
    XCTFail(@"RunnerUITests was built without the patrol CLI, so it can't run Patrol tests. "                   \
            @"Use `patrol test` or `patrol build`.");                                                           \
  }                                                                                                             \
                                                                                                                \
  /* Called by the test_ methods that an earlier patrol CLI build may have left in PatrolGeneratedTests.inc. */ \
  -(void)patrolExecuteDartTest : (NSString *)dartTestName skip : (BOOL)skip {                                   \
    [self testBuiltWithoutPatrolCli];                                                                           \
  }                                                                                                             \
                                                                                                                \
  @end
