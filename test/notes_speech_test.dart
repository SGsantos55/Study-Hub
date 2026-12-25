import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_todo/data/database.dart';
import 'package:mobile_todo/features/study_hub/subject_detail_screen.dart';
import 'package:mobile_todo/features/study_hub/study_hub_repository.dart';
import 'package:mobile_todo/features/study_hub/notes_speech.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('inserts dictated words at the cursor with natural spacing', () {
    const original = TextEditingValue(
      text: 'Read notes',
      selection: TextSelection.collapsed(offset: 5),
    );

    final result = insertDictatedText(original, '  review the chapter  ');

    expect(result.text, 'Read review the chapter notes');
    expect(result.selection, const TextSelection.collapsed(offset: 24));
  });

  test('replaces selected text and leaves empty recognition unchanged', () {
    const selected = TextEditingValue(
      text: 'Read these notes',
      selection: TextSelection(baseOffset: 5, extentOffset: 10),
    );

    expect(insertDictatedText(selected, 'chapter').text, 'Read chapter notes');
    expect(insertDictatedText(selected, '  '), selected);
  });

  testWidgets('dictation inserts recognized text and autosaves the note', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final subjectId = await StudyHubRepository(database).createSubject('Math');
    final speech = _FakeNotesSpeechService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          notesSpeechServiceProvider.overrideWithValue(speech),
        ],
        child: MaterialApp(home: SubjectDetailScreen(subjectId: subjectId)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();

    final notesField = find.byType(TextField).last;
    await tester.enterText(notesField, 'Read notes');
    await tester.tap(find.byTooltip('Dictate note'));
    await tester.pumpAndSettle();

    expect(speech.listening, isTrue);
    expect(find.text('Listening'), findsOneWidget);
    expect(find.byTooltip('Stop dictation'), findsOneWidget);
    speech.onResult?.call('review chapter', false);
    await tester.pump();
    expect(
      tester.widget<TextField>(notesField).controller!.text,
      'Read notes review chapter ',
    );

    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(
      (await StudyHubRepository(database).subject(subjectId))!.notes,
      'Read notes review chapter ',
    );

    await tester.tap(find.byTooltip('Stop dictation'));
    await tester.pump();
    expect(find.byTooltip('Finishing dictation'), findsOneWidget);
    speech.onResult?.call('review chapter', true);
    await tester.pump();
    expect(find.byTooltip('Finishing dictation'), findsNothing);

    speech.available = false;
    await tester.tap(find.byTooltip('Dictate note'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Offline dictation is unavailable'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Dismiss message'));
    await tester.pump();
    expect(
      find.textContaining('Offline dictation is unavailable'),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await database.close();
  });
}

class _FakeNotesSpeechService implements NotesSpeechService {
  NotesSpeechResult? onResult;
  bool listening = false;
  bool available = true;

  @override
  Future<bool> initialize({
    required ValueChanged<String> onStatus,
    required ValueChanged<String> onError,
  }) async => available;

  @override
  Future<void> listen({required NotesSpeechResult onResult}) async {
    this.onResult = onResult;
    listening = true;
  }

  @override
  Future<void> stop() async {
    listening = false;
  }

  @override
  Future<void> cancel() async {
    listening = false;
  }

  @override
  void dispose() {}
}
