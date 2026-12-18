import 'package:e2e_app/text_fields_screen.dart';

import 'common.dart';

void main() {
  patrol('Can enter text into same field twice', ($) async {
    await $.pumpWidgetAndSettle(const TextFieldsScreen());
    await $.pumpAndSettle();

    // Enter text into the first text field.
    await $(#textField1).enterText('User');
    await $(#buttonFocus).tap();
    expect($('User'), findsOneWidget);

    // Enter text into the first text field again. After focusing on the button.
    await $(#textField1).enterText('User2');
    await $(#buttonUnfocus).tap();
    expect($('User'), findsNothing);
    expect($('User2'), findsOneWidget);

    // Enter text into the first text field again. After unfocusing the button.
    // Then enter text into the second text field and into the first field again.
    await $(#textField1).enterText('User3');
    await $(#textField2).enterText('User4');
    await $(#textField1).enterText('User5');
    await $(#textField1).enterText('User6');
    expect($('User2'), findsNothing);
    expect($('User3'), findsNothing);
    expect($('User4'), findsOneWidget);
    expect($('User6'), findsOneWidget);
  }, tags: ['android', 'emulator', 'ios', 'simulator']);
}
