import 'common.dart';

void main() {
  patrol('double taps a native view', ($) async {
    await createApp($);

    expect($('Double tap me'), findsOneWidget);

    await $.platform.ios.doubleTap(IOSSelector(label: 'Double tap me'));
    await $.pumpAndSettle();

    expect($('Double tapped'), findsOneWidget);
  }, tags: ['ios', 'simulator', 'physical_device']);
}
