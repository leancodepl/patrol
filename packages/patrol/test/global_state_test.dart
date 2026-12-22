import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/src/global_state.dart'
    show isRunnable, lastRunnableEntryName, truncateTestName;
import 'package:test_api/src/backend/group.dart';
import 'package:test_api/src/backend/invoker.dart' show LocalTest;
import 'package:test_api/src/backend/metadata.dart';

void main() {
  LocalTest localTest(String name, {bool skip = false}) =>
      LocalTest(name, Metadata(skip: skip), () {});

  group('lastRunnableEntryName()', () {
    test('passes over skipped tests at the end', () {
      final group = Group('example_test', [
        localTest('example_test first'),
        localTest('example_test second'),
        localTest('example_test third', skip: true),
      ]);

      expect(lastRunnableEntryName(group), 'second');
    });

    test('passes over a skipped group at the end', () {
      final group = Group('example_test', [
        localTest('example_test first'),
        Group('example_test skipped', [
          localTest('example_test skipped only'),
        ], metadata: Metadata(skip: true)),
      ]);

      expect(lastRunnableEntryName(group), 'first');
    });

    test('passes over a group whose tests are all skipped', () {
      final group = Group('example_test', [
        Group('example_test alpha', [localTest('example_test alpha one')]),
        Group('example_test bravo', [
          localTest('example_test bravo one', skip: true),
        ]),
      ]);

      expect(lastRunnableEntryName(group), 'alpha');
    });

    test('is null when every test is skipped', () {
      final group = Group('example_test', [
        localTest('example_test first', skip: true),
      ]);

      expect(lastRunnableEntryName(group), isNull);
    });
  });

  group('truncateTestName()', () {
    test('counts characters by default', () {
      expect(truncateTestName('a' * 200), 'a' * 190);
      expect(truncateTestName('가' * 100), '가' * 100);
    });

    test('counts UTF-8 bytes with countBytes', () {
      expect(truncateTestName('a' * 200, countBytes: true), 'a' * 190);
      // 3 bytes each: 63 take 189 bytes, 64 would take 192.
      expect(truncateTestName('가' * 63, countBytes: true), '가' * 63);
      expect(truncateTestName('가' * 64, countBytes: true), '가' * 63);
    });

    test('does not split a character stored as a surrogate pair', () {
      // 4 bytes and 2 UTF-16 code units each.
      expect(
        truncateTestName('😀' * 3, maxLength: 10, countBytes: true),
        '😀😀',
      );
    });
  });

  test('isRunnable() leaves the test explorer out', () {
    expect(isRunnable(localTest('patrol_test_explorer')), isFalse);
  });
}
