import 'dart:async';

import 'package:meta/meta.dart';
import 'package:patrol/src/custom_finders/patrol_integration_tester.dart';
import 'package:patrol/src/device_test_session.dart';

/// Runs Dart test actions on one of the Android devices named in `--devices`.
class PatrolDevice {
  /// Creates a handle for the device addressed by the current test.
  @internal
  PatrolDevice(this._name, this._tester, this._session);

  final String _name;
  final PatrolIntegrationTester _tester;
  final DeviceTestSession _session;

  /// Runs [action] using this device's tester, then releases the other devices.
  Future<void> run(FutureOr<void> Function(PatrolIntegrationTester) action) =>
      _session.run(_name, () => action(_tester));

  /// Taps the first visible widget matching [selector] on this device.
  Future<void> tap(Object selector) => run((local) => local(selector).tap());
}
