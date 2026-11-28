import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:langbat/features/photo_flashcards/data/eleven_labs_tts_service.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_reading.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_study_screen.dart';
import 'package:langbat/services/audio_handler.dart';
import 'package:langbat/src/services/app_path_service.dart';
import 'package:langarden_common/widgets/tts_controls.dart';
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
  testWidgets('advanced reading persists when leaving with Back',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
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
      await tester.tap(find.byTooltip('고급 읽기 설정'));
      await tester.pumpAndSettle();
    }

    final toggle = find.widgetWithText(SwitchListTile, '고급 읽기 사용');
    await openStudy();
    await openSettings();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final autoToggle = find.widgetWithText(
      SwitchListTile,
      'ElevenLabs 끊어읽기 자동 준비',
    );
    await tester.tap(autoToggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('원문 10회 · 뜻 1회'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await openSettings();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(tester.widget<SwitchListTile>(autoToggle).value, isTrue);
    expect(find.text('1. 앞면 전체 문장 · 10회'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await openStudy();
    await openSettings();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openStudy();
    await openSettings();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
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
        final controls = tester.widget<TTSControls>(find.byType(TTSControls));
        handler.stopAt =
            Duration(milliseconds: (settings.cardGap * 1000).round());
        await tester.runAsync(() async {
          handler.reachedCardGap = Completer<void>();
          handler.finishCardGap = Completer<bool>();
          controls.onToggleTTS();
          try {
            // Stop before advancing to the next card or awarding study points.
            await handler.reachedCardGap!.future.timeout(
              const Duration(seconds: 3),
            );
          } finally {
            controls.onToggleTTS();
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
