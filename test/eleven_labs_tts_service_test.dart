import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:langbat/features/photo_flashcards/data/eleven_labs_tts_service.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_reading.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_study_screen.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_step_editor.dart';
import 'package:langbat/services/audio_handler.dart';
import 'package:langbat/src/repos/local_models.dart';
import 'package:langbat/src/services/app_path_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestPathService extends AppPathService {
  const _TestPathService(this.root);

  final Directory root;

  @override
  Future<Directory> generatedAudioRoot() async {
    await root.create(recursive: true);
    return root;
  }

  @override
  Future<String> normalizeToRelativePath(String absoluteOrRelativePath) async {
    return absoluteOrRelativePath;
  }
}

class _RecordingAudioHandler extends Fake implements TTSBackgroundHandler {
  final clips = <({
    String path,
    String text,
    ({Duration start, Duration end})? range,
    double speed,
  })>[];
  final intervals = <Duration>[];
  Duration? stopAt;
  Completer<void>? reachedCardGap;
  Completer<bool>? finishCardGap;

  @override
  Future<void> beginContinuousSession() async {}

  @override
  Future<void> configureSpeechSession() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> stopPlayback() async {}

  @override
  Future<void> interrupt() async {}

  @override
  Future<bool> playLocalFile({
    required String path,
    required String title,
    Duration startOffset = Duration.zero,
    ({Duration start, Duration end})? range,
    double speed = 1,
  }) async {
    clips.add((path: path, text: title, range: range, speed: speed));
    return true;
  }

  @override
  Future<bool> playSilentInterval(Duration duration) async {
    intervals.add(duration);
    if (duration == stopAt) {
      reachedCardGap!.complete();
      return finishCardGap!.future;
    }
    return true;
  }
}

http.Response _timestampedAudio(String text) {
  final characters = text.split('');
  return http.Response(
    jsonEncode({
      'audio_base64': base64Encode([1, 2, 3, 4]),
      'alignment': {
        'characters': characters,
        'character_start_times_seconds': [
          for (var i = 0; i < characters.length; i++) i / 10,
        ],
        'character_end_times_seconds': [
          for (var i = 1; i <= characters.length; i++) i / 10,
        ],
      },
    }),
    200,
  );
}

