import 'dart:convert';
import 'package:daymark/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'saves plans, completes them, and displays them in the calendar',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? saved;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(native, (MethodCall call) async {
        if (call.method == 'load') return '{}';
        if (call.method == 'save') saved = call.arguments as String;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(native, null));

      await tester.pumpWidget(const MaterialApp(home: Daymark()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New plan'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Biology class');
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();

      expect(find.text('Biology class'), findsOneWidget);
      expect(find.text('1 plan left'), findsOneWidget);
      final created = (jsonDecode(saved!)['plans'] as List).single;
      expect(created['title'], 'Biology class');
      expect(created['category'], 'Class');

      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect((jsonDecode(saved!)['plans'] as List).single['done'], isTrue);

      await tester.tap(find.text('Planner'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Biology class'), 150);
      expect(find.text('Biology class'), findsOneWidget);
    },
  );
}
