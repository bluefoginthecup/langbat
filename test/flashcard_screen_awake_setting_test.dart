import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_study_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('screen awake preference can be changed and is persisted',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'flashcardKeepScreenAwake': false,
    });
    const ttsChannel = MethodChannel('flutter_tts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ttsChannel, (call) async {
      if (call.method == 'getVoices') return <Object>[];
      return 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(ttsChannel, null));

    await tester.pumpWidget(const MaterialApp(
      home: FlashcardStudyScreen(
        flashcards: [
          {'text': 'Buenos días.', 'meaning': '좋은 아침이에요.'},
        ],
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('설정'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('학습 및 화면'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('학습 및 화면'));
    await tester.pumpAndSettle();
    final switchFinder = find.widgetWithText(
      SwitchListTile,
      '재생 중 화면 켜두기',
    );
    await tester.ensureVisible(switchFinder);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);

    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('flashcardKeepScreenAwake'), isTrue);
  });
}
