import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:patrol_cli/src/coverage/coverage_splitter.dart';
import 'package:test/test.dart';

import '../src/jacoco_exec_writer.dart';

void main() {
  group('splitJacocoExec', () {
    test('splits mixed standard and patrol-injected blocks', () {
      final w = JacocoExecWriter()
        ..header()
        ..sessionInfo('session-1')
        ..executionData(0xABCD, 'com/example/Foo', 12)
        ..dartChunk(1, 2, 'TN:a\nSF:package:app/a.dart\n')
        ..dartChunk(2, 2, 'DA:1,1\nend_of_record\n');

      final result = splitJacocoExec(w.toBytes());

      expect(result.jacocoSessions, 1);
      expect(result.executionDataBlocks, 1);
      expect(result.dartChunks, 2);
      // A direct-mode dump is one untagged run.
      expect(result.dartRuns, 1);
      expect(result.taggedDartRuns, 0);
      expect(
        result.dartLcov,
        'TN:a\nSF:package:app/a.dart\nDA:1,1\nend_of_record\n',
      );

      // The stripped jacoco bytes must still parse and carry no Dart chunks.
      final reparsed = splitJacocoExec(result.jacocoBytes);
      expect(reparsed.jacocoSessions, 1);
      expect(reparsed.executionDataBlocks, 1);
      expect(reparsed.dartChunks, 0);
      expect(reparsed.dartLcov, isEmpty);
    });

    test('reassembles chunks in sequence order regardless of write order', () {
      final w = JacocoExecWriter()
        ..header()
        ..dartChunk(3, 3, 'third\n')
        ..dartChunk(1, 3, 'first\n')
        ..dartChunk(2, 3, 'second\n');

      final result = splitJacocoExec(w.toBytes());

      expect(result.dartChunks, 3);
      expect(result.dartLcov, 'first\nsecond\nthird\n');
    });

    test('splits concatenated per-test dumps, one run each', () {
      // What clearPackageData:true leaves: each test appends header + data.
      final w = JacocoExecWriter()
        ..header()
        ..sessionInfo('test-1')
        ..executionData(1, 'A', 3)
        ..dartChunk(1, 2, 'SF:a\n', runId: '100-1')
        ..dartChunk(2, 2, 'end_of_record\n', runId: '100-1')
        ..header()
        ..sessionInfo('test-2')
        ..executionData(1, 'A', 3)
        ..dartChunk(1, 1, 'SF:b\nend_of_record\n', runId: '200-2');

      final result = splitJacocoExec(w.toBytes());

      expect(result.jacocoSessions, 2);
      expect(result.executionDataBlocks, 2);
      expect(result.dartChunks, 3);
      expect(result.dartRuns, 2);
      expect(result.taggedDartRuns, 2);
      expect(result.dartLcov, 'SF:a\nend_of_record\nSF:b\nend_of_record\n');

      final reparsed = splitJacocoExec(result.jacocoBytes);
      expect(reparsed.jacocoSessions, 2);
      expect(reparsed.dartChunks, 0);
    });

    test('counts runs written directly by the :patrolTest runner', () {
      final w = JacocoExecWriter()
        ..header()
        ..dartChunk(1, 1, 'SF:a\nend_of_record\n', runId: 'd100-1')
        ..header()
        ..dartChunk(1, 1, 'SF:b\nend_of_record\n', runId: 'd200-2')
        ..header()
        ..dartChunk(1, 1, 'SF:c\nend_of_record\n', runId: '300-3');

      final result = splitJacocoExec(w.toBytes());

      expect(result.dartRuns, 3);
      expect(result.taggedDartRuns, 3);
      expect(result.directDartRuns, 2);
      expect(result.shellAppendedDartRuns, 1);
    });

    test('counts patrol 4.x shell runs as shell-appended', () {
      final w = JacocoExecWriter()
        ..header()
        ..dartChunk(1, 1, 'SF:a\nend_of_record\n', runId: '100-1');

      final result = splitJacocoExec(w.toBytes());

      expect(result.directDartRuns, 0);
      expect(result.shellAppendedDartRuns, 1);
    });

    test('reads legacy chunks next to run-tagged ones', () {
      // A direct-mode dump (no runId) followed by shell-appended runs.
      final w = JacocoExecWriter()
        ..header()
        ..dartChunk(1, 1, 'SF:a\nend_of_record\n')
        ..header()
        ..dartChunk(1, 1, 'SF:b\nend_of_record\n', runId: '200-2');

      final result = splitJacocoExec(w.toBytes());

      expect(result.dartRuns, 2);
      expect(result.taggedDartRuns, 1);
      expect(result.dartLcov, 'SF:a\nend_of_record\nSF:b\nend_of_record\n');
    });

    test('reads a gzipped run split across chunks', () {
      final lcov = [
        for (var i = 0; i < 400; i++)
          'SF:package:app/file_$i.dart\nDA:$i,${i % 3}\nend_of_record\n',
      ].join();
      final w = JacocoExecWriter()
        ..header()
        ..sessionInfo('session-1')
        // A small chunk size cuts the gzip stream in the middle several times.
        ..gzippedDartRun(lcov, runId: 'run-1', chunkSize: 500);

      final result = splitJacocoExec(w.toBytes());

      expect(result.dartChunks, greaterThan(2));
      expect(result.dartRuns, 1);
      expect(result.taggedDartRuns, 1);
      expect(result.dartLcov, lcov);
    });

    test('reads gzipped and plain runs from one file', () {
      final w = JacocoExecWriter()
        ..header()
        ..dartChunk(1, 1, 'SF:package:app/a.dart\nDA:1,1\n', runId: 'plain')
        ..header()
        ..gzippedDartRun('SF:package:app/b.dart\nDA:2,1\n', runId: 'gzipped')
        ..header()
        ..gzippedDartRun('SF:package:app/c.dart\nDA:3,0\n');

      final result = splitJacocoExec(w.toBytes());

      expect(result.dartRuns, 3);
      expect(result.taggedDartRuns, 2);
      expect(
        result.dartLcov,
        'SF:package:app/a.dart\nDA:1,1\n'
        'SF:package:app/b.dart\nDA:2,1\n'
        'SF:package:app/c.dart\nDA:3,0\n',
      );
    });

    test('rejects a gzipped run with corrupt data', () {
      // Gzip magic bytes followed by garbage.
      final corrupt = base64.encode([0x1f, 0x8b, 0x08, 0x00, 1, 2, 3, 4, 5]);
      final w = JacocoExecWriter()
        ..header()
        ..sessionInfo('PATROL_DART_COV:run-1:1:1:$corrupt');

      expect(
        () => splitJacocoExec(w.toBytes()),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('corrupt gzipped'), contains('run-1')),
          ),
        ),
      );
    });

    test('rejects a gzipped run that was cut off', () {
      final gzipped = gzip.encode(utf8.encode('SF:a\nDA:1,1\n' * 1000));
      // dart:io inflates a cut-off stream without complaining.
      final cutOff = base64.encode(gzipped.sublist(0, gzipped.length - 8));
      final w = JacocoExecWriter()
        ..header()
        ..sessionInfo('PATROL_DART_COV:run-1:1:1:$cutOff');

      expect(
        () => splitJacocoExec(w.toBytes()),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('corrupt gzipped'),
          ),
        ),
      );
    });

    test('rejects a run missing a chunk even when others are complete', () {
      final w = JacocoExecWriter()
        ..header()
        ..dartChunk(1, 1, 'ok\n', runId: '100-1')
        ..dartChunk(1, 2, 'half\n', runId: '200-2');

      expect(
        () => splitJacocoExec(w.toBytes()),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('incomplete'), contains('200-2')),
          ),
        ),
      );
    });

    test('produces empty LCOV when there are no patrol chunks', () {
      final w = JacocoExecWriter()
        ..header()
        ..sessionInfo('only-standard')
        ..executionData(1, 'A', 3);

      final result = splitJacocoExec(w.toBytes());

      expect(result.dartChunks, 0);
      expect(result.dartLcov, isEmpty);
      expect(result.jacocoSessions, 1);
    });

    test('rejects a truncated header', () {
      expect(
        () => splitJacocoExec(Uint8List.fromList([0x01, 0x02])),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects an unknown block type', () {
      final w = JacocoExecWriter()..header();
      final bytes = BytesBuilder()
        ..add(w.toBytes())
        ..addByte(0x99); // unknown block

      expect(
        () => splitJacocoExec(bytes.toBytes()),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects a missing chunk (truncated payload)', () {
      final w = JacocoExecWriter()
        ..header()
        ..dartChunk(1, 3, 'first\n')
        ..dartChunk(2, 3, 'second\n');
      // seq 3 never arrived (e.g. BrowserStack truncated the response).

      expect(
        () => splitJacocoExec(w.toBytes()),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('got 2 of 3'), contains('[3]')),
          ),
        ),
      );
    });

    test('rejects a duplicate chunk sequence', () {
      final w = JacocoExecWriter()
        ..header()
        ..dartChunk(1, 2, 'first\n')
        ..dartChunk(1, 2, 'dup\n')
        ..dartChunk(2, 2, 'second\n');

      expect(
        () => splitJacocoExec(w.toBytes()),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('duplicate'),
          ),
        ),
      );
    });

    test('rejects inconsistent chunk totals', () {
      final w = JacocoExecWriter()
        ..header()
        ..dartChunk(1, 2, 'first\n')
        ..dartChunk(2, 3, 'second\n');

      expect(
        () => splitJacocoExec(w.toBytes()),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('inconsistent'),
          ),
        ),
      );
    });
  });

  group('mergeLcovRecords', () {
    test('passes through a single record unchanged (modulo TN:)', () {
      const lcov =
          'TN:a\n'
          'SF:package:app/a.dart\n'
          'DA:1,1\n'
          'DA:2,0\n'
          'LF:2\n'
          'LH:1\n'
          'end_of_record\n';

      expect(
        mergeLcovRecords(lcov),
        'SF:package:app/a.dart\n'
        'DA:1,1\n'
        'DA:2,0\n'
        'LF:2\n'
        'LH:1\n'
        'end_of_record\n',
      );
    });

    test('unions hit lines across records for the same file', () {
      // test A covered line 1, test B covered line 2 of the same file: neither
      // record alone shows the other line as hit, so a naive concatenation
      // could let test B's record shadow test A's data for line 1.
      const lcov =
          'TN:a\n'
          'SF:package:app/shared.dart\n'
          'DA:1,3\n'
          'DA:2,0\n'
          'LF:2\n'
          'LH:1\n'
          'end_of_record\n'
          'TN:b\n'
          'SF:package:app/shared.dart\n'
          'DA:1,0\n'
          'DA:2,5\n'
          'LF:2\n'
          'LH:1\n'
          'end_of_record\n';

      expect(
        mergeLcovRecords(lcov),
        'SF:package:app/shared.dart\n'
        'DA:1,3\n'
        'DA:2,5\n'
        'LF:2\n'
        'LH:2\n'
        'end_of_record\n',
      );
    });

    test('keeps distinct files as separate records, order preserved', () {
      const lcov =
          'SF:package:app/a.dart\n'
          'DA:1,1\n'
          'LF:1\n'
          'LH:1\n'
          'end_of_record\n'
          'SF:package:app/b.dart\n'
          'DA:1,0\n'
          'LF:1\n'
          'LH:0\n'
          'end_of_record\n';

      expect(mergeLcovRecords(lcov), lcov);
    });

    test('returns empty string for empty input', () {
      expect(mergeLcovRecords(''), isEmpty);
    });
  });
}
