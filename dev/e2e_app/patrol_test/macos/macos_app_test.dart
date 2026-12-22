import '../common.dart';

void main() {
  patrol('taps around', ($) async {
    await tapAround($);
  }, tags: ['macos']);

  patrol('taps around test to skip', skip: true, ($) async {
    await tapAround($);
  }, tags: ['macos']);
}
