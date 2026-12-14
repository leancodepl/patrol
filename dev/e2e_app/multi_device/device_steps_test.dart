import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

void main() {
  patrolTest('taps only deviceA', ($) async {
    final count = ValueNotifier(0);
    addTearDown(count.dispose);
    await $.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: count,
          builder: (context, value, _) => TextButton(
            key: const ValueKey('increment'),
            onPressed: () => count.value++,
            child: Text('Count $value'),
          ),
        ),
      ),
    );

    await $.device('deviceA').tap(#increment);
    await $.device('deviceA').run((a) async {
      await a('Count 1').waitUntilVisible();
    });
    await $.device('deviceB').run((b) async {
      await b('Count 0').waitUntilVisible();
    });
  });
}
