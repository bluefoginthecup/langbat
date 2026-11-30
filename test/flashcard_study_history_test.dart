import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_reading.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_study_screen.dart';
import 'package:langbat/screens/main/study/storybook_study_puzzle.dart';
import 'package:langbat/screens/main/study/study_history_screen.dart';
import 'package:langbat/services/audio_handler.dart';
import 'package:langbat/src/db/app_database.dart';
import 'package:langbat/src/repos/local_models.dart';
import 'package:langbat/src/repos/study_repository.dart';
import 'package:langbat/src/services/flashcard_study_tracker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HistoryAudioHandler extends Fake implements TTSBackgroundHandler {
  @override
  Future<void> Function(TtsMediaCommand)? onFlashcardCommand;

  @override
  Future<void> beginContinuousSession() async {}

  @override
  Future<void> configureSpeechSession() async {}

  @override
  Future<void> stopPlayback() async {}

  @override
  Future<void> pausePlayback() async {}
}

void main() {
  test('active time crosses midnight and only ordered passes count', () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = StudyRepository(db: database);
    var now = DateTime(2026, 11, 29, 23, 59, 58);
    var elapsed = Duration.zero;
    void advance(int seconds) {
      final duration = Duration(seconds: seconds);
      now = now.add(duration);
      elapsed += duration;
    }

    final tracker = FlashcardStudyTracker(
      cardCount: 3,
      now: () => now,
      elapsed: () => elapsed,
      persist: (days) => repository.recordFlashcardStudy(
        setId: 'travel',
        setTitle: '여행 스페인어',
        days: days,
      ),
    );
    final first = tracker.beginActivity();
    advance(4);
    tracker.pause();
    advance(60); // Paused, so this minute does not count.
    final resumed = tracker.beginActivity();
    tracker.finishActivity(first); // An interrupted utterance may finish late.
    advance(6);
    tracker.finishActivity(resumed);
    tracker.finishCard(2, listened: true); // Jumping to the end.
    tracker.finishCard(0, listened: true);
    tracker.resetPass(); // A manual navigation breaks the round.
    tracker.finishCard(1, listened: true);
    tracker.finishCard(2, listened: true);
    for (var round = 0; round < 2; round++) {
      for (var index = 0; index < 3; index++) {
        expect(tracker.finishCard(index, listened: true), index == 2);
      }
    }
    tracker.finishCard(0, listened: true);
    tracker.finishCard(1, listened: false);
    expect(tracker.finishCard(2, listened: true), isFalse);
    await tracker.flush();

    final next = tracker.beginActivity();
    advance(1);
    tracker.finishActivity(next);
    await tracker.flush();
    final rows =
        await repository.watchFlashcardStudyMonth(DateTime(2026, 11)).first;
    final byDay = {for (final row in rows) row.day: row};
    expect(byDay['2026-11-29']?.activeMilliseconds, 2000);
    expect(byDay['2026-11-29']?.completedPasses, 0);
    expect(byDay['2026-11-30']?.activeMilliseconds, 9000);
    expect(byDay['2026-11-30']?.completedPasses, 2);
    expect(byDay['2026-11-30']?.setTitle, '여행 스페인어');
  });

  test('the calendar table migrates without changing existing point logs',
      () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory(setup: (db) {
      db.execute('PRAGMA user_version = 1');
      db.execute(
        'CREATE TABLE point_logs (id TEXT PRIMARY KEY, amount INTEGER NOT NULL, '
        'type TEXT NOT NULL, description TEXT NOT NULL, created_at TEXT NOT NULL)',
      );
      db.execute("INSERT INTO point_logs VALUES ('old', 12, '플래시카드 학습', "
          "'예전 기록', '2026-10-01T00:00:00.000Z')");
    }));
    addTearDown(database.close);
    final repository = StudyRepository(db: database);
    expect(await repository.totalPoints(), 12);
    await repository.recordFlashcardStudy(
      setId: 'travel',
      setTitle: '여행 스페인어',
      days: [
        (
          day: '2026-11-28',
          activeTime: const Duration(seconds: 45),
          completedPasses: 0,
        ),
      ],
    );
    final rows =
        await repository.watchFlashcardStudyMonth(DateTime(2026, 11)).first;
    expect(rows.single.activeMilliseconds, 45000);
    expect(await repository.totalPoints(), 12);
  });

  testWidgets('the calendar shows the selected day and keeps a garden entry',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = StudyRepository(db: database);
    final today = DateTime(2026, 10, 12);
    final other = DateTime(today.year, today.month, today.day == 1 ? 2 : 1);
    await tester.runAsync(() async {
      await repository.recordFlashcardStudy(
        setId: 'travel',
        setTitle: '여행 스페인어',
        days: [
          (
            day: studyDayKey(today),
            activeTime: const Duration(minutes: 24),
            completedPasses: 3,
          ),
        ],
      );
      await repository.recordFlashcardStudy(
        setId: 'daily',
        setTitle: '일상 문장',
        days: [
          (
            day: studyDayKey(other),
            activeTime: const Duration(minutes: 7),
            completedPasses: 0,
          ),
        ],
      );
    });
    await tester.pumpWidget(MaterialApp(
      home: StudyHistoryScreen(repository: repository, now: () => today),
    ));
    await tester.pumpAndSettle();
    expect(find.text('여행 스페인어'), findsOneWidget);
    expect(find.text('완주 3회 · 학습 24분'), findsOneWidget);
    expect(find.text('정원 보기'), findsOneWidget);
    await tester.tap(
      find.bySemanticsLabel('${other.month}월 ${other.day}일, 학습 기록 있음'),
    );
    await tester.pumpAndSettle();
    expect(find.text('일상 문장'), findsOneWidget);
    expect(find.text('완주 0회 · 학습 7분'), findsOneWidget);
    expect(find.text('여행 스페인어'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets(
      'November reveals one puzzle piece per recorded day and keeps date details',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = StudyRepository(db: database);
    await tester.runAsync(() async {
      for (final title in ['여행 스페인어', '일상 문장']) {
        await repository.recordFlashcardStudy(
          setId: title,
          setTitle: title,
          days: [
            (
              day: '2026-11-03',
              activeTime: const Duration(minutes: 7),
              completedPasses: 0,
            ),
          ],
        );
      }
    });
    await tester.pumpWidget(MaterialApp(
      home: StudyHistoryScreen(
        repository: repository,
        now: () => DateTime(2026, 11, 4),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('도냐 페파가 달려오다'), findsOneWidget);
    expect(find.text('1 / 30 조각'), findsOneWidget);

    final puzzle = find.byType(StorybookStudyPuzzle);
    final colorMask = tester.widget<ClipPath>(
      find.byKey(const ValueKey('storybook-revealed-pieces')),
    );
    final path = colorMask.clipper!.getClip(const Size(500, 600));
    expect(path.contains(const Offset(250, 50)), isTrue);
    expect(path.contains(const Offset(350, 50)), isFalse);
    final illustration =
        find.descendant(of: puzzle, matching: find.byType(Image));
    expect(illustration, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('storybook-revealed-pieces')),
        matching: illustration,
      ),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('11월 3일, 학습 기록 있음'));
    await tester.pumpAndSettle();
    expect(tester.widget<StorybookStudyPuzzle>(puzzle).selectedDay, 3);
    await tester.scrollUntilVisible(find.text('여행 스페인어'), 180);
    expect(find.text('11월 3일'), findsOneWidget);
    expect(find.text('완주 0회 · 학습 7분'), findsWidgets);
    expect(find.text('일상 문장'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('달력 보기'), -180);
    await tester.tap(find.text('달력 보기'));
    await tester.pumpAndSettle();
    expect(puzzle, findsNothing);
    expect(find.text('11월 3일'), findsOneWidget);
    await tester.tap(find.text('퍼즐 보기'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 30 조각'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('the story runs for 14 months, with distinct bundled artwork',
      (tester) async {
    expect(StorybookChapter.forMonth(DateTime(2026, 10)), isNull);
    expect(StorybookChapter.forMonth(DateTime(2028)), isNull);
    final chapters = [
      for (var i = 0; i < 14; i++)
        StorybookChapter.forMonth(DateTime(2026, 11 + i))!,
    ];
    expect(chapters.first, StorybookChapter.rescuePrologue);
    expect(chapters[2], StorybookChapter.coin);
    expect(chapters.last, StorybookChapter.celebration);
    expect(chapters.map((chapter) => chapter.assetPath).toSet(), hasLength(14));
    final manifest = await tester
        .runAsync(() => AssetManifest.loadFromAssetBundle(rootBundle));
    for (final chapter in chapters) {
      expect(manifest!.listAssets(), contains(chapter.assetPath));
    }
  });

  testWidgets(
      'blank puzzle months display their exact day count without artwork',
      (tester) async {
    for (final (month, days, chapter) in [
      (DateTime(2027, 1), 31, StorybookChapter.coin),
      (DateTime(2027, 2), 28, StorybookChapter.ribbon),
      (DateTime(2028, 2), 29, StorybookChapter.ribbon),
    ]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StorybookStudyPuzzle(
            chapter: chapter,
            month: month,
            revealedDays: const {},
            selectedDay: 1,
            today: null,
            onSelected: (_) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('0 / $days 조각'), findsOneWidget);
      expect(find.bySemanticsLabel('${month.month}월 $days일, 학습 기록 없음'),
          findsOneWidget);
      expect(find.bySemanticsLabel('${month.month}월 ${days + 1}일, 학습 기록 없음'),
          findsNothing);
      expect(find.byType(Image), findsNothing);
    }
  });

  testWidgets('two continuous rounds are recorded as two passes',
      (tester) async {
    const settings = FlashcardReadingSettings(
      enabled: true,
      cardGap: 0,
      steps: [FlashcardReadingStep()],
    );
    SharedPreferences.setMockInitialValues({
      'flashcardAdvancedReading': jsonEncode(settings.toJson()),
    });
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = StudyRepository(db: database);
    final handler = _HistoryAudioHandler();
    ttsBackgroundHandler = handler;
    addTearDown(() => ttsBackgroundHandler = null);
    await tester.runAsync(repository.totalPoints);
    final now = DateTime.now();
    final set = LocalFlashcardSet(
      id: 'set',
      title: '문장 세트',
      description: '',
      createdAt: now,
      updatedAt: now,
      itemCount: 2,
    );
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
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(MaterialApp(
      home: FlashcardStudyScreen(
        set: set,
        studyRepository: repository,
        flashcards: const [
          {'text': 'Buenos días.'},
          {'text': 'Buenas tardes.'},
        ],
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('재생'));
    await tester.pumpAndSettle();
    await handler.onFlashcardCommand!(TtsMediaCommand.pause);
    speech.single.finish.complete(1);
    await tester.pumpAndSettle();
    await handler.onFlashcardCommand!(TtsMediaCommand.play);
    await tester.pumpAndSettle();
    const expected = [
      'Buenos días.',
      'Buenas tardes.',
      'Buenos días.',
      'Buenas tardes.',
    ];
    for (var i = 0; i < expected.length; i++) {
      final playing = speech[i + 1];
      expect(playing.text, expected[i]);
      playing.finish.complete(1);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('일시정지'));
    await tester.pumpAndSettle();
    if (speech.length > expected.length + 1) speech.last.finish.complete(1);
    await tester.pumpAndSettle();
    final rows = await tester.runAsync(
      () => repository.watchFlashcardStudyMonth(now).first,
    );
    expect(rows?.single.setTitle, set.title);
    expect(rows?.single.completedPasses, 2);
    await tester.pumpWidget(const SizedBox());
    expect(handler.onFlashcardCommand, isNull);
  });

  testWidgets('reopening a set restores the active repeat and piece',
      (tester) async {
    const settings = FlashcardReadingSettings(
      enabled: true,
      cardGap: 0,
      steps: [
        FlashcardReadingStep(afterGap: 0),
        FlashcardReadingStep(
          kind: FlashcardReadingKind.chunks,
          repeat: 2,
          pieceGap: 0,
          repeatGap: 0,
          afterGap: 0,
        ),
      ],
      splits: {'El edificio es antiguo.': 'El edificio / es antiguo.'},
    );
    SharedPreferences.setMockInitialValues({
      'flashcardAdvancedReading': jsonEncode(settings.toJson()),
    });
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = StudyRepository(db: database);
    await tester.runAsync(repository.totalPoints);
    ttsBackgroundHandler = _HistoryAudioHandler();
    addTearDown(() => ttsBackgroundHandler = null);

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
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final now = DateTime.now();
    const cards = [
      {'id': 'hello', 'text': 'Hola.'},
      {'id': 'building', 'text': 'El edificio es antiguo.'},
    ];
    var cardOrder = cards;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              for (final id in ['main', 'other'])
                TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => FlashcardStudyScreen(
                        set: LocalFlashcardSet(
                          id: id,
                          title: id,
                          description: '',
                          createdAt: now,
                          updatedAt: now,
                          itemCount: cards.length,
                        ),
                        flashcards: cardOrder,
                        studyRepository: repository,
                      ),
                    ),
                  ),
                  child: Text(id),
                ),
            ],
          ),
        ),
      ),
    ));

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> finish(String text) async {
      expect(speech.last.text, text);
      speech.last.finish.complete(1);
      await tester.pumpAndSettle();
    }

    Future<void> exit() async {
      await tap(find.byTooltip('Back'));
      await tap(find.text('종료'));
      await tester.runAsync(() async {
        await repository.totalPoints();
      });
      await tester.pumpAndSettle();
    }

    await tap(find.text('main'));
    await tap(find.byTooltip('재생'));
    await finish('Hola.');
    await finish('Hola.');
    await finish('Hola.');
    await finish('El edificio es antiguo.');
    await finish('El edificio');
    await finish('es antiguo.');
    await finish('El edificio');
    expect(speech.last.text, 'es antiguo.');

    await exit();
    await finish('es antiguo.');
    await tap(find.text('other'));
    expect(find.text('1 / 2'), findsOneWidget);
    await exit();

    await tap(find.text('main'));
    expect(find.text('2 / 2'), findsOneWidget);
    expect(speech, hasLength(8));
    await tap(find.byTooltip('재생'));
    expect(speech, hasLength(9));
    await finish('es antiguo.');
    await tap(find.byTooltip('일시정지'));
    if (speech.length > 9) await finish('Hola.');
    final rows = await tester.runAsync(
      () => repository.watchFlashcardStudyMonth(now).first,
    );
    expect(rows?.single.completedPasses, 1);
    await exit();

    cardOrder = cards.reversed.toList();
    await tap(find.text('main'));
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
