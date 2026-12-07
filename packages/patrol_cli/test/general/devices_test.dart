import 'package:dispose_scope/dispose_scope.dart';
import 'package:patrol_cli/src/base/exceptions.dart';
import 'package:patrol_cli/src/devices.dart';
import 'package:test/test.dart';

import '../src/fixtures.dart';
import '../src/mocks.dart';

void main() {
  late DeviceFinder deviceFinder;

  setUp(() {
    final processManager = MockProcessManager();
    final disposeScope = DisposeScope();
    final logger = MockLogger();
    deviceFinder = DeviceFinder(
      processManager: processManager,
      parentDisposeScope: disposeScope,
      logger: logger,
    );
  });

  group('findDevicesToUse()', () {
    test('throws when no devices are attached', () {
      expect(
        () =>
            deviceFinder.findDevicesToUse(attachedDevices: [], wantDevices: []),
        throwsA(
          isA<ToolExit>().having(
            (err) => err.message,
            'message',
            'No devices attached',
          ),
        ),
      );
    });

    test(
      'returns the first device when 1 device is attached and no devices are '
      'wanted',
      () {
        final devicesToUse = deviceFinder.findDevicesToUse(
          attachedDevices: [androidDevice],
          wantDevices: [],
        );

        expect(devicesToUse, [androidDevice]);
      },
    );

    test(
      'returns the device when 1 device is attached and it is also wanted',
      () {
        final devicesToUse = deviceFinder.findDevicesToUse(
          attachedDevices: [androidDevice],
          wantDevices: [androidDeviceId],
        );

        expect(devicesToUse, [androidDevice]);
      },
    );

    test('throws when the wanted device is not attached', () {
      expect(
        () => deviceFinder.findDevicesToUse(
          attachedDevices: [androidDevice],
          wantDevices: [iosDeviceName],
        ),
        throwsA(
          isA<ToolExit>().having(
            (err) => err.message,
            'message',
            'Device $iosDeviceName is not attached',
          ),
        ),
      );
    });

    test('returns the wanted device from the pool of attached devices', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [androidDeviceId],
      );

      expect(devicesToUse, [androidDevice]);
    });

    test('returns the wanted devices from the pool of attached devices', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [androidDeviceId, iosDeviceName],
      );

      expect(devicesToUse, [androidDevice, iosDevice]);
    });

    test("throws when 'all' is not the only wanted device", () {
      expect(
        () => deviceFinder.findDevicesToUse(
          attachedDevices: [androidDevice, iosDevice],
          wantDevices: ['all', iosDeviceName],
        ),
        throwsA(
          isA<ToolExit>().having(
            (err) => err.message,
            'description',
            "No other devices can be specified when using 'all'",
          ),
        ),
      );
    });

    test('finds Android device by its id', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [androidDeviceId],
      );

      expect(devicesToUse, [androidDevice]);
    });

    test('finds Android device by its name', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [androidDeviceName],
      );

      expect(devicesToUse, [androidDevice]);
    });

    test('finds iOS device by its id', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [iosDeviceId],
      );

      expect(devicesToUse, [iosDevice]);
    });

    test('finds iOS device by its name', () {
      final devicesToUse = deviceFinder.findDevicesToUse(
        attachedDevices: [androidDevice, iosDevice],
        wantDevices: [iosDeviceName],
      );

      expect(devicesToUse, [iosDevice]);
    });
  });

  group('resolveNamedDevices()', () {
    const second = Device(
      name: androidDeviceId,
      id: 'emulator-5556',
      targetPlatform: TargetPlatform.android,
      real: false,
    );
    const attached = [second, androidDevice];

    test('maps names to exact device IDs in argument order', () {
      final devices = resolveNamedDevices([
        'deviceA=$androidDeviceId',
        'deviceB=${second.id}',
      ], attached)!;
      expect(devices, {'deviceA': androidDevice, 'deviceB': second});
      expect(devices.keys, ['deviceA', 'deviceB']);
    });

    test('leaves single and unnamed selectors to the existing lookup', () {
      expect(
        resolveNamedDevices(['deviceA=$androidDeviceId'], attached),
        isNull,
      );
      expect(
        resolveNamedDevices([androidDeviceId, second.id], attached),
        isNull,
      );
    });

    for (final (selector, message) in [
      ('deviceA=${second.id}', 'Duplicate device name "deviceA".'),
      ('deviceB=$androidDeviceId', 'Duplicate device ID "$androidDeviceId".'),
      ('deviceB=missing', 'Device missing is not attached'),
      (second.id, 'Invalid device mapping "${second.id}". Use name=device-id.'),
      ('deviceB=', 'Invalid device mapping "deviceB=". Use name=device-id.'),
    ]) {
      test('rejects $selector after deviceA=$androidDeviceId', () {
        expect(
          () => resolveNamedDevices([
            'deviceA=$androidDeviceId',
            selector,
          ], attached),
          throwsA(isA<ToolExit>().having((e) => e.message, 'message', message)),
        );
      });
    }
  });

  group('Device.bundledForTest()', () {
    test('returns a synthetic web device for chrome', () {
      final device = Device.bundledForTest('chrome');

      expect(
        device,
        isA<Device>()
            .having((d) => d.name, 'name', 'Chrome')
            .having((d) => d.id, 'id', 'chrome')
            .having(
              (d) => d.targetPlatform,
              'targetPlatform',
              TargetPlatform.web,
            )
            .having((d) => d.real, 'real', true),
      );
    });

    test('is case-insensitive and trims whitespace', () {
      expect(Device.bundledForTest(' Chrome '), isNotNull);
    });

    test('returns null for a device that is not bundled', () {
      expect(Device.bundledForTest('emulator-5554'), isNull);
    });
  });
}
