// SwiftPM-only: replaces include/patrol.h when the app is built without the patrol CLI (see Package.swift). It doesn't
// declare the PatrolImpl types, which aren't linked then, and selects the runner that doesn't use them.
#define PATROL_NATIVE_CODE_DISABLED 1

#import "../include/PatrolIntegrationTestIosRunner.h"
#import "../include/PatrolIntegrationTestMacosRunner.h"
#import "../include/PatrolRunnerWithoutCli.h"
#import "PatrolPlugin.h"
