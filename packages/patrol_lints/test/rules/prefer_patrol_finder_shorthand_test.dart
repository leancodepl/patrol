import 'package:patrol_lints/src/rules/prefer_patrol_finder_shorthand.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import '../support.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(PreferPatrolFinderShorthandTest);
  });
}

const _header = r'''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

final key = Key('k');

void main() {
  patrolTest('t', ($) async {
''';

const _footer = '''
  });
}
''';

String _test(String body) => '$_header$body$_footer';

@reflectiveTest
class PreferPatrolFinderShorthandTest extends PatrolRuleTest {
  @override
  void setUp() {
    rule = PreferPatrolFinderShorthand();
    super.setUp();
    registerFix(
      PreferPatrolFinderShorthand.code,
      PreferPatrolFinderShorthandFix.new,
    );
  }

  Future<void> test_find_by_key_with_variable() => assertFixed(
    _test(r'''
    await $([!find.byKey(key)!]).tap();
'''),
    _test(r'''
    await $(key).tap();
'''),
  );

  Future<void> test_key_literal_becomes_symbol() => assertFixed(
    _test(r'''
    await $([!find.byKey(const Key('signIn'))!]).tap();
    await $([!Key('email')!]).enterText('a');
    await $([!const ValueKey('password')!]).enterText('b');
    await $([!ValueKey<String>('submit')!]).tap();
'''),
    _test(r'''
    await $(#signIn).tap();
    await $(#email).enterText('a');
    await $(#password).enterText('b');
    await $(#submit).tap();
'''),
  );

  Future<void> test_key_that_is_not_a_symbol_is_kept() => assertFixed(
    _test(r'''
    await $([!find.byKey(Key('sign-in'))!]).tap();
    await $(Key('sign-in')).tap();
    await $(Key('class')).tap();
    await $(ValueKey(1)).tap();
'''),
    _test(r'''
    await $(Key('sign-in')).tap();
    await $(Key('sign-in')).tap();
    await $(Key('class')).tap();
    await $(ValueKey(1)).tap();
'''),
  );

  Future<void> test_other_finders() => assertFixed(
    _test(r'''
    await $([!find.text('Log in')!]).tap();
    await $([!find.text('Log in', findRichText: true)!]).tap();
    await $([!find.byType(Text)!]).enterText('a');
    await $([!find.byIcon(Icons.alarm)!]).tap();
    await $([!find.textContaining(RegExp('in'))!]).tap();
    await $([!find.byWidget(const Text('a'))!]).tap();
'''),
    _test(r'''
    await $('Log in').tap();
    await $('Log in').tap();
    await $(Text).enterText('a');
    await $(Icons.alarm).tap();
    await $(RegExp('in')).tap();
    await $(const Text('a')).tap();
'''),
  );

  Future<void> test_on_patrol_finder_methods() => assertFixed(
    _test(r'''
    await $(Scaffold).$([!find.text('a')!]).tap();
    await $(Scaffold).containing([!find.byKey(key)!]).tap();
'''),
    _test(r'''
    await $(Scaffold).$('a').tap();
    await $(Scaffold).containing(key).tap();
'''),
  );

  Future<void> test_descendant_and_nested_dollar() => assertFixed(
    _test(r'''
    await $([!find.descendant(of: find.byType(Scaffold), matching: find.text('a'))!]).tap();
    await $([!$(#a)!]).tap();
'''),
    _test(r'''
    await $(Scaffold).$('a').tap();
    await $(#a).tap();
'''),
  );

  Future<void> test_not_equivalent_finders_ignored() => assertNoDiagnostics(
    _test(r'''
    await $(find.byKey(key, skipOffstage: false)).tap();
    await $(find.text('a', findRichText: false)).tap();
    await $(find.textContaining('a')).tap();
    await $(find.descendant(of: find.byType(Scaffold), matching: find.text('a'), matchRoot: true)).tap();
    await $(#a).$(find.descendant(of: find.byType(Scaffold), matching: find.text('a'))).tap();
'''),
  );

  Future<void> test_short_forms_ignored() => assertNoDiagnostics(
    _test(r'''
    final Finder finder = find.text('a');
    await $(#a).tap();
    await $('a').tap();
    await $(Text).$(Icons.alarm).tap();
    await $(key).tap();
    await $(finder).tap();
'''),
  );
}
