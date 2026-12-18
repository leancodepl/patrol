import 'package:e2e_app/keys.dart';
import 'package:e2e_app/text_fields_screen.dart';

import '../common.dart';

void main() {
  patrol('enterText lands after focus moved to another widget', ($) async {
    await $.pumpWidgetAndSettle(const TextFieldsScreen());

    await $(K.textField1).enterText('first');
    await $(K.buttonFocus).tap();
    await $(K.textField1).enterText('second');

    expect($('first'), findsNothing);
    expect($('second'), findsOneWidget);
  });

  patrol('enterText lands after the field was unfocused', ($) async {
    await $.pumpWidgetAndSettle(const TextFieldsScreen());

    await $(K.textField1).enterText('first');
    await $(K.buttonUnfocus).tap();
    await $(K.textField1).enterText('second');

    expect($('first'), findsNothing);
    expect($('second'), findsOneWidget);
  });
}
