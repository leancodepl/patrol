import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/src/binding.dart';

void main() {
  final timeout = AsyncError(
    TimeoutException(
      'Test timed out after 20 seconds.',
      const Duration(seconds: 20),
    ),
    StackTrace.empty,
  );
  final genericFailure = AsyncError(
    TestFailure('Test failed. See exception logs above.'),
    StackTrace.empty,
  );

  group('describeTestFailure', () {
    test('is null for a passing test', () {
      expect(describeTestFailure(gatheredDetails: null, testErrors: []), null);
    });

    test('keeps the gathered details of an ordinary failure', () {
      expect(
        describeTestFailure(
          gatheredDetails: 'Expected: true\n  Actual: <false>',
          testErrors: [genericFailure],
        ),
        'Expected: true\n  Actual: <false>',
      );
    });

    test('reports a timeout that no Flutter error was gathered for', () {
      expect(
        describeTestFailure(gatheredDetails: null, testErrors: [timeout]),
        contains('Test timed out after 20 seconds.'),
      );
    });

    test('adds a timeout to the gathered details', () {
      final details = describeTestFailure(
        gatheredDetails: 'setState() called after dispose()',
        testErrors: [timeout],
      );

      expect(details, startsWith('Test timed out after 20 seconds.'));
      expect(details, contains('setState() called after dispose()'));
    });

    test('reports an error that only package:test saw, with its stack', () {
      final details = describeTestFailure(
        gatheredDetails: null,
        testErrors: [
          AsyncError(
            StateError('tearDown failed'),
            StackTrace.fromString('#0 main (file.dart:1:1)'),
          ),
        ],
      );

      expect(details, contains('Bad state: tearDown failed'));
      expect(details, contains('#0 main (file.dart:1:1)'));
    });
  });
}
