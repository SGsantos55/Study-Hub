import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_todo/features/todos/completion_popup.dart';

void main() {
  Future<void> open(WidgetTester tester, void Function(bool) onResult) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                onResult(await showCompletionPopup(context, 'Finish lab')),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('shows the task and returns true on Undo', (tester) async {
    bool? result;
    await open(tester, (v) => result = v);
    expect(find.text('Task completed'), findsOneWidget);
    expect(find.text('Finish lab'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('closes itself and returns false', (tester) async {
    bool? result;
    await open(tester, (v) => result = v);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Task completed'), findsNothing);
    expect(result, isFalse);
  });
}
