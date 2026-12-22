// It's just a test. We can ignore these rules here.
// ignore_for_file: leancode_lint/avoid_single_child_in_multi_child_widgets, leancode_lint/never_discard_build_context
import 'dart:async';

import 'package:flutter/foundation.dart';
// package:material_ui needs Flutter 3.47+, above the supported minimum.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol_finders/src/custom_finders/custom_finders.dart';

import 'utils/long_screen_with_partially_visible_widget.dart';
import 'utils/screen_with_partially_visible_widget.dart';
import 'utils/set_physical_size.dart';

void main() {
  group('PatrolTester', () {
    group('tap()', () {
      patrolWidgetTest('throws exception when no widget to tap on is found', (
        tester,
      ) async {
        await tester.pumpWidget(const MaterialApp());

        await expectLater(
          () => tester.tap(find.text('some text')),
          throwsA(isA<WaitUntilVisibleTimeoutException>()),
        );
      });

      patrolWidgetTest('taps on widget and pumps', (tester) async {
        var count = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (state, setState) => Column(
                children: [
                  Text('count: $count'),
                  GestureDetector(
                    onTap: () => setState(() => count++),
                    child: const Text('Tap'),
                  ),
                ],
              ),
            ),
          ),
        );

        await tester.tap(find.text('Tap'));

        expect(find.text('count: 1'), findsOneWidget);
      });

      patrolWidgetTest('taps on the first widget by default and pumps', (
        tester,
      ) async {
        var count = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (state, setState) => Column(
                children: [
                  Text('count: $count'),
                  GestureDetector(
                    onTap: () => setState(() => count++),
                    child: const Text('Tap'),
                  ),
                  GestureDetector(onTap: () {}, child: const Text('Tap')),
                ],
              ),
            ),
          ),
        );

        await tester.tap(find.text('Tap'));
        expect(find.text('count: 1'), findsOneWidget);
      });

      patrolWidgetTest('is guarded', (tester) async {
        await tester.pumpWidget(const MaterialApp(home: Text('Tap')));

        expect(() {
          unawaited(tester.tap(find.text('Tap')));
          unawaited(tester.tap(find.text('Tap')));
        }, throwsAssertionError);
      });

      group('with alignment', () {
        patrolWidgetTest('finds no widgets', (tester) async {
          const width = 300.0;
          setPhysicalSize(tester.tester, width);

          await tester.pumpWidget(
            ScreenWithPartiallyVisibleWidget(
              width: width,
              testedWidget: ElevatedButton(
                onPressed: () {},
                child: const Text('some text'),
              ),
            ),
          );

          await expectLater(
            () => tester.tap(
              find.byType(ElevatedButton),
              alignment: Alignment.centerRight,
            ),
            throwsA(isA<WaitUntilVisibleTimeoutException>()),
          );
        });

        patrolWidgetTest('finds widgets', (tester) async {
          const width = 300.0;
          setPhysicalSize(tester.tester, width);

          var counter = 0;

          await tester.pumpWidget(
            ScreenWithPartiallyVisibleWidget(
              width: width,
              testedWidget: ElevatedButton(
                onPressed: () {
                  counter++;
                },
                child: const Text('some text'),
              ),
            ),
          );

          await tester.tap(
            find.byType(ElevatedButton),
            alignment: Alignment.topLeft,
          );

          expect(counter, 1);
        });
      });
    });

    group('enterText()', () {
      patrolWidgetTest(
        'throws exception when no widget to enter text in is found',
        (tester) async {
          await tester.pumpWidget(const MaterialApp());

          await expectLater(
            () => tester.enterText(find.text('some text'), 'some text'),
            throwsA(isA<WaitUntilVisibleTimeoutException>()),
          );
        },
      );

      patrolWidgetTest('throws StateError when widget is not EditableText', (
        tester,
      ) async {
        await tester.pumpWidget(
          const MaterialApp(home: Text('not a TextField')),
        );

        await expectLater(
          () => tester.enterText(find.text('not a TextField'), 'some text'),
          throwsStateError,
        );
      });

      patrolWidgetTest(
        'enters text when the target widget has an EditableText descendant',
        (tester) async {
          var content = '';
          await tester.pumpWidgetAndSettle(
            MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (state, setState) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('content: $content'),
                      TextField(
                        onChanged: (newValue) {
                          setState(() => content = newValue);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );

          await tester.enterText(find.byType(Scaffold), 'some input');
          expect(find.text('content: some input'), findsOneWidget);
        },
      );

      patrolWidgetTest('enters text in widget and pumps', (tester) async {
        var content = '';
        await tester.pumpWidgetAndSettle(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (state, setState) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('content: $content'),
                    TextField(
                      onChanged: (newValue) =>
                          setState(() => content = newValue),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.enterText(find.byType(TextField), 'some input');
        expect(find.text('content: some input'), findsOneWidget);
      });

      // The unfocus and testTextInput assertions in the three tests below don't
      // hold on web, where enterText() skips that path.
      patrolWidgetTest('unfocuses already focused field after entering text', (
        tester,
      ) async {
        final controller = TextEditingController(text: 'initial input');
        final focusNode = FocusNode();
        final valuesOnUnfocus = <String>[];
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        focusNode.addListener(() {
          if (!focusNode.hasFocus) {
            valuesOnUnfocus.add(controller.text);
          }
        });

        await tester.pumpWidgetAndSettle(
          MaterialApp(
            home: Scaffold(
              body: TextField(
                autofocus: true,
                controller: controller,
                focusNode: focusNode,
              ),
            ),
          ),
        );
        expect(focusNode.hasFocus, true);

        await tester.enterText(find.byType(TextField), 'updated input');

        expect(controller.text, 'updated input');
        expect(focusNode.hasFocus, false);
        expect(valuesOnUnfocus, isNotEmpty);
        expect(valuesOnUnfocus.first, 'updated input');
        expect(valuesOnUnfocus, isNot(contains('initial input')));
      }, skip: kIsWeb);

      patrolWidgetTest('runs on-unfocus validation after entering text', (
        tester,
      ) async {
        final controller = TextEditingController(text: 'initial input');
        final focusNode = FocusNode();
        final validatedValues = <String?>[];
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        await tester.pumpWidgetAndSettle(
          MaterialApp(
            home: Scaffold(
              body: TextFormField(
                autofocus: true,
                autovalidateMode: AutovalidateMode.onUnfocus,
                controller: controller,
                focusNode: focusNode,
                validator: (value) {
                  validatedValues.add(value);
                  return null;
                },
              ),
            ),
          ),
        );
        validatedValues.clear();
        expect(focusNode.hasFocus, true);

        await tester.enterText(find.byType(TextFormField), 'updated input');

        expect(controller.text, 'updated input');
        expect(validatedValues, isNotEmpty);
        expect(validatedValues.first, 'updated input');
        expect(validatedValues, isNot(contains('initial input')));
      }, skip: kIsWeb);

      patrolWidgetTest(
        'keeps already focused field focused when hideKeyboard is false',
        skip: kIsWeb,
        (tester) async {
          final controller = TextEditingController(text: 'initial input');
          final focusNode = FocusNode();
          addTearDown(controller.dispose);
          addTearDown(focusNode.dispose);

          await tester.pumpWidgetAndSettle(
            MaterialApp(
              home: Scaffold(
                body: TextField(
                  autofocus: true,
                  controller: controller,
                  focusNode: focusNode,
                ),
              ),
            ),
          );
          expect(focusNode.hasFocus, true);

          await tester.enterText(
            find.byType(TextField),
            'updated input',
            hideKeyboard: false,
          );

          expect(controller.text, 'updated input');
          expect(focusNode.hasFocus, true);
          expect(
            tester.tester.testTextInput.editingState?['text'],
            'updated input',
          );
        },
      );

      patrolWidgetTest('enters text in the same field multiple times', (
        tester,
      ) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);

        await tester.pumpWidgetAndSettle(
          MaterialApp(
            home: Scaffold(body: TextField(controller: controller)),
          ),
        );

        await tester.enterText(find.byType(TextField), 'first input');
        expect(controller.text, 'first input');

        await tester.enterText(find.byType(TextField), 'second input');
        expect(controller.text, 'second input');
      });

      patrolWidgetTest('enters text in the first widget by default and pumps', (
        tester,
      ) async {
        var content = '';
        await tester.pumpWidgetAndSettle(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (state, setState) => Column(
                  children: [
                    Text('content: $content'),
                    TextField(
                      onChanged: (newValue) =>
                          setState(() => content = newValue),
                    ),
                    TextField(onChanged: (_) {}),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.enterText(find.byType(TextField), 'some text');
        expect(find.text('content: some text'), findsOneWidget);
      });

      patrolWidgetTest('is guarded', (tester) async {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: TextField())),
        );

        expect(() {
          unawaited(tester.enterText(find.byType(TextField), 'some text'));
          unawaited(tester.enterText(find.byType(TextField), 'some text'));
        }, throwsAssertionError);
      });

      group('with alignment', () {
        patrolWidgetTest('finds no widgets', (tester) async {
          const width = 300.0;
          setPhysicalSize(tester.tester, width);

          await tester.pumpWidget(
            const ScreenWithPartiallyVisibleWidget(
              width: width,
              testedWidget: TextField(),
            ),
          );

          await expectLater(
            () => tester.enterText(
              find.byType(TextField),
              'text',
              alignment: Alignment.centerRight,
            ),
            throwsA(isA<WaitUntilVisibleTimeoutException>()),
          );
        });

        patrolWidgetTest('finds widgets', (tester) async {
          const width = 300.0;
          setPhysicalSize(tester.tester, width);

          final controller = TextEditingController();

          await tester.pumpWidget(
            ScreenWithPartiallyVisibleWidget(
              width: width,
              testedWidget: TextField(controller: controller),
            ),
          );

          const input = 'text';

          await tester.enterText(
            find.byType(TextField),
            input,
            alignment: Alignment.centerLeft,
          );

          expect(controller.text, input);
        });
      });
    });

    group('dragUntilExists()', () {
      patrolWidgetTest('drags without a fling when a single call asks for it', (
        tester,
      ) async {
        final controller = ScrollController();
        await tester.pumpWidget(_ListOf40Items(controller: controller));
        await tester.dragUntilExists(
          finder: find.text('item 20'),
          view: find.byType(Scrollable),
          moveStep: const Offset(0, -defaultScrollDelta),
          dragWithoutFling: true,
        );

        // each drag moves exactly 3 steps, a fling would add to it
        final drags = controller.offset / (3 * defaultScrollDelta);
        expect(drags, moreOrLessEquals(drags.roundToDouble(), epsilon: 0.001));
      });

      patrolWidgetTest(
        'throws exception when no Scrollable is found within timeout',
        (tester) async {
          await tester.pumpWidget(const MaterialApp());

          await expectLater(
            () => tester.dragUntilExists(
              finder: find.text('text'),
              view: find.byType(Scrollable),
              moveStep: const Offset(0, defaultScrollDelta),
            ),
            // because it was waiting for a Scrollable to appear
            throwsA(isA<WaitUntilVisibleTimeoutException>()),
          );
        },
      );

      patrolWidgetTest(
        'reports elapsed duration when maxIteration is reached',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: ListView(children: const [Text('one'), Text('two')]),
            ),
          );

          await expectLater(
            () => tester.dragUntilExists(
              finder: find.text('three'),
              view: find.byType(Scrollable),
              moveStep: const Offset(0, defaultScrollDelta),
              maxIteration: 2,
              dragDuration: const Duration(milliseconds: 100),
              settlePolicy: SettlePolicy.noSettle,
            ),
            throwsA(
              isA<WaitUntilExistsTimeoutException>().having(
                (exception) => exception.duration,
                'duration',
                const Duration(milliseconds: 200),
              ),
            ),
          );
        },
      );

      patrolWidgetTest('drags to existing and visible widget', (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: SingleChildScrollView(
              child: Column(children: [Text('some text')]),
            ),
          ),
        );

        expect(find.text('some text').hitTestable(), findsOneWidget);

        await tester.dragUntilExists(
          finder: find.text('some text'),
          view: find.byType(Scrollable),
          moveStep: const Offset(0, defaultScrollDelta),
        );

        expect(find.text('some text').hitTestable(), findsOneWidget);
      });

      patrolWidgetTest(
        'drags to existing but not visible widget in Scrollable appearing late',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: FutureBuilder(
                future: Future<void>.delayed(const Duration(milliseconds: 300)),
                builder: (context, snapshot) {
                  return LayoutBuilder(
                    builder: (_, constraints) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const CircularProgressIndicator();
                      }

                      return ListView(
                        children: [
                          const Text('top text'),
                          SizedBox(height: constraints.maxHeight * 2),
                          const Text('bottom text'),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          );

          expect(find.text('top text').hitTestable(), findsNothing);
          expect(find.text('bottom text').hitTestable(), findsNothing);

          await tester.dragUntilExists(
            finder: find.text('top text'),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, -defaultScrollDelta),
          );
          expect(find.text('top text').hitTestable(), findsOneWidget);
          expect(find.text('bottom text'), findsNothing);

          final initialScrollPosition = tester.tester
              .firstWidget<Scrollable>(find.byType(Scrollable))
              .controller
              ?.position
              .pixels;

          await tester.dragUntilExists(
            finder: find.text('bottom text'),
            view: find.byType(Scrollable),
            // defaultScrollDelta can't be used, because it not possible
            // to achieve a state, in which 'bottom text' exists, but
            // is not visible
            moveStep: const Offset(0, -16),
            maxIteration: 100,
          );

          final finalScrollPosition = tester.tester
              .firstWidget<Scrollable>(find.byType(Scrollable))
              .controller
              ?.position
              .pixels;

          expect(find.text('top text').hitTestable(), findsNothing);
          expect(find.text('bottom text'), findsOneWidget);
          expect(find.text('bottom text').hitTestable(), findsNothing);
          expect(initialScrollPosition, isZero);
          expect(finalScrollPosition, isPositive);
        },
      );

      patrolWidgetTest(
        'drags to existing and visible widget in the first Scrollable',
        (tester) async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Column(
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(children: [Text('text 1'), Text('text 1')]),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(children: [Text('text 2')]),
                  ),
                ],
              ),
            ),
          );

          expect(find.text('text 1').hitTestable(), findsNWidgets(2));
          expect(find.text('text 2').hitTestable(), findsOneWidget);

          await tester.dragUntilExists(
            finder: find.text('text 1'),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, defaultScrollDelta),
          );

          expect(find.text('text 1').hitTestable(), findsNWidgets(2));
          expect(find.text('text 2').hitTestable(), findsOneWidget);

          await tester.dragUntilExists(
            finder: find.text('text 2'),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, defaultScrollDelta),
          );

          expect(find.text('text 1').hitTestable(), findsNWidgets(2));
          expect(find.text('text 2').hitTestable(), findsOneWidget);
        },
      );
    });

    group('dragUntilVisible()', () {
      patrolWidgetTest(
        'throws exception when no Scrollable is found within timeout',
        (tester) async {
          await tester.pumpWidget(const MaterialApp());

          await expectLater(
            () => tester.dragUntilVisible(
              finder: find.text('text'),
              view: find.byType(Scrollable),
              moveStep: const Offset(0, defaultScrollDelta),
            ),
            // because it was waiting for a Scrollable to appear
            throwsA(isA<WaitUntilVisibleTimeoutException>()),
          );
        },
      );

      patrolWidgetTest(
        'reports elapsed duration when maxIteration is reached',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: ListView(children: const [Text('one'), Text('two')]),
            ),
          );

          await expectLater(
            () => tester.dragUntilVisible(
              finder: find.text('three'),
              view: find.byType(Scrollable),
              moveStep: const Offset(0, defaultScrollDelta),
              maxIteration: 2,
              dragDuration: const Duration(milliseconds: 100),
              settlePolicy: SettlePolicy.noSettle,
            ),
            throwsA(
              isA<WaitUntilVisibleTimeoutException>().having(
                (exception) => exception.duration,
                'duration',
                const Duration(milliseconds: 200),
              ),
            ),
          );
        },
      );

      patrolWidgetTest('flings on after each drag by default', (tester) async {
        final controller = ScrollController();
        await tester.pumpWidget(_ListOf40Items(controller: controller));

        await tester.dragUntilVisible(
          finder: find.text('item 12'),
          view: find.byType(Scrollable),
          moveStep: const Offset(0, -defaultScrollDelta),
        );

        expect(controller.offset, greaterThan(defaultScrollDelta));
      });

      patrolWidgetTest('drags without a fling when a single call asks for it', (
        tester,
      ) async {
        final controller = ScrollController();
        await tester.pumpWidget(_ListOf40Items(controller: controller));

        await tester.dragUntilVisible(
          finder: find.text('item 12'),
          view: find.byType(Scrollable),
          moveStep: const Offset(0, -defaultScrollDelta),
          dragWithoutFling: true,
        );

        expect(controller.offset, moreOrLessEquals(3 * defaultScrollDelta));
      });

      patrolWidgetTest(
        'finds the widget with noSettle when dragging without a fling',
        (tester) async {
          // https://github.com/leancodepl/patrol/issues/3115: with noSettle a
          // fling keeps the scrollable ignoring pointers, so the target is
          // never hit-testable. Without a fling the scrollable is idle again.
          await tester.pumpWidget(
            MaterialApp(
              home: CustomScrollView(
                slivers: [
                  SliverList.list(
                    children: [
                      for (var i = 0; i < 40; i++)
                        SizedBox(height: 50, child: Text('item $i')),
                    ],
                  ),
                ],
              ),
            ),
          );

          await tester.dragUntilVisible(
            finder: find.text('item 20'),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, -defaultScrollDelta),
            settlePolicy: SettlePolicy.noSettle,
            dragWithoutFling: true,
          );

          expect(find.text('item 20').hitTestable(), findsOneWidget);
        },
      );

      patrolWidgetTest(
        'drags 3 steps and stops where the drag ends with dragWithoutFling',
        config: const PatrolTesterConfig(dragWithoutFling: true),
        (tester) async {
          final controller = ScrollController();
          await tester.pumpWidget(_ListOf40Items(controller: controller));

          // item 12 starts just below the 600 px viewport
          await tester.dragUntilVisible(
            finder: find.text('item 12'),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, -defaultScrollDelta),
          );

          expect(controller.offset, moreOrLessEquals(3 * defaultScrollDelta));
        },
      );

      patrolWidgetTest('drags to existing and visible widget', (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: SingleChildScrollView(
              child: Column(children: [Text('some text')]),
            ),
          ),
        );

        expect(find.text('some text').hitTestable(), findsOneWidget);

        await tester.dragUntilVisible(
          finder: find.text('some text'),
          view: find.byType(Scrollable),
          moveStep: const Offset(0, -defaultScrollDelta),
        );

        expect(find.text('some text').hitTestable(), findsOneWidget);
      });

      patrolWidgetTest(
        'drags to existing but not visible widget in Scrollable appearing late',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: FutureBuilder(
                future: Future<void>.delayed(const Duration(milliseconds: 300)),
                builder: (context, snapshot) {
                  return LayoutBuilder(
                    builder: (_, constraints) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const CircularProgressIndicator();
                      }

                      return SingleChildScrollView(
                        child: Column(
                          children: [
                            const Text('top text'),
                            SizedBox(height: constraints.maxHeight * 2),
                            const Text('bottom text'),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          );

          expect(find.text('top text').hitTestable(), findsNothing);
          expect(find.text('bottom text').hitTestable(), findsNothing);

          await tester.dragUntilVisible(
            finder: find.text('top text'),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, -defaultScrollDelta),
          );
          final initialScrollPosition = tester.tester
              .firstWidget<Scrollable>(find.byType(Scrollable))
              .controller
              ?.position
              .pixels;

          await tester.dragUntilVisible(
            finder: find.text('bottom text'),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, -defaultScrollDelta),
          );

          final finalScrollPosition = tester.tester
              .firstWidget<Scrollable>(find.byType(Scrollable))
              .controller
              ?.position
              .pixels;

          expect(find.text('top text').hitTestable(), findsNothing);
          expect(find.text('bottom text').hitTestable(), findsOneWidget);
          expect(initialScrollPosition, isZero);
          expect(finalScrollPosition, isPositive);
        },
      );

      patrolWidgetTest(
        'drags to existing and visible widget in the first Scrollable',
        (tester) async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Column(
                children: [
                  SingleChildScrollView(
                    child: Column(children: [Text('text 1'), Text('text 1')]),
                  ),
                  SingleChildScrollView(
                    child: Column(children: [Text('text 2')]),
                  ),
                ],
              ),
            ),
          );

          expect(find.text('text 1').hitTestable(), findsNWidgets(2));
          expect(find.text('text 2').hitTestable(), findsOneWidget);

          await tester.dragUntilVisible(
            finder: find.text('text 1'),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, -defaultScrollDelta),
          );

          expect(find.text('text 1').hitTestable(), findsNWidgets(2));
          expect(find.text('text 2').hitTestable(), findsOneWidget);

          await tester.dragUntilVisible(
            finder: find.text('text 2'),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, -defaultScrollDelta),
          );

          expect(find.text('text 1').hitTestable(), findsNWidgets(2));
          expect(find.text('text 2').hitTestable(), findsOneWidget);
        },
      );

      patrolWidgetTest(
        'drags to non-existent and non-visible widget in the first Scrollable',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: FutureBuilder<void>(
                future: Future.delayed(const Duration(milliseconds: 300)),
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const CircularProgressIndicator();
                  }

                  return const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Column(
                          children: [
                            SizedBox(width: 2000),
                            Text('text 1'),
                            Text('text 1'),
                          ],
                        ),
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Column(
                          children: [SizedBox(width: 2000), Text('text 2')],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          );

          expect(find.text('text 1').hitTestable(), findsNothing);
          expect(find.text('text 2').hitTestable(), findsNothing);

          // scroll the first scrollable
          await tester.dragUntilVisible(
            finder: find.text('text 1'),
            view: find.byType(Scrollable),
            moveStep: const Offset(-defaultScrollDelta, 0),
          );

          expect(find.text('text 1').hitTestable(), findsNWidgets(2));
          expect(
            find.text('text 2').hitTestable(),
            findsNothing, // not scrolled yet
          );

          // scroll the second scrollable
          await tester.dragUntilVisible(
            finder: find.text('text 2'),
            view: find.byType(Scrollable).at(1),
            moveStep: const Offset(-defaultScrollDelta, 0),
          );

          expect(find.text('text 1').hitTestable(), findsNWidgets(2));
          expect(find.text('text 2').hitTestable(), findsOneWidget);
        },
      );

      group('with alignment', () {
        patrolWidgetTest('finds no widgets', (tester) async {
          const width = 300.0;
          setPhysicalSize(tester.tester, width);

          await tester.pumpWidget(
            ScreenWithPartiallyVisibleWidget(
              width: width,
              testedWidget: ElevatedButton(
                onPressed: () {},
                child: const Text('some text'),
              ),
            ),
          );

          await expectLater(
            () => tester.dragUntilVisible(
              finder: find.byType(ElevatedButton),
              view: find.byType(Scrollable),
              moveStep: const Offset(0, -defaultScrollDelta),
              alignment: Alignment.centerRight,
            ),
            throwsA(isA<WaitUntilVisibleTimeoutException>()),
          );
        });

        patrolWidgetTest('finds widgets', (tester) async {
          const width = 300.0;
          setPhysicalSize(tester.tester, width);

          await tester.pumpWidget(
            LongScreenWithPartiallyVisibleWidget(
              width: width,
              testedWidget: ElevatedButton(
                onPressed: () {},
                child: const Text('some text'),
              ),
            ),
          );

          expect(
            find.byType(ElevatedButton).hitTestable(at: Alignment.centerLeft),
            findsNothing,
          );

          await tester.dragUntilVisible(
            finder: find.byType(ElevatedButton),
            view: find.byType(Scrollable),
            moveStep: const Offset(0, -defaultScrollDelta),
            alignment: Alignment.centerLeft,
          );

          expect(
            find.byType(ElevatedButton).hitTestable(at: Alignment.centerLeft),
            findsOneWidget,
          );
        });
      });
    });

    patrolWidgetTest(
      'returns a finder matching the first widget that was dragged to',
      (tester) async {
        var count = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  return ListView(
                    children: [
                      Stack(
                        children: [
                          const Center(child: Text('Text')),
                          Center(
                            child: Container(
                              width: 100,
                              height: 100,
                              color: Colors.blue,
                            ),
                          ),
                        ],
                      ),
                      GestureDetector(
                        onTap: () => setState(() => count++),
                        child: const Text('Text'),
                      ),
                      const Text('Text'),
                      Text('Count: $count'),
                    ],
                  );
                },
              ),
            ),
          ),
        );

        final returnedFinder = await tester.dragUntilVisible(
          finder: find.text('Text'),
          view: find.byType(Scrollable),
          moveStep: const Offset(0, defaultScrollDelta),
        );
        await tester.tester.tap(returnedFinder); // tap without safety checks
        await tester.pump();
        expect(find.text('Count: 1'), findsOneWidget);
      },
    );

    group('scrollUntilExists()', () {
      patrolWidgetTest(
        'throws exception when no Scrollable is found within timeout',
        (tester) async {
          await tester.pumpWidget(const MaterialApp());

          await expectLater(
            () => tester.scrollUntilExists(finder: find.text('some text')),
            throwsA(isA<WaitUntilVisibleTimeoutException>()),
          );
        },
      );

      patrolWidgetTest(
        'throws StateError when no widget is found after reaching maxScrolls',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: ListView(children: const [Text('one'), Text('two')]),
            ),
          );

          await expectLater(
            () => tester.scrollUntilExists(finder: find.text('three')),
            throwsA(isA<WaitUntilExistsTimeoutException>()),
          );
        },
      );

      patrolWidgetTest('scrolls to existing and visible widget', (
        tester,
      ) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: SingleChildScrollView(
              child: Column(children: [Text('some text')]),
            ),
          ),
        );

        expect(find.text('some text').hitTestable(), findsOneWidget);

        await tester.scrollUntilExists(finder: find.text('some text'));

        expect(find.text('some text').hitTestable(), findsOneWidget);
      });

      patrolWidgetTest(
        'scrolls to existing and visible widget in the first Scrollable',
        (tester) async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Column(
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(children: [Text('text 1')]),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(children: [Text('text 2')]),
                  ),
                ],
              ),
            ),
          );

          expect(find.text('text 1').hitTestable(), findsOneWidget);
          expect(find.text('text 2').hitTestable(), findsOneWidget);

          await tester.scrollUntilExists(finder: find.text('text 1'));
          await tester.scrollUntilExists(finder: find.text('text 2'));

          expect(find.text('text 1').hitTestable(), findsOneWidget);
          expect(find.text('text 2').hitTestable(), findsOneWidget);
        },
      );

      patrolWidgetTest(
        'scrolls to existing and visible widget in the first Scrollable when '
        'many same widgets are present',
        (tester) async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Column(
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(children: [Text('text 1'), Text('text 1')]),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Text('text 1'),
                  ),
                ],
              ),
            ),
          );

          expect(find.text('text 1').hitTestable(), findsNWidgets(3));

          await tester.scrollUntilExists(finder: find.text('text 1'));

          expect(find.text('text 1').hitTestable(), findsNWidgets(3));
        },
      );

      patrolWidgetTest('scrolls to existing but not visible widget', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            home: LayoutBuilder(
              builder: (_, constraints) {
                return SingleChildScrollView(
                  child: Column(
                    children: [
                      const Text('top text'),
                      SizedBox(height: constraints.maxHeight),
                      const Text('bottom text'),
                    ],
                  ),
                );
              },
            ),
          ),
        );

        expect(find.text('top text').hitTestable(), findsOneWidget);

        expect(find.text('bottom text'), findsOneWidget);
        expect(find.text('bottom text').hitTestable(), findsNothing);

        await tester('bottom text').scrollTo();

        expect(find.text('top text').hitTestable(), findsNothing);
        expect(find.text('bottom text').hitTestable(), findsOneWidget);
      });

      patrolWidgetTest(
        'scrolls to existing but not visible widget in Scrollable appearing late',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: FutureBuilder(
                future: Future<void>.delayed(const Duration(milliseconds: 300)),
                builder: (context, snapshot) {
                  return LayoutBuilder(
                    builder: (_, constraints) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const CircularProgressIndicator();
                      }

                      return ListView(
                        children: [
                          const Text('top text'),
                          SizedBox(height: constraints.maxHeight * 2),
                          const Text('bottom text'),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          );

          expect(find.text('top text').hitTestable(), findsNothing);
          expect(find.text('bottom text').hitTestable(), findsNothing);

          await tester.scrollUntilExists(finder: find.text('top text'));
          expect(find.text('top text').hitTestable(), findsOneWidget);
          expect(find.text('bottom text'), findsNothing);
          await tester.scrollUntilExists(
            finder: find.text('bottom text'),
            // defaultScrollDelta can't be used, because it not possible
            // to achieve a state, in which 'bottom text' exists, but
            // is not visible
            delta: 16,
            maxScrolls: 100,
          );

          expect(find.text('top text').hitTestable(), findsNothing);
          expect(find.text('bottom text'), findsOneWidget);
          expect(find.text('bottom text').hitTestable(), findsNothing);
        },
      );

      patrolWidgetTest('scrolls to the first existing but not visible widget', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            home: LayoutBuilder(
              builder: (_, constraints) {
                return ListView(
                  children: [
                    const Text('top text'),
                    SizedBox(height: constraints.maxHeight),
                    const Text('bottom text'),
                    SizedBox(height: constraints.maxHeight),
                    const Text('bottom text'),
                  ],
                );
              },
            ),
          ),
        );

        expect(find.text('top text').hitTestable(), findsOneWidget);
        expect(find.text('bottom text'), findsNothing);

        await tester.scrollUntilExists(finder: find.text('bottom text'));

        expect(find.text('top text').hitTestable(), findsNothing);
        expect(find.text('bottom text'), findsOneWidget);
      });

      patrolWidgetTest('scrolls to non-existent and not visible widget', (
        $,
      ) async {
        await $.pumpWidget(
          MaterialApp(
            home: LayoutBuilder(
              builder: (_, constraints) {
                return ListView(
                  children: [
                    const Text('top text'),
                    SizedBox(height: constraints.maxHeight),
                    const Text('bottom text'), // not built
                  ],
                );
              },
            ),
          ),
        );

        expect($('top text').visible, true);
        expect($('bottom text').visible, false);

        await $('bottom text').scrollTo();

        expect($('top text').visible, false);
        expect($('bottom text').visible, true);
      });
    });

    group('waitUntil()', () {
      patrolWidgetTest('waits until the condition is true', ($) async {
        await $.pumpWidget(const MaterialApp());
        var calls = 0;

        await $.waitUntil(() => ++calls == 3);

        expect(calls, 3);
      });

      patrolWidgetTest('awaits an async condition', ($) async {
        await $.pumpWidget(const MaterialApp());
        var ready = false;
        unawaited(
          Future<void>.delayed(const Duration(seconds: 2), () => ready = true),
        );

        await $.waitUntil(() => Future.value(ready));

        expect(ready, true);
      });

      patrolWidgetTest(
        'throws TimeoutException when the condition stays false',
        ($) async {
          await $.pumpWidget(const MaterialApp());

          await expectLater(
            () => $.waitUntil(() => false, timeout: const Duration(seconds: 1)),
            throwsA(isA<TimeoutException>()),
          );
        },
      );

      patrolWidgetTest(
        'names the condition in the error when given a description',
        ($) async {
          await $.pumpWidget(const MaterialApp());

          await expectLater(
            () => $.waitUntil(
              () => false,
              timeout: const Duration(seconds: 1),
              description: 'upload finished',
            ),
            throwsA(
              isA<PatrolStepException>()
                  .having(
                    (e) => e.description,
                    'description',
                    'upload finished',
                  )
                  .having((e) => e.cause, 'cause', isA<TimeoutException>()),
            ),
          );
        },
      );
    });

    group('pumpWidget()', () {
      patrolWidgetTest('advances the clock by the named duration', ($) async {
        final start = $.tester.binding.clock.now();

        await $.pumpWidget(
          const MaterialApp(home: Text('idle')),
          duration: const Duration(seconds: 1),
        );

        final elapsed = $.tester.binding.clock.now().difference(start);
        expect(elapsed, const Duration(seconds: 1));
        expect($('idle'), findsOneWidget);
      });

      patrolWidgetTest('pumps a widget that has its own View', ($) async {
        await $.pumpWidget(
          View(
            view: $.tester.view,
            child: const MaterialApp(home: Text('own view')),
          ),
          wrapWithView: false,
        );

        expect($('own view'), findsOneWidget);
      });
    });

    group('pumpWidgetAndSettle()', () {
      Widget fadingInApp({Key? key}) {
        return MaterialApp(
          key: key,
          home: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(seconds: 1),
            builder: (context, value, child) =>
                Opacity(opacity: value, child: const Text('fading in')),
          ),
        );
      }

      patrolWidgetTest('returns 1 when nothing is scheduled', ($) async {
        final frames = await $.pumpWidgetAndSettle(
          const MaterialApp(home: Text('idle')),
        );

        expect(frames, 1);
      });

      patrolWidgetTest(
        'returns the frame count of WidgetTester.pumpAndSettle after pumpWidget',
        ($) async {
          final patrolCount = await $.pumpWidgetAndSettle(
            fadingInApp(key: UniqueKey()),
          );

          await $.tester.pumpWidget(fadingInApp(key: UniqueKey()));
          final flutterCount = await $.tester.pumpAndSettle();

          expect(patrolCount, greaterThan(1));
          expect(patrolCount, flutterCount);
        },
      );

      patrolWidgetTest('throws after timeout when it never settles', ($) async {
        final start = $.tester.binding.clock.now();

        await expectLater(
          () => $.pumpWidgetAndSettle(
            const MaterialApp(home: CircularProgressIndicator()),
            timeout: const Duration(seconds: 2),
          ),
          throwsA(
            isA<FlutterError>().having(
              (err) => err.message,
              'message',
              'pumpAndSettle timed out',
            ),
          ),
        );

        final elapsed = $.tester.binding.clock.now().difference(start);
        expect(elapsed, greaterThanOrEqualTo(const Duration(seconds: 2)));
        expect(elapsed, lessThan(const Duration(seconds: 10)));
      });
    });

    group('pumpAndSettle()', () {
      Widget fadingApp() {
        var visible = true;
        return MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  AnimatedOpacity(
                    opacity: visible ? 1 : 0,
                    duration: const Duration(seconds: 1),
                    child: const Text('fading'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => visible = !visible),
                    child: const Text('toggle'),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      patrolWidgetTest('returns 1 when nothing is scheduled', ($) async {
        await $.pumpWidget(const MaterialApp(home: Text('idle')));

        expect(await $.pumpAndSettle(), 1);
      });

      patrolWidgetTest(
        'returns the same frame count as WidgetTester.pumpAndSettle',
        ($) async {
          await $.pumpWidget(fadingApp());

          await $('toggle').tap(settlePolicy: SettlePolicy.noSettle);
          final patrolCount = await $.pumpAndSettle();

          await $('toggle').tap(settlePolicy: SettlePolicy.noSettle);
          final flutterCount = await $.tester.pumpAndSettle();

          expect(patrolCount, greaterThan(1));
          expect(patrolCount, flutterCount);
        },
      );

      patrolWidgetTest('pumps fewer frames with a longer duration', ($) async {
        await $.pumpWidget(fadingApp());

        await $('toggle').tap(settlePolicy: SettlePolicy.noSettle);
        final shortCount = await $.pumpAndSettle();

        await $('toggle').tap(settlePolicy: SettlePolicy.noSettle);
        final longCount = await $.pumpAndSettle(
          duration: const Duration(milliseconds: 500),
        );

        expect(longCount, lessThan(shortCount));
      });

      patrolWidgetTest('reports invalid arguments through the future', (
        $,
      ) async {
        await $.pumpWidget(const MaterialApp(home: Text('idle')));

        final result = $.pumpAndSettle(duration: Duration.zero);

        await expectLater(result, throwsA(isA<AssertionError>()));
      });

      patrolWidgetTest(
        'throws after config.settleTimeout when it never settles',
        config: const PatrolTesterConfig(settleTimeout: Duration(seconds: 2)),
        ($) async {
          await $.pumpWidget(
            const MaterialApp(home: CircularProgressIndicator()),
          );
          final start = $.tester.binding.clock.now();

          await expectLater(
            $.pumpAndSettle,
            throwsA(
              isA<FlutterError>().having(
                (err) => err.message,
                'message',
                'pumpAndSettle timed out',
              ),
            ),
          );

          final elapsed = $.tester.binding.clock.now().difference(start);
          expect(elapsed, greaterThanOrEqualTo(const Duration(seconds: 2)));
          expect(elapsed, lessThan(const Duration(seconds: 10)));
        },
      );
    });

    group('pumpAndTrySettle()', () {
      late int count;
      late int state;

      setUp(() {
        count = 0;
        state = 0;
      });

      final appWithInfiniteAnimation = MaterialApp(
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) {
                return Column(
                  children: [
                    const CircularProgressIndicator(),
                    Text('count: $count'),
                    ElevatedButton(
                      onPressed: () => setState(() => count++),
                      style: ElevatedButton.styleFrom(
                        textStyle: const TextStyle(fontSize: 20),
                      ),
                      child: const Text('Enabled button'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      final appWithAnimationOnTap = MaterialApp(
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) {
                return Column(
                  children: [
                    Text('count: $count'),
                    ElevatedButton(
                      onPressed: () => setState(() {
                        state = 1;
                        Timer(const Duration(seconds: 5), () {
                          setState(() {
                            state = 0;
                            count++;
                          });
                        });
                      }),
                      style: ElevatedButton.styleFrom(
                        textStyle: const TextStyle(fontSize: 20),
                      ),
                      child: state != 0
                          ? const CircularProgressIndicator()
                          : const Text('Enabled button'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      patrolWidgetTest(
        "doesn't throw an exception when trying to settle an infinite animation",
        ($) async {
          await $.pumpWidget(appWithInfiniteAnimation);

          // 10 seconds is verbatim here to guard against changing the default
          final end = $.tester.binding.clock.now().add(
            const Duration(seconds: 10),
          );

          await $(ElevatedButton).tap(settlePolicy: SettlePolicy.trySettle);

          // Verify that the default timeout has passed
          final now = $.tester.binding.clock.now();
          expect(now.isAfter(end), true);

          expect($('count: 1'), findsOneWidget);
        },
      );

      patrolWidgetTest('settles when there is short animation', ($) async {
        await $.pumpWidgetAndSettle(appWithAnimationOnTap);

        await $(ElevatedButton).tap(
          settlePolicy: SettlePolicy.trySettle,
          settleTimeout: const Duration(seconds: 10),
        );

        expect($('count: 1'), findsOneWidget);
      });

      patrolWidgetTest('is used by default', ($) async {
        await $.pumpWidget(appWithInfiniteAnimation);

        await $('count: 0').waitUntilVisible();
        await $(ElevatedButton).tap();
        await $('count: 1').waitUntilVisible();
      });
    });
  });
}

class _ListOf40Items extends StatelessWidget {
  const _ListOf40Items({required this.controller});

  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: ListView(
        controller: controller,
        children: [
          for (var i = 0; i < 40; i++)
            SizedBox(height: 50, child: Text('item $i')),
        ],
      ),
    );
  }
}
