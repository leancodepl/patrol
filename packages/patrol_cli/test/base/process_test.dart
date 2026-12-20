import 'package:patrol_cli/src/base/process.dart';
import 'package:test/test.dart';

void main() {
  group('formatCommandForLog', () {
    test('masks the value of a separate --dart-define argument', () {
      expect(
        formatCommandForLog([
          'flutter',
          'test',
          '--dart-define',
          'TEST_PASSWORD=hunter2',
        ]),
        r'$ flutter test --dart-define TEST_PASSWORD=***',
      );
    });

    test('masks the value of an inline --dart-define', () {
      expect(
        formatCommandForLog(['flutter', 'build', '--dart-define=TOKEN=a=b']),
        r'$ flutter build --dart-define=TOKEN=***',
      );
    });

    test('masks the encoded dart-defines passed to Gradle', () {
      expect(
        formatCommandForLog(['./gradlew', '-Pdart-defines=VE9LRU49c2VjcmV0']),
        r'$ ./gradlew -Pdart-defines=***',
      );
    });

    test('keeps other arguments, including --dart-define-from-file', () {
      expect(
        formatCommandForLog([
          'flutter',
          'build',
          'ios',
          '--dart-define-from-file',
          'config.json',
          '--flavor',
          'dev',
        ]),
        r'$ flutter build ios --dart-define-from-file config.json --flavor dev',
      );
    });

    test('keeps a --dart-define value without a key', () {
      expect(
        formatCommandForLog(['flutter', 'test', '--dart-define', 'FLAG']),
        r'$ flutter test --dart-define FLAG',
      );
    });
  });
}
