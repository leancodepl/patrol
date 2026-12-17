import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  const bounds = Rectangle(minX: 10, minY: 20, maxX: 50, maxY: 60);

  test('preserves Android bounds and the platform-provided center', () {
    const center = Point2D(x: 27, y: 39);
    final view = NativeView.fromAndroid(
      const AndroidNativeView(
        childCount: 0,
        isCheckable: false,
        isChecked: false,
        isClickable: true,
        isEnabled: true,
        isFocusable: false,
        isFocused: false,
        isLongClickable: false,
        isScrollable: false,
        isSelected: false,
        visibleBounds: bounds,
        visibleCenter: center,
        children: [],
      ),
    );

    expect(view.bounds, bounds);
    expect(view.center, center);
  });

  test('preserves the iOS frame and calculates its center', () {
    final view = NativeView.fromIOS(
      const IOSNativeView(
        children: [],
        elementType: IOSElementType.button,
        identifier: 'button',
        label: 'Button',
        title: '',
        hasFocus: false,
        isEnabled: true,
        isSelected: false,
        frame: bounds,
      ),
    );

    expect(view.bounds, bounds);
    expect(view.center, const Point2D(x: 30, y: 40));
  });
}
