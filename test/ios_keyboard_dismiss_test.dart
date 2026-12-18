import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/widgets/ios_keyboard_dismiss.dart';

void main() {
  const ios = TargetPlatformVariant({TargetPlatform.iOS});

  Future<void> openForm(WidgetTester tester, Widget body) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => IosKeyboardDismiss(child: child!),
        home: Scaffold(body: body),
      ),
    );
  }

  Future<void> showKeyboard(WidgetTester tester) async {
    await tester.showKeyboard(find.byType(TextField).first);
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
  }

  testWidgets('Done hides the number pad without submitting or clearing text', (
    tester,
  ) async {
    var submitted = false;
    await openForm(
      tester,
      TextField(
        keyboardType: TextInputType.number,
        onSubmitted: (_) => submitted = true,
      ),
    );
    expect(find.text('Done'), findsNothing);
    await showKeyboard(tester);
    await tester.enterText(find.byType(TextField), '42');
    expect(tester.testTextInput.isVisible, isTrue);
    expect(find.text('Done'), findsOneWidget);
    expect(tester.getBottomLeft(find.text('Done')).dy, lessThan(380));
    await tester.tap(find.text('Done'));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsNothing);
    expect(find.text('42'), findsOneWidget);
    expect(submitted, isFalse);
  }, variant: ios);

  testWidgets(
    'Switching fields keeps input open and tapping empty space hides it',
    (tester) async {
      await openForm(
        tester,
        const Column(children: [TextField(), TextField(maxLines: 3)]),
      );
      await showKeyboard(tester);
      await tester.tap(find.byType(TextField).last);
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('Line 1\nLine 2');
      await tester.pump();
      await tester.tapAt(const Offset(120, 300));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('Line 1\nLine 2'), findsOneWidget);
    },
    variant: ios,
  );

  testWidgets(
    'The bar leaves room for a bottom composer and Send still works',
    (tester) async {
      var sends = 0;
      await openForm(
        tester,
        Align(
          alignment: Alignment.bottomCenter,
          child: Row(
            children: [
              const Expanded(child: TextField()),
              TextButton(onPressed: () => sends++, child: const Text('Send')),
            ],
          ),
        ),
      );
      await showKeyboard(tester);
      expect(
        tester.getBottomLeft(find.byType(TextField)).dy,
        lessThanOrEqualTo(332),
      );
      await tester.tap(find.text('Send'));
      await tester.pump();
      expect(sends, 1);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text('Done'));
      await tester.pump();
      expect(sends, 1);
    },
    variant: ios,
  );

  testWidgets('Done dismisses a dialog keyboard without closing the dialog', (
    tester,
  ) async {
    await openForm(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => const AlertDialog(content: TextField()),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await showKeyboard(tester);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.byType(AlertDialog), findsOneWidget);
  }, variant: ios);

  testWidgets(
    'Android receives no extra bar or bottom inset',
    (tester) async {
      await openForm(
        tester,
        const Align(alignment: Alignment.bottomCenter, child: TextField()),
      );
      await showKeyboard(tester);
      expect(find.text('Done'), findsNothing);
      expect(tester.getBottomLeft(find.byType(TextField)).dy, 380);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}
