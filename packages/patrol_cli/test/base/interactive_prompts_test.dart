import 'dart:io' show IOOverrides;

import 'package:mocktail/mocktail.dart';
import 'package:patrol_cli/src/base/interactive_prompts.dart';
import 'package:test/test.dart';

import '../src/mocks.dart';

void main() {
  group('selectFromList()', () {
    late MockStdin stdin;
    late InteractivePrompts prompts;

    setUp(() {
      stdin = MockStdin();
      when(() => stdin.hasTerminal).thenReturn(true);
      prompts = InteractivePrompts(logger: MockLogger());
    });

    int? select() => IOOverrides.runZoned(
      () => prompts.selectFromList<String>(
        prompt: 'Pick one',
        options: ['a', 'b'],
        displayFunction: (option) => option,
      ),
      stdin: () => stdin,
    );

    test('returns the index of the typed option', () {
      when(() => stdin.readLineSync()).thenReturn(' 2 ');

      expect(select(), 1);
    });

    test('asks again after an empty line', () {
      final lines = ['', '1'];
      when(() => stdin.readLineSync()).thenAnswer((_) => lines.removeAt(0));

      expect(select(), 0);
      verify(() => stdin.readLineSync()).called(2);
    });

    test('throws once stdin ends', () {
      when(() => stdin.readLineSync()).thenReturn(null);

      expect(select, throwsA(isA<NoInputException>()));
      verify(() => stdin.readLineSync()).called(1);
    });
  });
}