void main() {
  testWidgets('resume keeps the card, stage, repeat and piece through previews',
      (tester) async {
    const sentence = 'El edificio es antiguo.';
    const nextCard = 'Hay otro edificio.';
    const meaning = '오래된 건물이에요.';
    const settings = FlashcardReadingSettings(
      enabled: true,
      steps: [
        FlashcardReadingStep(afterGap: 0),
        FlashcardReadingStep(
          kind: FlashcardReadingKind.chunks,
          repeat: 2,
          pieceGap: 2,
          repeatGap: 0,
          afterGap: 0,
        ),
        FlashcardReadingStep(kind: FlashcardReadingKind.meaning),
      ],
      splits: {sentence: 'El edificio / es antiguo.'},
    );
    SharedPreferences.setMockInitialValues({
      'flashcardAdvancedReading': jsonEncode(settings.toJson()),
    });
    final handler = _RecordingAudioHandler()
      ..stopAt = const Duration(seconds: 2)
      ..reachedCardGap = Completer<void>()
      ..finishCardGap = Completer<bool>();
    ttsBackgroundHandler = handler;
    final speech = <({String text, Completer<int> finish})>[];
    const channel = MethodChannel('flutter_tts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getVoices') return <Object>[];
      if (call.method != 'speak') return 1;
      final finish = Completer<int>();
      speech.add((text: call.arguments as String, finish: finish));
      return finish.future;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      ttsBackgroundHandler = null;
    });

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> finish(String text) async {
      expect(speech.last.text, text);
      speech.last.finish.complete(1);
      await tester.pumpAndSettle();
    }

    final play = find.byTooltip('재생');
    final pause = find.byTooltip('일시정지');
    await tester.pumpWidget(const MaterialApp(
      home: FlashcardStudyScreen(
        flashcards: [
          {'text': sentence, 'meaning': meaning},
          {'text': nextCard, 'meaning': '다른 건물이 있어요.'},
        ],
      ),
    ));
    await tester.pumpAndSettle();
    await tap(play);
    await finish(sentence);
    await finish('El edificio');
    expect(handler.reachedCardGap!.isCompleted, isTrue);
    await tap(pause);
    handler.finishCardGap!.complete(false);
    handler.stopAt = null;

    await tap(play);
    await finish('es antiguo.');
    await finish('El edificio');
    expect(speech.last.text, 'es antiguo.');
    await tap(pause);
    await finish('es antiguo.');

    await tap(find.byTooltip('1단계 · 전체 문장 1회 재생'));
    await finish(sentence);
    await tap(play);
    await finish('es antiguo.');
    expect(speech.last.text, meaning);
    await tap(pause);
    await finish(meaning);

    await tap(find.byTooltip('설정'));
    final restart = find.text('이 카드 처음부터');
    await tester.ensureVisible(restart);
    await tester.pumpAndSettle();
    await tap(restart);
    expect(speech.last.text, sentence);
    await tap(pause);
    await finish(sentence);
    await tap(find.byTooltip('다음 카드'));
    await tap(play);
    expect(speech.last.text, nextCard);
    expect(speech.map((item) => item.text), [
      sentence,
      'El edificio',
      'es antiguo.',
      'El edificio',
      'es antiguo.',
      sentence,
      'es antiguo.',
      meaning,
      sentence,
      nextCard,
    ]);
    await tap(pause);
    await finish(nextCard);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('continuous playback highlights the exact active chip in yellow',
      (tester) async {
    const sentence = 'El edificio es antiguo.';
    const meaning = '오래된 건물이에요.';
    const settings = FlashcardReadingSettings(
      enabled: true,
      cardGap: 0,
      steps: [
        FlashcardReadingStep(afterGap: 0),
        FlashcardReadingStep(kind: FlashcardReadingKind.chunks, afterGap: 0),
        FlashcardReadingStep(kind: FlashcardReadingKind.meaning, afterGap: 0),
        FlashcardReadingStep(afterGap: 0),
      ],
    );
    SharedPreferences.setMockInitialValues({
      'flashcardAdvancedReading': jsonEncode(settings.toJson()),
    });
    ttsBackgroundHandler = _RecordingAudioHandler();
    final pending = <Completer<int>>[];
    final speech = <String>[];
    const channel = MethodChannel('flutter_tts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getVoices') return <Object>[];
      if (call.method != 'speak') return 1;
      speech.add(call.arguments as String);
      final result = Completer<int>();
      pending.add(result);
      return result.future;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      ttsBackgroundHandler = null;
    });
    await tester.pumpWidget(const MaterialApp(
      home: FlashcardStudyScreen(
        flashcards: [
          {'text': sentence, 'meaning': meaning},
          {'text': '다음 카드'},
        ],
      ),
    ));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((widget) =>
          widget is RichText &&
          widget.text.toPlainText(includeSemanticsLabels: false) ==
              'El edificio\u00a0/ es antiguo.'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('재생'));
    await tester.pumpAndSettle();
    List<int> highlighted() => [
          for (final (index, chip)
              in tester.widgetList<ActionChip>(find.byType(ActionChip)).indexed)
            if (chip.backgroundColor == Colors.amber.shade300) index,
        ];
    final expected = [
      sentence,
      'El edificio',
      'es antiguo.',
      meaning,
      sentence
    ];
    final active = [0, 1, 1, 2, 3];
    for (var i = 0; i < expected.length; i++) {
      expect(speech.last, expected[i]);
      expect(highlighted(), [active[i]]);
      if (i + 1 < expected.length) {
        pending.last.complete(1);
        await tester.pumpAndSettle();
      }
    }
    await tester.tap(find.byTooltip('일시정지'));
    pending.last.complete(1);
    await tester.pumpAndSettle();
    expect(highlighted(), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('card boundary taps persist and step chips play once',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const text = 'Compramos pan y queso.';
    const settings = FlashcardReadingSettings(
      enabled: true,
      steps: [
        FlashcardReadingStep(repeat: 3),
        FlashcardReadingStep(kind: FlashcardReadingKind.chunks, repeat: 3),
        FlashcardReadingStep(repeat: 2),
        FlashcardReadingStep(kind: FlashcardReadingKind.meaning, repeat: 2),
      ],
    );
    SharedPreferences.setMockInitialValues({
      'flashcardAdvancedReading': jsonEncode(settings.toJson()),
    });
    final handler = _RecordingAudioHandler();
    ttsBackgroundHandler = handler;
    final speech = <String>[];
    const channel = MethodChannel('flutter_tts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getVoices') return <Object>[];
      if (call.method == 'speak') speech.add(call.arguments as String);
      return 1;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      ttsBackgroundHandler = null;
    });

    Future<void> openStudy() async {
      await tester.pumpWidget(MaterialApp(
        home: FlashcardStudyScreen(
          key: UniqueKey(),
          flashcards: const [
            {'id': 'one', 'text': text, 'meaning': '오래된 건물입니다.'},
            {'id': 'two', 'text': text, 'meaning': '다른 카드'},
          ],
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    final edit = find.byTooltip('구간 편집');
    final save = find.text('완료');
    final sentence = find.byWidgetPredicate((widget) =>
        widget is RichText &&
        widget.text
            .toPlainText(includeSemanticsLabels: false)
            .startsWith('Compramos pan'));
    String paragraphText() => tester
        .renderObject<RenderParagraph>(sentence)
        .text
        .toPlainText(includeSemanticsLabels: false);
    Offset pointOn(String token) {
      final paragraph = tester.renderObject<RenderParagraph>(sentence);
      final offset = paragraphText().indexOf(token);
      final box = paragraph
          .getBoxesForSelection(
            TextSelection(
                baseOffset: offset, extentOffset: offset + token.length),
          )
          .first;
      return paragraph.localToGlobal(box.toRect().center);
    }

    final chunkChip = find.byTooltip('2단계 · 구간 읽기 1회 재생');
    await openStudy();
    final numberButton = find.widgetWithText(TextButton, '1 / 2');
    final numberRect = tester.getRect(numberButton);
    final editRect = tester.getRect(edit.hitTestable());
    expect(editRect.left - numberRect.right, inInclusiveRange(0, 12));
    expect(editRect.center.dy, numberRect.center.dy);
    expect(
      tester.widgetList<ActionChip>(find.byType(ActionChip)).map(
            (chip) => (chip.label as Text).data,
          ),
      ['전체', '구간', '전체', '뜻'],
    );
    expect(find.byTooltip('첫 카드'), findsNothing);
    expect(find.byTooltip('마지막 카드'), findsNothing);
    expect(
        tester
            .widget<Text>(find.descendant(
                of: find.byType(FlashcardStudyScreen),
                matching: find.text(text)))
            .style
            ?.fontSize,
        greaterThan(36));
    await tester.longPressAt(pointOn('pan'));
    await tester.pumpAndSettle();
    expect(paragraphText(), contains('pan\u00a0/ y'));
    await tap(save);
    expect(speech, isEmpty);
    expect(paragraphText(), contains('pan\u00a0/ y'));
    TextSpan? visibleBoundary;
    tester.renderObject<RenderParagraph>(sentence).text.visitChildren((span) {
      if (span is TextSpan && span.text == '\u00a0/') visibleBoundary = span;
      return true;
    });
    expect(visibleBoundary, isNotNull);
    expect(
      visibleBoundary?.style?.color,
      Theme.of(tester.element(sentence)).colorScheme.primary,
    );
    expect(visibleBoundary?.recognizer, isNull);

    await tap(find.byTooltip('1단계 · 전체 문장 1회 재생'));
    await tap(chunkChip);
    await tap(find.byTooltip('3단계 · 전체 문장 1회 재생'));
    await tap(find.byTooltip('4단계 · 뒷면 뜻 1회 재생'));
    expect(edit.hitTestable(), findsNothing);
    expect(speech, [text, 'Compramos pan', 'y queso.', text, '오래된 건물입니다.']);
    expect(handler.intervals, [const Duration(milliseconds: 500)]);

    await openStudy();
    await tap(edit);
    expect(paragraphText(), contains('/'));
    await tap(save);
    await tap(find.byTooltip('다음 카드'));
    await tap(edit);
    expect(paragraphText(), isNot(contains('/')));
    await tap(save);
    await tap(find.byTooltip('이전 카드'));
    await tap(edit);
    await tester.tapAt(pointOn('/'));
    await tester.pumpAndSettle();
    expect(paragraphText(), isNot(contains('/')));
    await tap(find.text('자동 분할로 되돌리기'));
    await tap(save);
    speech.clear();
    await tap(chunkChip);
    expect(speech, [text]);
  });

  testWidgets('sets keep separate routines and can reuse a saved template',
      (tester) async {
    final legacy = jsonEncode(const FlashcardReadingSettings(
      enabled: true,
      steps: [FlashcardReadingStep(kind: FlashcardReadingKind.meaning)],
      cardGap: 2,
    ).toJson());
    SharedPreferences.setMockInitialValues(
        {'flashcardAdvancedReading': legacy});
    const ttsChannel = MethodChannel('flutter_tts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      ttsChannel,
      (call) async => call.method == 'getVoices' ? <Object>[] : 1,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(ttsChannel, null));

    Future<void> openSet(String id) async {
      final date = DateTime(2026);
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: FlashcardStudyScreen(
          set: LocalFlashcardSet(
            id: id,
            title: '스페인어',
            description: '',
            createdAt: date,
            updatedAt: date,
            itemCount: 1,
          ),
          flashcards: const [
            {'text': 'Buenos días', 'meaning': '좋은 아침'},
          ],
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('설정'));
      await tester.pumpAndSettle();
    }

    Future<void> selectPreset(String label) async {
      await tester.tap(find.byTooltip('템플릿 선택'));
      await tester.pumpAndSettle();
      final preset = find.text(label);
      await tester.ensureVisible(preset);
      await tester.tap(preset);
      await tester.pumpAndSettle();
    }

    await openSet('travel');
    expect(find.text('1. 뒷면 뜻'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 2);
    await selectPreset('기본');
    expect(find.text('1. 전체 문장'), findsOneWidget);
    expect(find.text('2. 뒷면 뜻'), findsOneWidget);
    expect(find.text('3. 구간 읽기'), findsOneWidget);
    expect(find.text('4. 전체 문장'), findsOneWidget);
    expect(find.text('5회 · 0.8배'), findsOneWidget);
    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(6);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('현재 순서를 템플릿으로 저장'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '여행 복습');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    await openSet('daily');
    expect(find.text('1. 뒷면 뜻'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 2);
    await selectPreset('전체 → 뜻');
    expect(find.text('1. 전체 문장'), findsOneWidget);
    expect(find.text('2. 뒷면 뜻'), findsOneWidget);
    expect(find.text('3. 구간 읽기'), findsNothing);

    await openSet('travel');
    expect(find.text('1. 전체 문장'), findsOneWidget);
    expect(find.text('2. 뒷면 뜻'), findsOneWidget);
    expect(find.text('5회 · 0.8배'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 6);

    await openSet('daily');
    expect(find.text('1. 전체 문장'), findsOneWidget);
    expect(find.text('2. 뒷면 뜻'), findsOneWidget);
    expect(find.text('3. 구간 읽기'), findsNothing);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 2);
    await selectPreset('여행 복습');
    expect(find.text('5회 · 0.8배'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 6);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('flashcardAdvancedReading'), legacy);
  });

  testWidgets('unified settings and held chips edit the same stored routine',
      (tester) async {
    SharedPreferences.setMockInitialValues({'readingMode': '뒤앞'});
    const ttsChannel = MethodChannel('flutter_tts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      ttsChannel,
      (call) async => call.method == 'getVoices' ? <Object>[] : 1,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(ttsChannel, null));

    Future<void> openStudy() async {
      await tester.pumpWidget(MaterialApp(
        home: FlashcardStudyScreen(
          key: UniqueKey(),
          flashcards: const [
            {'text': 'Buenos días', 'meaning': '좋은 아침'},
          ],
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> openSettings() async {
      await tester.tap(find.byTooltip('설정'));
      await tester.pumpAndSettle();
    }

    await openStudy();
    expect(find.byTooltip('1단계 · 뒷면 뜻 1회 재생'), findsOneWidget);
    await openSettings();
    expect(find.text('플래시카드 설정'), findsOneWidget);
    expect(find.text('고급 읽기 사용'), findsNothing);
    expect(find.text('음성'), findsOneWidget);
    expect(find.text('학습 및 화면'), findsOneWidget);
    await tester.tap(find.byTooltip('템플릿 선택'));
    await tester.pumpAndSettle();
    final focusPreset = find.text('원문 10회 · 뜻 1회');
    await tester.ensureVisible(focusPreset);
    await tester.tap(focusPreset);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.longPress(find.byTooltip('1단계 · 전체 문장 1회 재생'));
    await tester.pumpAndSettle();
    expect(find.text('1단계 · 전체 문장'), findsOneWidget);
    expect(find.text('반복 횟수 · 10회'), findsOneWidget);
    final editor = find.byType(FlashcardStepEditor);
    final sliders = find.descendant(of: editor, matching: find.byType(Slider));
    tester.widget<Slider>(sliders.at(0)).onChanged!(4);
    tester.widget<Slider>(sliders.at(1)).onChanged!(0.8);
    await tester.pumpAndSettle();
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    await openStudy();
    await openSettings();
    expect(find.text('4회 · 0.8배'), findsOneWidget);
    await tester.tap(find.text('1. 전체 문장'));
    await tester.pumpAndSettle();
    expect(find.text('반복 횟수 · 4회'), findsOneWidget);
    final scrollable = find.descendant(
      of: editor,
      matching: find.byType(Scrollable),
    );
    final insert = find.text('이 단계 뒤에 추가');
    await tester.drag(scrollable, const Offset(0, -550));
    await tester.pumpAndSettle();
    await tester.tap(insert.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('읽기 단계 추가'), findsAtLeastNWidgets(1));
    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();
    expect(find.text('2. 전체 문장'), findsOneWidget);
    expect(find.text('3. 뒷면 뜻'), findsOneWidget);

    await tester.tap(find.text('2. 전체 문장'));
    await tester.pumpAndSettle();
    final remove = find.text('단계 삭제');
    await tester.drag(scrollable, const Offset(0, -550));
    await tester.pumpAndSettle();
    await tester.tap(remove.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('2. 뒷면 뜻'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    final addStepButton = find.byTooltip('읽기 단계 추가');
    final reorderButton = find.byTooltip('재생 순서 변경');
    final addRect = tester.getRect(addStepButton);
    final reorderRect = tester.getRect(reorderButton);
    expect(reorderRect.left - addRect.right, inInclusiveRange(0, 12));
    expect(reorderRect.center.dy, addRect.center.dy);
    await tester.tap(reorderButton);
    await tester.pumpAndSettle();
    final handles = find.byType(ReorderableDelayedDragStartListener);
    final from = tester.getCenter(handles.first);
    final target =
        tester.getRect(handles.last).centerRight + const Offset(60, 0);
    final drag = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 550));
    await drag.moveBy(const Offset(24, 0));
    await tester.pump();
    await drag.moveTo(target);
    await tester.pump(const Duration(milliseconds: 250));
    await drag.up();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('재생 순서 저장'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('1단계 · 뒷면 뜻 1회 재생'), findsOneWidget);

    await openStudy();
    expect(find.byTooltip('1단계 · 뒷면 뜻 1회 재생'), findsOneWidget);
    await openSettings();
    expect(find.text('2. 전체 문장'), findsOneWidget);
    expect(find.text('4회 · 0.8배'), findsOneWidget);
  });

  testWidgets(
    'flashcard routine reuses one Spanish synthesis after changing playback settings',
    (tester) async {
      const sentence = 'el edificio es antiguo';
      const meaning = '건물은 오래되었습니다';
      const secondCard = {'text': '', 'meaning': ''};
      var synthesisCount = 0;
      final handler = _RecordingAudioHandler();
      final nativeSpeech = <String>[];
      ttsBackgroundHandler = handler;
      const nativeChannel = MethodChannel('flutter_tts');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'getVoices') return <Object>[];
        if (call.method == 'speak') nativeSpeech.add(call.arguments as String);
        return 1;
      });
      addTearDown(() {
        ttsBackgroundHandler = null;
        messenger.setMockMethodCallHandler(nativeChannel, null);
      });
      final temp = Directory.systemTemp.createTempSync('langbat_routine_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final service = ElevenLabsTtsService(
        paths: _TestPathService(temp),
        client: MockClient((request) async {
          if (request.url.path == '/v1/user/subscription') {
            return http.Response('{"character_limit":10000}', 200);
          }
          if (request.url.path == '/v1/text-to-speech/legacy-voice') {
            return http.Response.bytes([1, 2, 3, 4], 200);
          }
          synthesisCount++;
          if (request.url.path ==
              '/v1/text-to-speech/legacy-voice/with-timestamps') {
            expect(handler.clips.single.text, sentence);
          } else {
            expect(request.url.path,
                '/v1/text-to-speech/es-voice/with-timestamps');
          }
          final body = jsonDecode(request.body) as Map;
          expect(body['text'], sentence);
          expect(body['voice_settings']['speed'], 1);
          return _timestampedAudio(sentence);
        }),
      );

      Future<void> run(
        FlashcardReadingSettings settings, {
        String voiceId = 'es-voice',
      }) async {
        SharedPreferences.setMockInitialValues({
          'flashcardAdvancedReading': jsonEncode(settings.toJson()),
          'photoTtsUseElevenLabs': true,
          'photoTtsElevenLabsApiKey': 'test-key',
          'photoTtsElevenLabsFrontVoiceId': voiceId,
          'photoTtsElevenLabsBackVoiceId': 'ko-voice',
        });
        await tester.pumpWidget(MaterialApp(
          home: FlashcardStudyScreen(
            key: UniqueKey(),
            flashcards: [
              {'text': sentence, 'meaning': meaning},
              Map.of(secondCard),
            ],
            elevenLabs: service,
          ),
        ));
        await tester.pumpAndSettle();
        final play = tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.play_circle),
            )
            .onPressed!;
        handler.stopAt =
            Duration(milliseconds: (settings.cardGap * 1000).round());
        await tester.runAsync(() async {
          handler.reachedCardGap = Completer<void>();
          handler.finishCardGap = Completer<bool>();
          play();
          try {
            // Stop before advancing to the next card or awarding study points.
            await handler.reachedCardGap!.future.timeout(
              const Duration(seconds: 3),
            );
          } finally {
            play();
            handler.finishCardGap!.complete(false);
          }
        });
        await tester.pumpWidget(const SizedBox());
      }

      final steps = [...FlashcardReadingSettings.analysisPreset];
      steps[1] = steps[1].copyWith(pieceGap: 0, deviceVoice: false);
      await run(FlashcardReadingSettings(
        enabled: true,
        cardGap: 20,
        steps: steps,
        splits: const {sentence: 'el edificio / es antiguo'},
      ));
      expect(synthesisCount, 1);
      expect(handler.clips.map((clip) => clip.text), [
        sentence,
        for (var i = 0; i < 3; i++) ...['el', 'edificio', 'es', 'antiguo'],
        for (var i = 0; i < 2; i++) ...['el edificio', 'es antiguo'],
      ]);
      expect(handler.clips.first.range, isNull);
      expect(handler.clips[1].range, (
        start: Duration.zero,
        end: const Duration(milliseconds: 250),
      ));
      expect(
        handler.clips[2].range?.start,
        const Duration(milliseconds: 260),
      );
      expect(
        handler.intervals
            .where((gap) => gap == const Duration(milliseconds: 250)),
        hasLength(9),
      );
      expect(handler.clips.map((clip) => clip.path).toSet(), hasLength(1));
      expect(nativeSpeech, [meaning]);
      final path = handler.clips.first.path;
      handler.clips.clear();
      handler.intervals.clear();
      nativeSpeech.clear();

      await run(const FlashcardReadingSettings(
        enabled: true,
        cardGap: 19,
        splits: {sentence: 'el / edificio es antiguo'},
        steps: [
          FlashcardReadingStep(
            kind: FlashcardReadingKind.chunks,
            repeat: 2,
            speed: 1.3,
            pieceGap: 20,
            repeatGap: 11,
          ),
          FlashcardReadingStep(kind: FlashcardReadingKind.meaning),
        ],
      ));
      expect(synthesisCount, 1);
      expect(handler.clips.map((clip) => clip.text), [
        'el',
        'edificio es antiguo',
        'el',
        'edificio es antiguo',
      ]);
      expect(handler.clips.map((clip) => clip.path).toSet(), {path});
      expect(handler.clips.map((clip) => clip.speed), everyElement(1.3));
      expect(handler.intervals, contains(const Duration(seconds: 20)));
      expect(handler.intervals, contains(const Duration(seconds: 11)));
      expect(nativeSpeech, [meaning]);

      final legacy = (await tester.runAsync(() => service.generateAndStore(
            apiKey: 'test-key',
            voiceId: 'legacy-voice',
            modelId: '',
            text: sentence,
            speed: 1,
            languageCode: 'es',
          )))!;
      handler.clips.clear();
      handler.intervals.clear();
      nativeSpeech.clear();
      const auto = FlashcardReadingSettings(
        enabled: true,
        autoPrepareSegments: true,
        cardGap: 20,
        steps: FlashcardReadingSettings.analysisPreset,
        splits: {sentence: 'el edificio / es antiguo'},
      );
      await run(auto, voiceId: 'legacy-voice');
      expect(synthesisCount, 2);
      expect(handler.clips.first.path, legacy.absolutePath);
      final preparedPath = handler.clips[1].path;
      expect(preparedPath, isNot(legacy.absolutePath));
      expect(handler.clips.skip(1).map((clip) => clip.path).toSet(),
          {preparedPath});
      expect(handler.clips.skip(1).map((clip) => clip.text), [
        for (var i = 0; i < 2; i++) ...['el edificio', 'es antiguo'],
      ]);
      expect(nativeSpeech, [
        for (var i = 0; i < 3; i++) ...['el', 'edificio', 'es', 'antiguo'],
        meaning,
      ]);
      handler.clips.clear();
      handler.intervals.clear();

      await run(auto, voiceId: 'legacy-voice');
      expect(synthesisCount, 2);
      expect(handler.clips.map((clip) => clip.path).toSet(), {preparedPath});
    },
  );

  test('legacy audio is upgraded only on request and reused for segments',
      () async {
    const sentence = 'Buenos días';
    final temp = Directory.systemTemp.createTempSync('langbat_legacy_audio_');
    addTearDown(() => temp.deleteSync(recursive: true));
    var requestCount = 0;
    final service = ElevenLabsTtsService(
      paths: _TestPathService(temp),
      client: MockClient((request) async {
        requestCount++;
        if (request.url.path.endsWith('/with-timestamps')) {
          expect((jsonDecode(request.body) as Map)['text'], sentence);
          return _timestampedAudio(sentence);
        }
        return http.Response.bytes([1, 2, 3, 4], 200);
      }),
    );
    Future<GeneratedTtsAudio?> sentenceAudio({
      required bool cacheOnly,
      bool prepareSegments = false,
    }) =>
        service.sentenceAudio(
          apiKey: cacheOnly ? '' : 'test-key',
          voiceId: 'es-voice',
          modelId: '',
          text: sentence,
          languageCode: 'es',
          cacheOnly: cacheOnly,
          legacySpeeds: [0.8],
          prepareSegments: prepareSegments,
        );
    expect(await sentenceAudio(cacheOnly: true), isNull);
    expect(requestCount, 0);
    final oldAudio = await service.generateAndStore(
      apiKey: 'test-key',
      voiceId: 'es-voice',
      modelId: '',
      text: sentence,
      speed: 0.8,
      languageCode: 'es',
    );
    for (final cacheOnly in [true, false]) {
      final cached = (await sentenceAudio(cacheOnly: cacheOnly))!;
      expect(cached.absolutePath, oldAudio.absolutePath);
      expect(cached.alignment, isNull);
      expect(cached.synthesisSpeed, 0.8);
    }
    expect(requestCount, 1);
    final cacheOnly = await sentenceAudio(
      cacheOnly: true,
      prepareSegments: true,
    );
    expect(cacheOnly?.absolutePath, oldAudio.absolutePath);
    expect(requestCount, 1);

    final prepared = await Future.wait([
      sentenceAudio(cacheOnly: false, prepareSegments: true),
      sentenceAudio(cacheOnly: false, prepareSegments: true),
    ]);
    final upgraded = prepared.first!;
    expect(upgraded.absolutePath, isNot(oldAudio.absolutePath));
    expect(prepared.last?.absolutePath, upgraded.absolutePath);
    expect(upgraded.alignment?.range(0, 6), (
      start: Duration.zero,
      end: const Duration(milliseconds: 600),
    ));
    expect(await File(oldAudio.absolutePath).exists(), isTrue);

    for (final cacheOnly in [true, false]) {
      final playback = await sentenceAudio(cacheOnly: cacheOnly);
      expect(playback?.absolutePath, upgraded.absolutePath);
      expect(playback?.alignment, isNotNull);
    }
    expect(requestCount, 2);
  });

  test('identical ElevenLabs requests reuse one local MP3', () async {
    final temp = await Directory.systemTemp.createTemp('langbat_tts_cache_');
    addTearDown(() => temp.delete(recursive: true));

    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount += 1;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return http.Response.bytes([1, 2, 3, 4], 200);
    });
    final service = ElevenLabsTtsService(
      paths: _TestPathService(temp),
      client: client,
    );

    Future<GeneratedTtsAudio> generate() => service.generateAndStore(
          apiKey: 'test-key',
          voiceId: 'voice-id',
          modelId: 'eleven_flash_v2_5',
          text: 'Hola, buenos días.',
          speed: 0.9,
          languageCode: 'es',
        );

    final concurrent = await Future.wait([generate(), generate()]);
    final first = concurrent.first;
    final second = concurrent.last;
    final third = await generate();

    expect(requestCount, 1);
    expect(second.absolutePath, first.absolutePath);
    expect(third.absolutePath, first.absolutePath);
    expect(await File(first.absolutePath).readAsBytes(), [1, 2, 3, 4]);
  });

  test('subscription usage exposes remaining allowance and reset time',
      () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/v1/user/subscription');
      return http.Response(
        jsonEncode({
          'tier': 'free',
          'character_count': 2750,
          'character_limit': 10000,
          'next_character_count_reset_unix': 1893456000,
        }),
        200,
      );
    });
    final service = ElevenLabsTtsService(client: client);

    final usage = await service.fetchSubscriptionUsage('test-key');

    expect(usage.tier, 'free');
    expect(usage.used, 2750);
    expect(usage.limit, 10000);
    expect(usage.remaining, 7250);
    expect(usage.resetsAt, isNotNull);
  });
}
