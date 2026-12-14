import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:patrol_cli/patrol_cli.dart' show Device, TargetPlatform;

enum ScreenshotPlatform {
  android('adb'),
  ios('xcrun');

  const ScreenshotPlatform(this.command);

  final String command;

  static ScreenshotPlatform fromDevice(Device device) =>
      switch (device.targetPlatform) {
        TargetPlatform.android => ScreenshotPlatform.android,
        TargetPlatform.iOS => ScreenshotPlatform.ios,
        _ => throw ArgumentError(
          'Screenshot not supported for platform: '
          '${device.targetPlatform.name}',
        ),
      };
}

/// Builds the `adb` args that target [device] specifically, so the capture
/// doesn't fail (or silently hit the wrong device) when multiple
/// devices/emulators are attached.
List<String> androidScreenshotArgs(Device device) => [
  '-s',
  device.id,
  'exec-out',
  'screencap',
  '-p',
];

/// Builds the `simctl` args that target [device] and write to [outputPath].
///
/// `simctl io screenshot` writes atomically (temp file + rename) in the
/// destination directory, so `outputPath` must be a real, writable path —
/// not `/dev/stdout`, which fails there with a permission error.
List<String> iosScreenshotArgs(Device device, String outputPath) => [
  'simctl',
  'io',
  device.id,
  'screenshot',
  '--type=png',
  outputPath,
];

abstract final class ScreenshotService {
  static const _maxHeight = 800;

  static Future<CallToolResult> handleScreenshotRequest(Device? device) async {
    try {
      if (device == null) {
        return const CallToolResult(
          content: [
            TextContent(
              text:
                  'No active patrol session. '
                  'Run a test first so the device platform can be detected.',
            ),
          ],
          isError: true,
        );
      }

      final platform = ScreenshotPlatform.fromDevice(device);
      final bytes = await _captureScreenshot(platform, device);
      final base64Data = base64Encode(bytes);

      return CallToolResult(
        content: [ImageContent(data: base64Data, mimeType: 'image/png')],
      );
    } catch (err) {
      // Catches both Exception and Error (err.g. ArgumentError from
      // unsupported platform).
      return CallToolResult(
        content: [TextContent(text: 'Failed to capture screenshot: $err')],
        isError: true,
      );
    }
  }

  static Future<Uint8List> _captureScreenshot(
    ScreenshotPlatform platform,
    Device device,
  ) async {
    final rawBytes = switch (platform) {
      ScreenshotPlatform.android => await _captureFromStdout(device),
      ScreenshotPlatform.ios => await _captureViaTempFile(device),
    };

    _validatePng(rawBytes);
    return _resizeImage(rawBytes);
  }

  static Future<Uint8List> _captureFromStdout(Device device) async {
    final process = await Process.start(
      ScreenshotPlatform.android.command,
      androidScreenshotArgs(device),
    );

    final bytes = await process.stdout.expand((chunk) => chunk).toList();

    final exitCode = await process.exitCode;
    if (exitCode != 0) {
      final stderr = await process.stderr.transform(utf8.decoder).join();
      throw Exception('Failed to capture screenshot: $stderr');
    }

    return Uint8List.fromList(bytes);
  }

  static Future<Uint8List> _captureViaTempFile(Device device) async {
    final tempFile = File(
      '${Directory.systemTemp.path}/patrol_mcp_screenshot_'
      '${DateTime.now().microsecondsSinceEpoch}.png',
    );

    try {
      final process = await Process.start(
        ScreenshotPlatform.ios.command,
        iosScreenshotArgs(device, tempFile.path),
      );

      final stderrFuture = process.stderr.transform(utf8.decoder).join();
      final exitCode = await process.exitCode;
      if (exitCode != 0) {
        throw Exception('Failed to capture screenshot: ${await stderrFuture}');
      }

      return await tempFile.readAsBytes();
    } finally {
      if (tempFile.existsSync()) {
        await tempFile.delete();
      }
    }
  }

  /// Throws if the captured bytes don't start with a valid PNG header.
  /// Any text the capture command printed in place of image data is
  /// included in the exception message so users can diagnose the issue.
  static void _validatePng(Uint8List bytes) {
    const pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

    if (bytes.length >= pngSignature.length &&
        pngSignature.indexed.every((e) => bytes[e.$1] == e.$2)) {
      return;
    }

    final prefixBytes = bytes.length > 512 ? bytes.sublist(0, 512) : bytes;
    final prefix = String.fromCharCodes(
      prefixBytes.where((b) => b >= 0x20 && b < 0x7F),
    );

    throw Exception(
      'Screenshot capture returned invalid image data.\n'
      'Output prefix: $prefix',
    );
  }

  static Uint8List _resizeImage(Uint8List bytes) {
    try {
      final image = img.decodeImage(bytes);
      if (image == null || image.height <= _maxHeight) {
        return bytes;
      }

      final resized = img.copyResize(image, height: _maxHeight);
      return Uint8List.fromList(img.encodePng(resized));
    } on Exception {
      return bytes;
    }
  }
}
