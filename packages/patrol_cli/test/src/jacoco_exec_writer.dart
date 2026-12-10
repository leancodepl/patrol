import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

/// Mirrors the subset of JaCoCo's binary writer that the splitter reads, so the
/// tests can build realistic `.ec` byte streams (big-endian primitives,
/// Java-style modified UTF-8, CompactDataOutput packed boolean arrays).
class JacocoExecWriter {
  final BytesBuilder _b = BytesBuilder();

  Uint8List toBytes() => _b.toBytes();

  void _u8(int v) => _b.addByte(v & 0xFF);

  void _u16(int v) {
    _b
      ..addByte((v >> 8) & 0xFF)
      ..addByte(v & 0xFF);
  }

  void _i64(int v) {
    final d = ByteData(8)..setInt64(0, v);
    _b.add(d.buffer.asUint8List());
  }

  void _utf(String s) {
    final bytes = utf8.encode(s);
    _u16(bytes.length);
    _b.add(bytes);
  }

  void _varInt(int value) {
    var v = value;
    while ((v & ~0x7F) != 0) {
      _u8((v & 0x7F) | 0x80);
      v >>= 7;
    }
    _u8(v & 0x7F);
  }

  void header() {
    _u8(0x01); // BLOCK_HEADER
    _u16(0xC0C0); // magic
    _u16(0x1007); // version
  }

  void sessionInfo(String id, {int start = 0, int dump = 0}) {
    _u8(0x10); // BLOCK_SESSIONINFO
    _utf(id);
    _i64(start);
    _i64(dump);
  }

  /// Without [runId] writes the older id format (pre per-test runs).
  void dartChunk(int seq, int total, String lcov, {String? runId}) {
    final b64 = base64.encode(utf8.encode(lcov));
    final runPrefix = runId == null ? '' : '$runId:';
    sessionInfo('PATROL_DART_COV:$runPrefix$seq:$total:$b64');
  }

  /// Writes [lcov] the way Patrol 5 does: gzipped, then split into chunks of
  /// [chunkSize] bytes.
  void gzippedDartRun(String lcov, {String? runId, int chunkSize = 48000}) {
    final payload = gzip.encode(utf8.encode(lcov));
    final total = (payload.length + chunkSize - 1) ~/ chunkSize;
    final runPrefix = runId == null ? '' : '$runId:';
    for (var i = 0; i < total; i++) {
      final end = (i + 1) * chunkSize;
      final chunk = payload.sublist(
        i * chunkSize,
        end > payload.length ? payload.length : end,
      );
      sessionInfo(
        'PATROL_DART_COV:$runPrefix${i + 1}:$total:${base64.encode(chunk)}',
      );
    }
  }

  void executionData(int classId, String name, int probeCount) {
    _u8(0x11); // BLOCK_EXECUTIONDATA
    _i64(classId);
    _utf(name);
    _varInt(probeCount);
    final byteCount = (probeCount + 7) >> 3;
    _b.add(Uint8List(byteCount)); // packed bits, content irrelevant to reader
  }
}
