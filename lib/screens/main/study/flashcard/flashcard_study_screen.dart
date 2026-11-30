import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:langbat/src/services/study_preferences.dart';
import 'package:langbat/src/services/app_path_service.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:langbat/features/photo_flashcards/data/eleven_labs_tts_service.dart';
import 'package:langbat/services/audio_handler.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:langbat/src/repos/flashcard_repository.dart';
import 'package:langbat/src/repos/local_models.dart';
import 'package:langbat/src/repos/study_repository.dart';
import 'package:langbat/src/services/flashcard_study_tracker.dart';

import 'flashcard_reading.dart';
import 'flashcard_reading_settings_screen.dart';
import 'flashcard_step_editor.dart';

typedef _RoutinePosition = ({int card, int step, int repeat, int piece});

class FlashcardStudyScreen extends StatefulWidget {
  final List<Map<String, dynamic>> flashcards;

  const FlashcardStudyScreen({
    super.key,
    required this.flashcards,
    this.set,
    this.studyRepository,
    this.elevenLabs,
  });

  final ElevenLabsTtsService? elevenLabs;
  final LocalFlashcardSet? set;
  final StudyRepository? studyRepository;

  @override
  _FlashcardStudyScreenState createState() => _FlashcardStudyScreenState();
}

class _FlashcardStudyScreenState extends State<FlashcardStudyScreen> {
  int _playCount = 0;
  int _currentIndex = 0;
  bool _showMeaning = false;
  late List<Map<String, dynamic>> _cards;
  final bool _repeatEnabled = false;
  bool _shuffleEnabled = false;
  int _timerMinutes = 0;
  bool _isPlaying = false;
  bool _isPaused = false;
  int? _previewStepIndex;
  int? _activeRoutineStepIndex;
  _RoutinePosition? _routinePosition;
  bool _routineHadAudioError = false;
  bool _announcedCompletion = false;
  FlashcardStudyTracker? _studyTracker;
  bool _restoringProgress = false;
  StudyPreferences? _progressPrefs;
  Future<void> _progressWrite = Future.value();
  String? _lastProgress;
  String? _studyOrder;
  List<String>? _shuffledOrder;
  Future<void>? _pendingPlaybackStop;
  int _playbackGeneration = 0;
  String? _editingCardKey;
  List<int>? _draftBoundaries;
  List<int>? _draftStepOrder;
  final FlutterTts _flutterTts = FlutterTts();
  late final _elevenLabs = widget.elevenLabs ??
      ElevenLabsTtsService(paths: const AppPathService().pinned);
  late final _flashcardRepository =
      FlashcardRepository(db: widget.studyRepository?.db);
  late final _studyRepository = widget.studyRepository ?? StudyRepository();
  bool get _ttsEnabled => true;
  String _frontLanguage = "es-ES";
  String _backLanguage = "ko-KR";
  List<Map<String, String>> _availableVoices = [];
  Map<String, String>? _frontVoice;
  Map<String, String>? _backVoice;
  double _fontSize = 40.0;
  double _legacyDeviceRate = 0.5;
  bool _useElevenLabs = false;
  bool _keepScreenAwake = true;
  String _elevenLabsApiKey = '';
  String _elevenLabsFrontVoiceId = '';
  String _elevenLabsBackVoiceId = '';
  String _elevenLabsModelId = 'eleven_flash_v2_5';
  int _elevenLabsStartOffsetMs = 0;
  String? _lastElevenLabsError;
  bool _loadingElevenLabsUsage = false;
  ElevenLabsSubscriptionUsage? _elevenLabsUsage;
  FlashcardReadingSettings _advancedReading = const FlashcardReadingSettings();
  static const _advancedReadingKey = 'flashcardAdvancedReading';
  static const _readingTemplatesKey = 'flashcardReadingTemplates';
  String? get _setReadingRoutineKey =>
      widget.set == null ? null : 'flashcardReadingRoutine.${widget.set!.id}';
  static const _keepScreenAwakeKey = 'flashcardKeepScreenAwake';
  Future<void> _screenAwakeWrite = Future.value();
  bool? _screenAwakeTarget;

  bool get _elevenLabsConfigured =>
      (_advancedReading.cacheOnly || _elevenLabsApiKey.trim().isNotEmpty) &&
      (_elevenLabsFrontVoiceId.trim().isNotEmpty ||
          (_advancedReading.cloudMeaning &&
              _elevenLabsBackVoiceId.trim().isNotEmpty));

  Timer? _countdownTimer;
  Duration? _remainingTime;
  TTSBackgroundHandler? _mediaHandler;
  late final _mediaCommand = _handleMediaCommand;

  @override
  void initState() {
    super.initState();
    _cards = List.from(widget.flashcards);
    if (widget.set case final set?) {
      _restoringProgress = _cards.isNotEmpty;
      _studyTracker = FlashcardStudyTracker(
        cardCount: _cards.length,
        persist: (days) => _studyRepository.recordFlashcardStudy(
          setId: set.id,
          setTitle: set.title,
          days: days,
        ),
      );
      _mediaHandler = ttsBackgroundHandler;
      _mediaHandler?.onFlashcardCommand = _mediaCommand;
    }
    if (!_ttsEnabled) {
      _initializeTTSSettings();
      return;
    }
    _flutterTts.setSpeechRate(_legacyDeviceRate);
    _flutterTts.setVolume(1.0);
    _flutterTts.setPitch(1.0);
    _flutterTts.awaitSpeakCompletion(true);
    if (Platform.isIOS) {
      _flutterTts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playback,
        [IosTextToSpeechAudioCategoryOptions.mixWithOthers],
      );
    }
    _initializeTTSSettings();
  }

  Future<void> _initializeTTSSettings() async {
    try {
      await loadTTSSettingsLocally();
    } finally {
      if (mounted && _restoringProgress) {
        setState(() => _restoringProgress = false);
      }
    }
    if (_elevenLabsApiKey.trim().isNotEmpty) {
      _loadElevenLabsUsage(showError: false);
    }
    await _loadAvailableVoices();
  }

  Future<bool> _onWillPop() async {
    if (_editingCardKey != null) {
      _cancelChunkEdit();
      return false;
    }
    if (_draftStepOrder != null) {
      setState(() => _draftStepOrder = null);
      return false;
    }
    final shouldExit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("학습을 종료할까요?"),
        content: Text(
          _playCount > 0
              ? "지금까지 플래시카드 $_playCount장을 학습했어요.\n학습 위치와 포인트가 저장됩니다."
              : "다시 열면 마지막 학습 위치에서 이어갈 수 있어요.",
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop(false);
            },
            child: const Text("취소"),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text("종료"),
          ),
        ],
      ),
    );

    if (shouldExit != true) return false;

    await _stopPlaybackForExit();
    await _progressWrite;
    await _givePoints();
    return true;
  }

  Future<void> _stopPlaybackForExit() async {
    _playbackGeneration += 1;
    _isPlaying = false;
    _isPaused = false;
    _syncScreenAwake();
    _stopCountdown();
    final saving = _pauseStudyRecord();
    if (_ttsEnabled) {
      await _flutterTts.stop();
      await ttsBackgroundHandler?.stopPlayback();
    }
    await saving;
  }

  @override
  void dispose() {
    _playbackGeneration += 1;
    _isPlaying = false;
    _isPaused = false;
    _syncScreenAwake();
    _stopCountdown();
    unawaited(_pauseStudyRecord());
    if (_mediaHandler?.onFlashcardCommand == _mediaCommand) {
      _mediaHandler?.onFlashcardCommand = null;
    }
    if (_ttsEnabled) {
      _flutterTts.stop();
      ttsBackgroundHandler?.stopPlayback();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_restoringProgress) {
      return Scaffold(
        appBar: AppBar(title: const Text('플래시카드 학습')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_cards.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text("플래시카드 학습")),
        body: const Center(child: Text("학습할 카드가 없습니다.")),
      );
    }

    final currentCard = _cards[_currentIndex];
    final frontText = ((currentCard["text"] ?? "") as String).trim();
    final backText = (currentCard["meaning"] ?? "") as String; // 한국어
    final imageUrl = (currentCard["imageUrl"] ?? "") as String; // ✅ 단일 이미지
    final displayText = _showMeaning ? backText : frontText; // 텍스트만 전환
    final editing = _editingCardKey != null;
    final stepOrder = _draftStepOrder;
    final reordering = stepOrder != null;
    final steps = _advancedReading.steps;
    final activeStepIndex =
        _isPlaying ? _previewStepIndex ?? _activeRoutineStepIndex : null;
    final activeStep = activeStepIndex == null ? null : steps[activeStepIndex];
    final canEditChunks = RegExp(r'\S+\s+\S').hasMatch(frontText);
    final canShowBoundaries = !_showMeaning &&
        canEditChunks &&
        (editing ||
            steps.any((step) => step.kind == FlashcardReadingKind.chunks));
    final boundaries = canShowBoundaries
        ? (editing
                ? _draftBoundaries
                : _advancedReading.manualBoundaries(
                    _cardSplitKey(currentCard, frontText),
                    frontText,
                  )) ??
            _automaticBoundaries(frontText, playingStep: activeStep)
        : const <int>[];
    final size = MediaQuery.of(context).size;
    final isLandscape = size.width > size.height;
    final isTablet = size.shortestSide >= 600;
    final hasImage = imageUrl.isNotEmpty;

    return WillPopScope(
      onWillPop: _onWillPop,
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 44,
          title: const Text("플래시카드 학습"),
          actions: [
            if (editing)
              IconButton(
                tooltip: '구간 편집 취소',
                onPressed: _cancelChunkEdit,
                icon: const Icon(Icons.close),
              )
            else if (reordering)
              IconButton(
                tooltip: '순서 변경 취소',
                onPressed: () => setState(() => _draftStepOrder = null),
                icon: const Icon(Icons.close),
              )
            else
              IconButton(
                tooltip: '설정',
                icon: const Icon(Icons.settings_outlined),
                onPressed: _openSettings,
              ),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
            child: Column(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: editing || reordering
                        ? null
                        : () => setState(() => _showMeaning = !_showMeaning),
                    child: _FlashcardContent(
                      text: displayText,
                      imageUrl: imageUrl,
                      hasImage: hasImage,
                      isLandscape: isLandscape,
                      isTablet: isTablet,
                      maxFontSize: _fontSize,
                      boundaries: boundaries,
                      onWordHeld: !_showMeaning && canEditChunks && !reordering
                          ? (offset) => _beginChunkEdit(
                                currentCard,
                                afterWord: offset,
                              )
                          : null,
                      onBoundaryRemoved: editing
                          ? (offset) => setState(() {
                                _draftBoundaries = [...boundaries]
                                  ..remove(offset);
                              })
                          : null,
                    ),
                  ),
                ),
                if (stepOrder != null)
                  _ReadingStepReorderBar(
                    steps: steps,
                    order: stepOrder,
                    onReorder: _moveDraftStep,
                    onDone: _finishStepReorder,
                  )
                else if (!editing)
                  _ReadingStepChips(
                    steps: steps,
                    activeIndex: activeStepIndex,
                    onPressed: (index) => _playStepPreview(steps[index], index),
                    canPlay: (step) => step.kind == FlashcardReadingKind.meaning
                        ? backText.trim().isNotEmpty
                        : frontText.isNotEmpty,
                    onLongPress: (index) => _editReadingStep(context, index),
                    onAdd: () => _editReadingStep(context, steps.length),
                    onReorder: steps.length > 1 ? _beginStepReorder : null,
                  ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: editing
            ? _chunkEditBar(frontText, boundaries.length)
            : _playbackBar(
                enabled: !reordering,
                onEditCard:
                    canEditChunks ? () => _beginChunkEdit(currentCard) : null,
              ),
      ),
    );
  }

  // === 아래 로직은 그대로 ===

  void _startTTS({bool preserveRemainingTime = false}) async {
    if (_cards.isEmpty || _restoringProgress) return;
    if (!_ttsEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("macOS에서는 현재 음성 재생을 비활성화했습니다.")),
      );
      return;
    }

    final generation = ++_playbackGeneration;
    final firstCard = _currentIndex;
    if (_routinePosition?.card != firstCard) {
      _routinePosition = (card: firstCard, step: 0, repeat: 0, piece: 0);
      _routineHadAudioError = false;
    }
    setState(() {
      _previewStepIndex = null;
      _activeRoutineStepIndex = null;
      _isPlaying = true;
      _isPaused = false;
      if (!preserveRemainingTime) {
        _remainingTime =
            _timerMinutes > 0 ? Duration(minutes: _timerMinutes) : null;
      }
    });
    _syncScreenAwake();

    await _pendingPlaybackStop;
    if (!_isCurrentPlayback(generation)) return;
    if (_remainingTime != null) _startCountdown();
    await ttsBackgroundHandler?.beginContinuousSession();

    int index = firstCard;
    while (_isCurrentPlayback(generation)) {
      if (_remainingTime != null && _remainingTime!.inSeconds <= 0) break;

      await _playCard(index, generation);
      if (generation != _playbackGeneration) return;
      index = (index + 1) % _cards.length;
    }

    if (generation != _playbackGeneration) return;
    unawaited(_pauseStudyRecord());
    await (_pendingPlaybackStop = _stopPlaybackAudio());
    if (generation != _playbackGeneration) return;
    _stopCountdown();

    if (!mounted) return;
    setState(() {
      _isPlaying = false;
      _isPaused = false;
      _remainingTime = null;
    });
    _syncScreenAwake();
  }

  void _pauseTTS({bool keepMediaControls = false}) {
    if (!_isPlaying) return;
    _playbackGeneration += 1;
    _stopCountdown();
    unawaited(_pauseStudyRecord());
    setState(() {
      _isPaused = _previewStepIndex == null || _routinePosition != null;
      _previewStepIndex = null;
      _activeRoutineStepIndex = null;
      _isPlaying = false;
    });
    _syncScreenAwake();
    if (_ttsEnabled) {
      _pendingPlaybackStop =
          _stopPlaybackAudio(keepMediaControls: keepMediaControls);
    }
  }

  Future<void> _stopPlaybackAudio({bool keepMediaControls = false}) async {
    await _pendingPlaybackStop;
    try {
      await Future.wait([
        _flutterTts.stop(),
        if (ttsBackgroundHandler case final handler?)
          keepMediaControls ? handler.pausePlayback() : handler.stopPlayback(),
      ]);
    } catch (error) {
      debugPrint('Flashcard audio failed to stop: $error');
    }
  }

  Future<void> _handleMediaCommand(TtsMediaCommand command) async {
    if (!mounted) return;
    if (command == TtsMediaCommand.play) {
      if (!_isPlaying && _editingCardKey == null && _draftStepOrder == null) {
        _startTTS(preserveRemainingTime: _isPaused);
      }
    } else {
      if (_isPlaying) {
        _pauseTTS(keepMediaControls: command == TtsMediaCommand.pause);
      } else if (command == TtsMediaCommand.stop) {
        _pendingPlaybackStop = _stopPlaybackAudio();
      }
      await _pendingPlaybackStop;
    }
  }

  Future<void> _pauseStudyRecord() async {
    _studyTracker?.pause();
    await _studyTracker?.flush();
  }

  Future<T> _duringStudy<T>(Future<T> Function() action) async {
    final tracker = _previewStepIndex == null ? _studyTracker : null;
    final token = tracker?.beginActivity();
    try {
      return await action();
    } finally {
      if (token != null) tracker!.finishActivity(token);
    }
  }

  Future<void> saveTTSSettingsLocally() async {
    final prefs = await StudyPreferences.getInstance();
    await prefs.setBool('photoTtsUseElevenLabs', _useElevenLabs);
    await prefs.setBool('shuffleEnabled', _shuffleEnabled);
    await prefs.setInt('timerMinutes', _timerMinutes);
    await prefs.setString('frontLanguage', _frontLanguage);
    await prefs.setString('backLanguage', _backLanguage);
    await prefs.setString('frontVoiceName', _frontVoice?['name'] ?? '');
    await prefs.setString('frontVoiceLocale', _frontVoice?['locale'] ?? '');
    await prefs.setString('backVoiceName', _backVoice?['name'] ?? '');
    await prefs.setString('backVoiceLocale', _backVoice?['locale'] ?? '');
    await prefs.setDouble('flashcardFontSize', _fontSize);
    await prefs.setBool(_keepScreenAwakeKey, _keepScreenAwake);
  }

  Future<void> loadTTSSettingsLocally() async {
    final prefs = await StudyPreferences.getInstance();
    if (!mounted) return;
    final advanced = prefs.getString(_advancedReadingKey);
    if (advanced != null) {
      try {
        _advancedReading = FlashcardReadingSettings.fromJson(
          jsonDecode(advanced) as Map<String, dynamic>,
        );
      } catch (error) {
        debugPrint('Failed to read advanced flashcard settings: $error');
      }
    }

    _legacyDeviceRate = prefs.getDouble('ttsSpeed') ?? _legacyDeviceRate;
    if (!_advancedReading.enabled) {
      final legacyMode = prefs.getString('readingMode');
      if (legacyMode != null) {
        final gap = (prefs.getDouble('cardIntervalSeconds') ?? 0.5)
            .clamp(0, 20)
            .toDouble();
        final speed = (_legacyDeviceRate * 2).clamp(0.5, 1.5).toDouble();
        final repeat = (prefs.getInt('repeatCount') ?? 1).clamp(1, 20);
        final front = FlashcardReadingStep(speed: speed, afterGap: gap);
        final back = front.copyWith(kind: FlashcardReadingKind.meaning);
        final steps = switch (legacyMode) {
          '앞면만' => [front.copyWith(repeat: repeat, repeatGap: gap)],
          '뒷면만' => [back.copyWith(repeat: repeat, repeatGap: gap)],
          '뒤앞' => [
              for (var i = 0; i < repeat; i++) ...[back, front]
            ],
          _ => [
              for (var i = 0; i < repeat; i++) ...[front, back]
            ],
        };
        _advancedReading = _advancedReading.copyWith(
            enabled: true, steps: steps, cardGap: gap);
      } else {
        _advancedReading = _advancedReading.copyWith(enabled: true);
      }
    }
    if (_setReadingRoutineKey case final key?) {
      final savedRoutine = prefs.getString(key);
      if (savedRoutine != null) {
        try {
          final routine = FlashcardReadingSettings.fromJson(
            jsonDecode(savedRoutine) as Map<String, dynamic>,
          );
          _advancedReading = _advancedReading.copyWith(
            steps: routine.steps,
            cardGap: routine.cardGap,
          );
        } catch (error) {
          debugPrint('Failed to read flashcard set routine: $error');
        }
      }
    }
    final legacyFont = prefs.getDouble('fontSize');
    setState(() {
      _shuffleEnabled = prefs.getBool('shuffleEnabled') ?? _shuffleEnabled;
      _timerMinutes = prefs.getInt('timerMinutes') ?? _timerMinutes;
      _frontLanguage = prefs.getString('frontLanguage') ?? _frontLanguage;
      _backLanguage = prefs.getString('backLanguage') ?? _backLanguage;
      _fontSize = (prefs.getDouble('flashcardFontSize') ??
              (legacyFont == 28 ? null : legacyFont) ??
              _fontSize)
          .clamp(24, 64)
          .toDouble();
      _useElevenLabs = prefs.getBool('photoTtsUseElevenLabs') ?? _useElevenLabs;
      _keepScreenAwake = prefs.getBool(_keepScreenAwakeKey) ?? _keepScreenAwake;
      _elevenLabsApiKey =
          prefs.getString('photoTtsElevenLabsApiKey') ?? _elevenLabsApiKey;
      _elevenLabsFrontVoiceId =
          prefs.getString('photoTtsElevenLabsFrontVoiceId') ??
              _elevenLabsFrontVoiceId;
      _elevenLabsBackVoiceId =
          prefs.getString('photoTtsElevenLabsBackVoiceId') ??
              _elevenLabsBackVoiceId;
      _elevenLabsModelId =
          prefs.getString('photoTtsElevenLabsModelId') ?? _elevenLabsModelId;
      _elevenLabsStartOffsetMs =
          prefs.getInt('photoTtsElevenLabsStartOffsetMs') ??
              _elevenLabsStartOffsetMs;
      if (widget.set != null && _cards.isNotEmpty) _restoreProgress(prefs);
    });
  }

  String get _progressKey => 'flashcardStudyProgress.${widget.set!.id}';

  String _progressCardId(Map<String, dynamic> card) =>
      card['id']?.toString() ?? 'index:${widget.flashcards.indexOf(card)}';

  String get _orderSignature => _studyOrder ??= _progressSignature([
        for (final card in _cards)
          [_progressCardId(card), card['text'], card['meaning']],
      ]);

  String _progressSignature(Object value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();

  String _routineSignature(Map<String, dynamic> card) {
    final text = (card['text'] as String? ?? '').trim();
    return _progressSignature([
      text,
      card['meaning'],
      for (final step in _advancedReading.steps)
        [step.kind.name, step.repeat, step.chunkCount],
      _advancedReading.manualBoundaries(_cardSplitKey(card, text), text),
    ]);
  }

  void _restoreProgress(StudyPreferences prefs) {
    _progressPrefs = prefs;
    final saved = prefs.get(_progressKey);
    if (saved is! String) return;
    try {
      final data = jsonDecode(saved) as Map<String, dynamic>;
      final cardId = data['cardId'] as String;
      final fallback = data['index'] as int;
      final shuffled =
          (data['shuffledOrder'] as List?)?.cast<String>().toList();
      if (shuffled != null) {
        final cardsById = {
          for (final card in _cards) _progressCardId(card): card
        };
        if (shuffled.length == _cards.length &&
            shuffled.toSet().length == _cards.length &&
            shuffled.every(cardsById.containsKey)) {
          _shuffledOrder = shuffled;
          _cards = [for (final id in shuffled) cardsById[id]!];
        }
      }

      final index =
          _cards.indexWhere((card) => _progressCardId(card) == cardId);
      _currentIndex = index < 0 ? fallback.clamp(0, _cards.length - 1) : index;
      if (index >= 0 && data['order'] == _orderSignature) {
        _studyTracker?.restorePass(data['nextCard'] as int? ?? 0);
      }
      if (index < 0 || data['routine'] != _routineSignature(_cards[index])) {
        return;
      }
      final step = data['step'] as int?;
      final repeat = data['repeat'] as int?;
      final piece = data['piece'] as int?;
      if (step == null ||
          repeat == null ||
          piece == null ||
          !_readingStepIndicesForCard(_cards[index]).contains(step)) {
        return;
      }
      final readingStep = _advancedReading.steps[step];
      if (repeat < 0 || repeat >= readingStep.repeat || piece < 0) return;
      final card = _cards[index];
      final front = readingStep.kind != FlashcardReadingKind.meaning;
      final text = (card[front ? 'text' : 'meaning'] as String? ?? '').trim();
      final pieces = readingStep.pieces(
        text,
        boundaryOffsets: front
            ? _advancedReading.manualBoundaries(_cardSplitKey(card, text), text)
            : null,
      );
      if (piece >= pieces.length) return;
      _routinePosition =
          (card: index, step: step, repeat: repeat, piece: piece);
      _routineHadAudioError = data['audioError'] == true;
      _showMeaning = !front;
    } catch (error) {
      debugPrint('Failed to restore flashcard study position: $error');
    }
  }

  void _saveProgress(int index) {
    final prefs = _progressPrefs;
    if (prefs == null) return;
    final card = _cards[index];
    final position = _routinePosition;
    final key = _progressKey;
    final saved = jsonEncode({
      'cardId': _progressCardId(card),
      'index': index,
      'order': _orderSignature,
      'shuffledOrder': _shuffledOrder,
      'nextCard': _studyTracker?.nextCard,
      if (position != null &&
          position.card == index &&
          position.step < _advancedReading.steps.length) ...{
        'routine': _routineSignature(card),
        'step': position.step,
        'repeat': position.repeat,
        'piece': position.piece,
        'audioError': _routineHadAudioError,
      },
    });
    if (saved == _lastProgress) return;
    _lastProgress = saved;
    _progressWrite = _progressWrite.then((_) async {
      try {
        if (!await prefs.setString(key, saved)) {
          throw StateError('Preferences rejected flashcard study progress');
        }
      } catch (error) {
        if (_lastProgress == saved) _lastProgress = null;
        debugPrint('Failed to save flashcard study position: $error');
      }
    });
  }

  Future<void> _openSettings() async {
    if (_isPlaying) _pauseTTS();
    final prefs = await StudyPreferences.getInstance();
    if (!mounted) return;
    final templates = _loadReadingTemplates(prefs);
    final restart = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (context) => StatefulBuilder(
          builder: (settingsContext, refresh) {
            void update(VoidCallback change) {
              change();
              refresh(() {});
            }

            Future<void> edit(int index) async {
              await _editReadingStep(settingsContext, index);
              if (settingsContext.mounted) refresh(() {});
            }

            return FlashcardReadingSettingsScreen(
              settings: _advancedReading,
              templates: templates,
              onPreset: (template) => update(() {
                _saveAdvancedReading(
                  _advancedReading.copyWith(
                    steps: template.steps,
                    cardGap: template.cardGap,
                  ),
                  saveRoutine: true,
                );
              }),
              onSaveTemplate: (name) async {
                final template = (
                  steps: List<FlashcardReadingStep>.unmodifiable(
                    _advancedReading.steps,
                  ),
                  cardGap: _advancedReading.cardGap,
                );
                update(() => templates[name] = template);
                try {
                  final saved = await prefs.setString(
                    _readingTemplatesKey,
                    jsonEncode({
                      for (final entry in templates.entries)
                        entry.key: {
                          'steps': [
                            for (final step in entry.value.steps) step.toJson(),
                          ],
                          'cardGap': entry.value.cardGap,
                        },
                    }),
                  );
                  if (!saved) throw StateError('Template save rejected');
                } catch (error) {
                  debugPrint('Failed to save flashcard template: $error');
                  templates.remove(name);
                  if (!settingsContext.mounted) return;
                  refresh(() {});
                  ScaffoldMessenger.of(settingsContext).showSnackBar(
                    const SnackBar(content: Text('템플릿을 저장하지 못했어요.')),
                  );
                  return;
                }
                if (!settingsContext.mounted) return;
                ScaffoldMessenger.of(settingsContext).showSnackBar(
                  SnackBar(content: Text('‘$name’ 템플릿을 저장했어요.')),
                );
              },
              onEditStep: edit,
              onAddStep: () => edit(_advancedReading.steps.length),
              onCardGap: (gap) => update(() {
                _advancedReading = _advancedReading.copyWith(cardGap: gap);
              }),
              onCardGapSaved: (gap) => _saveAdvancedReading(
                _advancedReading.copyWith(cardGap: gap),
                saveRoutine: true,
              ),
              onRestartCard: () => Navigator.of(settingsContext).pop(true),
              audioOptions: _audioOptions(settingsContext, update),
              studyOptions: _studyOptions(update),
            );
          },
        ),
      ),
    );
    if (mounted && restart == true) {
      _routinePosition = null;
      _routineHadAudioError = false;
      _saveProgress(_currentIndex);
      _startTTS(preserveRemainingTime: _isPaused);
    }
  }

  Map<String, FlashcardReadingTemplate> _loadReadingTemplates(
    StudyPreferences prefs,
  ) {
    final templates = <String, FlashcardReadingTemplate>{};
    final saved = prefs.get(_readingTemplatesKey);
    if (saved is! String) return templates;
    try {
      final data = jsonDecode(saved) as Map<String, dynamic>;
      for (final entry in data.entries) {
        try {
          final template = FlashcardReadingSettings.fromJson(
            entry.value as Map<String, dynamic>,
          );
          templates[entry.key] = (
            steps: template.steps,
            cardGap: template.cardGap,
          );
        } catch (error) {
          debugPrint('Failed to read a flashcard template: $error');
        }
      }
    } catch (error) {
      debugPrint('Failed to read flashcard templates: $error');
    }
    return templates;
  }

  String _cardSplitKey(Map<String, dynamic> card, String sentence) {
    final id = card['id'] ?? card['termId'];
    return jsonEncode([id ?? widget.flashcards.indexOf(card), sentence]);
  }

  List<int> _automaticBoundaries(
    String sentence, {
    FlashcardReadingStep? playingStep,
  }) {
    final step = playingStep?.kind == FlashcardReadingKind.chunks
        ? playingStep!
        : _advancedReading.steps.firstWhere(
            (step) => step.kind == FlashcardReadingKind.chunks,
            orElse: () => FlashcardReadingSettings.defaultChunkStep,
          );
    final automatic = step.pieces(sentence);
    return [
      for (final piece in automatic.take(automatic.length - 1)) piece.end
    ];
  }

  void _beginChunkEdit(Map<String, dynamic> card, {int? afterWord}) {
    if (_isPlaying) _pauseTTS();
    final sentence = (card['text'] as String? ?? '').trim();
    final cardKey = _cardSplitKey(card, sentence);
    setState(() {
      if (_editingCardKey != cardKey) {
        _editingCardKey = cardKey;
        _draftBoundaries = _advancedReading.manualBoundaries(cardKey, sentence);
      }
      if (afterWord != null && afterWord < sentence.length) {
        final existing = _draftBoundaries ?? _automaticBoundaries(sentence);
        _draftBoundaries = {...existing, afterWord}.toList()..sort();
      }
    });
  }

  void _cancelChunkEdit() => setState(() {
        _editingCardKey = null;
        _draftBoundaries = null;
      });

  Future<void> _finishChunkEdit(String sentence) async {
    final key = _editingCardKey;
    if (key == null) return;
    final boundaries = _draftBoundaries;
    _cancelChunkEdit();
    await _saveAdvancedReading(
      _advancedReading.withCardBoundaries(key, sentence, boundaries),
    );
  }

  Future<void> _saveAdvancedReading(
    FlashcardReadingSettings settings, {
    bool saveRoutine = false,
  }) async {
    final position = _routinePosition;
    final finishedCard =
        position != null && position.step >= _advancedReading.steps.length;
    if (position != null) {
      if (finishedCard) {
        _routinePosition = (
          card: position.card,
          step: settings.steps.length,
          repeat: 0,
          piece: 0,
        );
      } else if (!listEquals(_advancedReading.steps, settings.steps)) {
        _routinePosition = null;
        _routineHadAudioError = false;
      } else if (position.step < settings.steps.length &&
          settings.steps[position.step].kind == FlashcardReadingKind.chunks) {
        final card = _cards[position.card];
        final text = (card['text'] as String? ?? '').trim();
        final key = _cardSplitKey(card, text);
        if (!listEquals(_advancedReading.manualBoundaries(key, text),
            settings.manualBoundaries(key, text))) {
          _routinePosition = (
            card: position.card,
            step: position.step,
            repeat: position.repeat,
            piece: 0,
          );
        }
      }
    }
    setState(() => _advancedReading = settings);
    final prefs = await StudyPreferences.getInstance();
    final json = settings.toJson();
    final routineKey = _setReadingRoutineKey;
    if (routineKey == null) {
      await prefs.setString(_advancedReadingKey, jsonEncode(json));
    } else if (saveRoutine) {
      await prefs.setString(
          routineKey,
          jsonEncode({
            'steps': json['steps'],
            'cardGap': settings.cardGap,
          }));
    } else {
      Map<String, dynamic> shared = {};
      if (prefs.getString(_advancedReadingKey) case final saved?) {
        try {
          shared = jsonDecode(saved) as Map<String, dynamic>;
        } catch (error) {
          debugPrint('Failed to read shared flashcard settings: $error');
        }
      }
      // Keep the existing shared routine as the default for unconfigured sets.
      json.remove('enabled');
      json.remove('steps');
      json.remove('cardGap');
      await prefs.setString(
          _advancedReadingKey, jsonEncode({...shared, ...json}));
    }
    if (mounted && !finishedCard && position != _routinePosition) {
      _saveProgress(_currentIndex);
    }
  }

  void _beginStepReorder() {
    if (_isPlaying) _pauseTTS();
    setState(() {
      _draftStepOrder = List.generate(_advancedReading.steps.length, (i) => i);
    });
  }

  void _moveDraftStep(int from, int to) {
    final order = _draftStepOrder;
    if (order == null || from == to) return;
    setState(() => order.insert(to, order.removeAt(from)));
  }

  Future<void> _finishStepReorder() async {
    final order = _draftStepOrder;
    if (order == null) return;
    final steps = _advancedReading.steps;
    setState(() => _draftStepOrder = null);
    await _saveAdvancedReading(
      _advancedReading
          .copyWith(steps: [for (final index in order) steps[index]]),
      saveRoutine: true,
    );
  }

  Future<void> _editReadingStep(BuildContext anchor, int index) async {
    if (_isPlaying) _pauseTTS();
    final steps = [..._advancedReading.steps];
    final isNew = index == steps.length;
    final edit = await showModalBottomSheet<FlashcardStepEdit>(
      context: anchor,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => FlashcardStepEditor(
        initialStep: isNew ? const FlashcardReadingStep() : steps[index],
        index: index,
        stepCount: steps.length,
        isNew: isNew,
      ),
    );
    if (!mounted || edit == null) return;
    switch (edit.action) {
      case FlashcardStepAction.save:
        if (isNew) {
          steps.add(edit.step);
        } else {
          steps[index] = edit.step;
        }
      case FlashcardStepAction.delete:
        steps.removeAt(index);
      case FlashcardStepAction.moveEarlier:
      case FlashcardStepAction.moveLater:
        steps.removeAt(index);
        steps.insert(
          index + (edit.action == FlashcardStepAction.moveEarlier ? -1 : 1),
          edit.step,
        );
      case FlashcardStepAction.addAfter:
        steps[index] = edit.step;
        if (anchor.mounted) {
          final added = await showModalBottomSheet<FlashcardStepEdit>(
            context: anchor,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            builder: (_) => FlashcardStepEditor(
              initialStep: const FlashcardReadingStep(),
              index: index + 1,
              stepCount: steps.length + 1,
              isNew: true,
            ),
          );
          if (added != null) steps.insert(index + 1, added.step);
        }
    }
    if (mounted) {
      await _saveAdvancedReading(
        _advancedReading.copyWith(steps: steps),
        saveRoutine: true,
      );
    }
  }

  static const _languages = {
    'en-US': '영어',
    'es-ES': '스페인어',
    'ko-KR': '한국어',
    'fr-FR': '프랑스어',
    'de-DE': '독일어',
  };

  List<Widget> _audioOptions(
    BuildContext settingsContext,
    void Function(VoidCallback) update,
  ) {
    final advanced = _advancedReading;
    final sentence = (_cards[_currentIndex]['text'] as String? ?? '').trim();
    return [
      SwitchListTile(
        title: const Text('ElevenLabs 음성'),
        subtitle: _elevenLabsConfigured
            ? null
            : const Text('사진 플래시카드에서 API 키와 목소리를 설정하세요.'),
        value: _useElevenLabs && _elevenLabsConfigured,
        onChanged: _elevenLabsConfigured
            ? (value) => update(() => _changeElevenLabs(value))
            : null,
      ),
      SwitchListTile(
        title: const Text('저장 음성만 사용'),
        value: advanced.cacheOnly,
        onChanged: (value) => update(() {
          _saveAdvancedReading(advanced.copyWith(cacheOnly: value));
        }),
      ),
      if (_useElevenLabs && _elevenLabsConfigured) ...[
        SwitchListTile(
          title: const Text('끊어읽기 자동 준비'),
          subtitle: const Text('구간 정보가 없으면 필요한 문장을 한 번 합성합니다.'),
          value: advanced.autoPrepareSegments,
          onChanged: advanced.cacheOnly
              ? null
              : (value) => update(() {
                    _saveAdvancedReading(
                        advanced.copyWith(autoPrepareSegments: value));
                  }),
        ),
        SwitchListTile(
          title: const Text('뜻도 ElevenLabs로 읽기'),
          value: advanced.cloudMeaning,
          onChanged:
              _elevenLabsBackVoiceId.trim().isEmpty && !advanced.cloudMeaning
                  ? null
                  : (value) => update(() {
                        _saveAdvancedReading(
                            advanced.copyWith(cloudMeaning: value));
                      }),
        ),
        if (_elevenLabsApiKey.trim().isNotEmpty)
          ListTile(
            title: const Text('남은 할당량'),
            subtitle: Text(_elevenLabsUsageText),
            trailing: IconButton(
              tooltip: '할당량 새로고침',
              icon: const Icon(Icons.refresh),
              onPressed: () async {
                await _loadElevenLabsUsage();
                if (settingsContext.mounted) update(() {});
              },
            ),
          ),
        if (!advanced.cacheOnly &&
            !advanced.autoPrepareSegments &&
            _elevenLabsApiKey.trim().isNotEmpty &&
            _elevenLabsFrontVoiceId.trim().isNotEmpty &&
            RegExp(r'\S+\s+\S').hasMatch(sentence))
          TextButton(
            onPressed: () => _prepareCurrentSegments(settingsContext, sentence),
            child: const Text('현재 카드 끊어읽기 준비'),
          ),
      ],
      const SizedBox(height: 8),
      ..._deviceVoiceOptions(
        label: '앞면',
        language: _frontLanguage,
        voice: _frontVoice,
        onLanguage: (value) => update(() => _changeFrontLanguage(value)),
        onVoice: (value) => update(() => _changeFrontVoice(value)),
      ),
      ..._deviceVoiceOptions(
        label: '뒷면',
        language: _backLanguage,
        voice: _backVoice,
        onLanguage: (value) => update(() => _changeBackLanguage(value)),
        onVoice: (value) => update(() => _changeBackVoice(value)),
      ),
    ];
  }

  List<Widget> _deviceVoiceOptions({
    required String label,
    required String language,
    required Map<String, String>? voice,
    required ValueChanged<String> onLanguage,
    required ValueChanged<Map<String, String>?> onVoice,
  }) {
    final voices =
        _availableVoices.where((v) => _voiceMatchesLanguage(v, language));
    return [
      DropdownButtonFormField<String>(
        key: ValueKey('$label-language-$language'),
        initialValue: language,
        decoration: InputDecoration(labelText: '$label 언어'),
        onChanged: (value) {
          if (value != null) onLanguage(value);
        },
        items: [
          for (final entry in {
            if (!_languages.containsKey(language)) language: language,
            ..._languages
          }.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
      ),
      DropdownButtonFormField<Map<String, String>>(
        key: ValueKey('$label-voice-$language-${voice?['name']}'),
        initialValue: voices.contains(voice) ? voice : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: '$label 기기 음성'),
        hint: const Text('자동'),
        items: [
          const DropdownMenuItem(child: Text('자동')),
          for (final item in voices)
            DropdownMenuItem(
                value: item,
                child: Text('${item['name']} · ${item['locale']}',
                    overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onVoice,
      ),
      const SizedBox(height: 12),
    ];
  }

  List<Widget> _studyOptions(void Function(VoidCallback) update) => [
        SwitchListTile(
          title: const Text('재생 중 화면 켜두기'),
          subtitle: const Text('플래시카드를 재생하는 동안 자동 잠금을 막습니다.'),
          value: _keepScreenAwake,
          onChanged: (value) => update(() => _setKeepScreenAwake(value)),
        ),
        SwitchListTile(
          title: const Text('셔플'),
          value: _shuffleEnabled,
          onChanged: (v) => update(() => _toggleShuffle(v)),
        ),
        DropdownButtonFormField<int>(
          initialValue: _timerMinutes,
          decoration: const InputDecoration(labelText: '타이머'),
          items: [
            for (final minutes in {0, 5, 10, 15, 30, 60, 120, _timerMinutes})
              DropdownMenuItem(
                  value: minutes,
                  child: Text(minutes == 0 ? '없음' : '$minutes분')),
          ],
          onChanged: (v) {
            if (v != null) update(() => _setTimer(v));
          },
        ),
        const SizedBox(height: 12),
        ReadingValueSlider(
          label: '카드 글자 크기',
          value: _fontSize,
          min: 24,
          max: 64,
          tick: 2,
          unit: 'pt',
          onChanged: (v) => update(() => setState(() => _fontSize = v)),
          onChangeEnd: (_) => saveTTSSettingsLocally(),
        ),
      ];

  void _setKeepScreenAwake(bool enabled) {
    setState(() => _keepScreenAwake = enabled);
    _syncScreenAwake();
    saveTTSSettingsLocally();
  }

  void _syncScreenAwake() {
    final enabled = mounted && _keepScreenAwake && _isPlaying;
    if (_screenAwakeTarget == enabled) return;
    _screenAwakeTarget = enabled;
    _screenAwakeWrite = _screenAwakeWrite.then((_) async {
      try {
        await WakelockPlus.toggle(enable: enabled);
      } on MissingPluginException {
        // Some test and desktop environments do not register the plugin.
      } on PlatformException catch (error) {
        if (error.code != 'channel-error') {
          debugPrint('Failed to update flashcard screen wakelock: $error');
        }
      } catch (error) {
        debugPrint('Failed to update flashcard screen wakelock: $error');
      }
    });
  }

  bool _preparingCurrentSegments = false;

  Future<void> _prepareCurrentSegments(
      BuildContext anchor, String sentence) async {
    if (_preparingCurrentSegments) return;
    _preparingCurrentSegments = true;
    String message;
    try {
      final audio = await _elevenLabs.sentenceAudio(
        apiKey: _elevenLabsApiKey,
        voiceId: _elevenLabsFrontVoiceId,
        modelId: _elevenLabsModelId,
        text: sentence,
        languageCode: _frontLanguage.split('-').first,
        cacheOnly: false,
        legacySpeeds: {
          _legacyCloudSpeed(_legacyDeviceRate),
          ..._legacyCloudSpeeds
        },
        prepareSegments: true,
      );
      message = audio?.alignment == null
          ? '구간 정보가 없어 끊어읽기는 기기 음성을 사용합니다.'
          : '현재 카드의 끊어읽기 음성이 준비됐습니다.';
    } catch (_) {
      message = 'ElevenLabs 설정과 남은 사용량을 확인하세요.';
    } finally {
      _preparingCurrentSegments = false;
    }
    if (anchor.mounted) {
      ScaffoldMessenger.of(anchor)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _loadAvailableVoices() async {
    if (!_ttsEnabled) return;
    try {
      final voices = await _flutterTts.getVoices;
      if (voices is! List) return;

      final normalizedVoices = <Map<String, String>>[];
      final seen = <String>{};

      for (final rawVoice in voices) {
        if (rawVoice is! Map) continue;

        final name = rawVoice['name']?.toString() ?? '';
        final locale =
            (rawVoice['locale'] ?? rawVoice['language'])?.toString() ?? '';
        if (name.isEmpty || locale.isEmpty) continue;

        final key = '$name|$locale';
        if (seen.add(key)) {
          normalizedVoices.add({
            'name': name,
            'locale': locale,
          });
        }
      }

      normalizedVoices.sort((a, b) {
        final aLocale = a['locale'] ?? '';
        final bLocale = b['locale'] ?? '';
        final aName = a['name'] ?? '';
        final bName = b['name'] ?? '';
        final localeCompare = aLocale.compareTo(bLocale);
        return localeCompare == 0 ? aName.compareTo(bName) : localeCompare;
      });

      final prefs = await StudyPreferences.getInstance();
      final frontVoice = _findStoredVoice(
        normalizedVoices,
        prefs.getString('frontVoiceName'),
        prefs.getString('frontVoiceLocale'),
      );
      final backVoice = _findStoredVoice(
        normalizedVoices,
        prefs.getString('backVoiceName'),
        prefs.getString('backVoiceLocale'),
      );

      if (!mounted) return;
      setState(() {
        _availableVoices = normalizedVoices;
        _frontVoice = _voiceMatchesLanguage(frontVoice, _frontLanguage)
            ? frontVoice
            : null;
        _backVoice =
            _voiceMatchesLanguage(backVoice, _backLanguage) ? backVoice : null;
      });
    } catch (e) {
      debugPrint('Failed to load TTS voices: $e');
    }
  }

  Map<String, String>? _findStoredVoice(
    List<Map<String, String>> voices,
    String? name,
    String? locale,
  ) {
    if (name == null || name.isEmpty || locale == null || locale.isEmpty) {
      return null;
    }

    for (final voice in voices) {
      if (voice['name'] == name && voice['locale'] == locale) {
        return voice;
      }
    }
    return null;
  }

  bool _voiceMatchesLanguage(Map<String, String>? voice, String language) {
    if (voice == null) return false;
    final locale = voice['locale'] ?? '';
    final languagePrefix = language.split('-').first;
    return locale == language ||
        locale.startsWith('$languagePrefix-') ||
        locale.startsWith('${languagePrefix}_');
  }

  Future<void> _applyTtsVoice({
    required String language,
    required Map<String, String>? voice,
  }) async {
    if (!_ttsEnabled) return;
    if (_voiceMatchesLanguage(voice, language)) {
      await _flutterTts.setVoice(voice!);
    } else {
      await _flutterTts.setLanguage(language);
    }
  }

  void _changeElevenLabs(bool enabled) {
    setState(() => _useElevenLabs = enabled && _elevenLabsConfigured);
    saveTTSSettingsLocally();
  }

  Future<void> _loadElevenLabsUsage({bool showError = true}) async {
    if (_loadingElevenLabsUsage || _elevenLabsApiKey.trim().isEmpty) return;
    if (mounted) setState(() => _loadingElevenLabsUsage = true);
    try {
      final usage = await _elevenLabs.fetchSubscriptionUsage(_elevenLabsApiKey);
      if (!mounted) return;
      setState(() => _elevenLabsUsage = usage);
    } catch (error) {
      if (showError) _reportElevenLabsError(error);
    } finally {
      if (mounted) setState(() => _loadingElevenLabsUsage = false);
    }
  }

  String get _elevenLabsUsageText {
    final usage = _elevenLabsUsage;
    if (usage == null) return '할당량 정보를 불러오지 않았습니다.';
    final number = NumberFormat.decimalPattern();
    final reset = usage.resetsAt == null
        ? ''
        : ' · 초기화 ${DateFormat('MM/dd HH:mm').format(usage.resetsAt!)}';
    final tier = usage.tier.isEmpty ? '' : '${usage.tier} · ';
    return '$tier남음 ${number.format(usage.remaining)} / '
        '${number.format(usage.limit)}$reset';
  }

  void _toggleShuffle(bool enabled) {
    if (_isPlaying) _pauseTTS();
    setState(() {
      _shuffleEnabled = enabled;
      if (enabled) {
        _cards.shuffle();
        _shuffledOrder = _cards.map(_progressCardId).toList();
        _studyOrder = null;
        _currentIndex = 0;
        _showMeaning = false;
        _routinePosition = null;
        _routineHadAudioError = false;
        _studyTracker?.resetPass();
      }
    });
    if (enabled) _saveProgress(_currentIndex);
    saveTTSSettingsLocally();
  }

  void _setTimer(int minutes) {
    setState(() {
      _timerMinutes = minutes;
      if (_isPlaying || _isPaused) {
        _playbackGeneration += 1;
        _isPlaying = false;
        _isPaused = false;
        _previewStepIndex = null;
        unawaited(_pauseStudyRecord());
        if (_ttsEnabled) {
          _flutterTts.stop();
          ttsBackgroundHandler?.stopPlayback();
        }
        _stopCountdown();
        _remainingTime = null;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("타이머가 변경되어 재생이 중단되었습니다. 다시 재생해주세요.")),
        );
      }
    });
    _syncScreenAwake();
    saveTTSSettingsLocally();
  }

  void _changeFrontLanguage(String lang) {
    setState(() {
      _frontLanguage = lang;
      if (!_voiceMatchesLanguage(_frontVoice, lang)) {
        _frontVoice = null;
      }
    });
    saveTTSSettingsLocally();
  }

  void _changeBackLanguage(String lang) {
    setState(() {
      _backLanguage = lang;
      if (!_voiceMatchesLanguage(_backVoice, lang)) {
        _backVoice = null;
      }
    });
    saveTTSSettingsLocally();
  }

  void _changeFrontVoice(Map<String, String>? voice) {
    setState(() => _frontVoice = voice);
    saveTTSSettingsLocally();
  }

  void _changeBackVoice(Map<String, String>? voice) {
    setState(() => _backVoice = voice);
    saveTTSSettingsLocally();
  }

  Future<void> _jumpToCard(int index) async {
    final target = index.clamp(0, _cards.length - 1);
    if (target == _currentIndex) return;
    final previewing = _previewStepIndex != null;
    final restartPlayback = _isPlaying && !previewing;
    final generation = ++_playbackGeneration;
    _isPlaying = false;
    _syncScreenAwake();
    _previewStepIndex = null;
    _routinePosition = null;
    _routineHadAudioError = false;
    _studyTracker?.resetPass();
    unawaited(_pauseStudyRecord());
    await _pendingPlaybackStop;
    if (!mounted || generation != _playbackGeneration) return;
    await _flutterTts.stop();
    if (previewing) {
      await ttsBackgroundHandler?.stopPlayback();
    } else {
      await ttsBackgroundHandler?.interrupt();
    }
    if (!mounted || generation != _playbackGeneration) return;
    setState(() {
      _currentIndex = target;
      _showMeaning = false;
    });
    _saveProgress(target);
    if (restartPlayback) {
      _startTTS(preserveRemainingTime: true);
    }
  }

  void _goToPreviousCard() {
    final target = _currentIndex > 0
        ? _currentIndex - 1
        : (_repeatEnabled ? _cards.length - 1 : _currentIndex);
    _jumpToCard(target);
  }

  void _goToNextCard() {
    final target = _currentIndex < _cards.length - 1
        ? _currentIndex + 1
        : (_repeatEnabled ? 0 : _currentIndex);
    _jumpToCard(target);
  }

  Widget _playbackBar({required bool enabled, VoidCallback? onEditCard}) {
    final remaining = _remainingTime;
    final seconds =
        remaining?.inSeconds.remainder(60).toString().padLeft(2, '0');
    return SafeArea(
      top: false,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: _isPlaying ? '일시정지' : '재생',
            icon: Icon(_isPlaying ? Icons.pause_circle : Icons.play_circle),
            iconSize: 30,
            color: Theme.of(context).colorScheme.primary,
            onPressed: enabled ? _toggleTTS : null,
          ),
          IconButton(
            tooltip: '이전 카드',
            icon: const Icon(Icons.chevron_left),
            onPressed: enabled && _currentIndex > 0 ? _goToPreviousCard : null,
          ),
          TextButton(
            onPressed: enabled && _cards.length > 1 ? _chooseCard : null,
            child: Text('${_currentIndex + 1} / ${_cards.length}'),
          ),
          if (onEditCard != null)
            Visibility(
              visible: enabled && !_showMeaning,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: IconButton(
                tooltip: '구간 편집',
                onPressed: onEditCard,
                icon: const Icon(Icons.edit_outlined, size: 19),
              ),
            ),
          IconButton(
            tooltip: '다음 카드',
            icon: const Icon(Icons.chevron_right),
            onPressed: enabled && _currentIndex + 1 < _cards.length
                ? _goToNextCard
                : null,
          ),
          if (remaining != null && _isPlaying && _previewStepIndex == null)
            Text('${remaining.inMinutes}:$seconds'),
        ],
      ),
    );
  }

  Widget _chunkEditBar(String sentence, int boundaryCount) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_draftBoundaries == null && boundaryCount == 0
                  ? '자동 분할 경계가 없어요. 단어를 길게 눌러 나누세요.'
                  : '단어를 길게 눌러 나누고, /를 눌러 지우세요.'),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _draftBoundaries == null
                        ? null
                        : () => setState(() => _draftBoundaries = null),
                    child: const Text('자동 분할로 되돌리기'),
                  ),
                  TextButton(
                    onPressed: () => _finishChunkEdit(sentence),
                    child: const Text('완료'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

  Future<void> _chooseCard() async {
    var target = _currentIndex;
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('카드 이동 · ${target + 1} / ${_cards.length}'),
                Slider(
                  value: target.toDouble(),
                  max: (_cards.length - 1).toDouble(),
                  divisions: _cards.length - 1,
                  onChanged: (value) => refresh(() => target = value.round()),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(target),
                  child: const Text('이동'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && chosen != null) await _jumpToCard(chosen);
  }

  void _toggleTTS() {
    if (!_ttsEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("macOS에서는 현재 음성 재생을 비활성화했습니다.")),
      );
      return;
    }
    if (_isPlaying) {
      _pauseTTS();
    } else {
      _startTTS(preserveRemainingTime: _isPaused);
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_remainingTime == null ||
          _remainingTime! <= const Duration(seconds: 1)) {
        timer.cancel();
        _pauseTTS();
        setState(() {
          _isPlaying = false;
          _isPaused = false;
          _remainingTime = null;
        });
      } else {
        setState(() {
          _remainingTime = _remainingTime! - const Duration(seconds: 1);
        });
      }
    });
  }

  void _stopCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
  }

  static double _legacyCloudSpeed(double rate) {
    final normalized = ((rate - 0.3) / 0.7).clamp(0.0, 1.0);
    return 0.7 + (normalized * 0.3);
  }

  static final _legacyCloudSpeeds = _findLegacyCloudSpeeds();

  static Set<double> _findLegacyCloudSpeeds() {
    // Match the exact doubles produced by the old +/- 0.1 speed controls.
    final rates = [0.5];
    final seen = {0.5};
    for (var i = 0; i < rates.length; i++) {
      for (final delta in [-0.1, 0.1]) {
        final next = (rates[i] + delta).clamp(0.3, 1.0).toDouble();
        if (seen.add(next)) rates.add(next);
      }
    }
    return rates.map(_legacyCloudSpeed).toSet();
  }

  bool _isCurrentPlayback(int generation) =>
      mounted && generation == _playbackGeneration && _isPlaying && !_isPaused;

  Future<GeneratedTtsAudio?> _loadCardAudio({
    required int index,
    required int generation,
    required bool front,
    required String text,
    bool prepareSegments = false,
  }) async {
    final voiceId = front ? _elevenLabsFrontVoiceId : _elevenLabsBackVoiceId;
    if (!_isCurrentPlayback(generation) ||
        !_useElevenLabs ||
        ttsBackgroundHandler == null ||
        voiceId.trim().isEmpty ||
        (!_advancedReading.cacheOnly && _elevenLabsApiKey.trim().isEmpty) ||
        (!front && !_advancedReading.cloudMeaning)) {
      return null;
    }
    final language = front ? _frontLanguage : _backLanguage;
    final card = _cards[index];
    try {
      final generated = await _elevenLabs.sentenceAudio(
        apiKey: _elevenLabsApiKey,
        voiceId: voiceId,
        modelId: _elevenLabsModelId,
        text: text,
        languageCode: language.split('-').first,
        cacheOnly: _advancedReading.cacheOnly,
        prepareSegments: prepareSegments,
        legacySpeeds: {
          _legacyCloudSpeed(_legacyDeviceRate),
          ..._legacyCloudSpeeds
        },
      );
      if (generated == null || !_isCurrentPlayback(generation)) return null;
      final termId = card['termId']?.toString() ?? 'shared';
      final pathKey = front ? 'audioFrontPath' : 'audioBackPath';
      final absolutePathKey =
          front ? 'audioFrontAbsolutePath' : 'audioBackAbsolutePath';
      if (termId != 'shared' && card[pathKey] != generated.relativePath) {
        try {
          await _flashcardRepository.updateCardAudioPath(
            termId: termId,
            front: front,
            relativePath: generated.relativePath,
          );
        } catch (error) {
          debugPrint('Failed to save flashcard audio path: $error');
        }
      }
      card[pathKey] = generated.relativePath;
      card[absolutePathKey] = generated.absolutePath;
      return generated;
    } catch (error) {
      if (_isCurrentPlayback(generation)) _reportElevenLabsError(error);
      return null;
    }
  }

  Future<bool> _speakPiece({
    required ReadingPiece piece,
    required int sentenceLength,
    required int generation,
    required bool front,
    required double speed,
    required GeneratedTtsAudio? audio,
  }) async {
    if (!_isCurrentPlayback(generation)) return false;
    final whole = piece.start == 0 && piece.end == sentenceLength;
    final range =
        whole ? null : audio?.alignment?.segmentRange(piece.start, piece.end);
    final handler = ttsBackgroundHandler;
    if (handler != null && audio != null && (whole || range != null)) {
      try {
        final completed = await _duringStudy(() => handler.playLocalFile(
              path: audio.absolutePath,
              title: piece.text,
              range: range,
              startOffset: Duration(milliseconds: _elevenLabsStartOffsetMs),
              speed: speed / audio.synthesisSpeed,
            ));
        if (completed) _lastElevenLabsError = null;
        return completed;
      } catch (error) {
        if (!_isCurrentPlayback(generation)) return false;
        await handler.interrupt();
        _reportElevenLabsError(error);
      }
    }

    if (!_isCurrentPlayback(generation)) return false;
    await handler?.configureSpeechSession();
    if (!_isCurrentPlayback(generation)) return false;
    await _applyTtsVoice(
      language: front ? _frontLanguage : _backLanguage,
      voice: front ? _frontVoice : _backVoice,
    );
    if (!_isCurrentPlayback(generation)) return false;
    await _flutterTts.setSpeechRate(speed * 0.5);
    if (!_isCurrentPlayback(generation)) return false;
    final result = await _duringStudy(() => _flutterTts.speak(piece.text));
    return result != 0 && result != false;
  }

  void _reportElevenLabsError(Object error) {
    var message = 'ElevenLabs 재생 실패: 기본 음성으로 재생합니다.';
    if (error is ElevenLabsTtsException) {
      if (error.statusCode == 401) {
        message = 'ElevenLabs API Key를 확인하세요. 기본 음성으로 재생합니다.';
      } else if (error.statusCode == 429) {
        message = 'ElevenLabs 무료 사용량이 부족해 기본 음성으로 재생합니다.';
      }
    }
    if (_lastElevenLabsError == message) return;
    _lastElevenLabsError = message;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  Future<bool> _waitForTransition(
    int generation,
    double seconds, {
    bool track = true,
  }) async {
    if (!_isCurrentPlayback(generation)) return false;
    if (seconds == 0) return true;
    final total = Duration(milliseconds: (seconds * 1000).round());
    final handler = ttsBackgroundHandler;
    Future<bool> wait() => handler == null
        ? Future<bool>.delayed(total, () => true)
        : handler.playSilentInterval(total);
    final completed = await (track ? _duringStudy(wait) : wait());

    return completed && _isCurrentPlayback(generation);
  }

  Future<void> _playCard(int index, int generation) async {
    if (!mounted) return;
    if (generation != _playbackGeneration) return;
    if (index < 0 || index >= _cards.length) return;
    if (_routinePosition?.card != index) {
      _routinePosition = (card: index, step: 0, repeat: 0, piece: 0);
      _routineHadAudioError = false;
    }
    if (mounted) setState(() => _currentIndex = index);
    if (_routinePosition!.step < _advancedReading.steps.length) {
      _saveProgress(index);
    }

    try {
      await _readCard(index, generation);
    } catch (error) {
      debugPrint('Flashcard playback failed: $error');
      if (_isCurrentPlayback(generation)) _studyTracker?.resetPass();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (!_isCurrentPlayback(generation)) return;

    if (_routinePosition?.step != _advancedReading.steps.length) _playCount++;
    _routinePosition = null;
    _saveProgress((index + 1) % _cards.length);

    if (_currentIndex == _cards.length - 1) {
      await _givePoints();
    }
  }

  List<int> _readingStepIndicesForCard(Map<String, dynamic> card) {
    final hasFront = (card['text'] as String? ?? '').trim().isNotEmpty;
    final hasBack = (card['meaning'] as String? ?? '').trim().isNotEmpty;
    return [
      for (final (index, step) in _advancedReading.steps.indexed)
        if (step.kind == FlashcardReadingKind.meaning ? hasBack : hasFront)
          index,
    ];
  }

  Future<void> _playStepPreview(
      FlashcardReadingStep step, int stepIndex) async {
    final generation = ++_playbackGeneration;
    final cardIndex = _currentIndex;
    _stopCountdown();
    unawaited(_pauseStudyRecord());
    setState(() {
      _previewStepIndex = stepIndex;
      _activeRoutineStepIndex = null;
      _isPlaying = true;
      _isPaused = false;
    });
    _syncScreenAwake();
    try {
      await _pendingPlaybackStop;
      if (!_isCurrentPlayback(generation)) return;
      await _flutterTts.stop();
      if (!_isCurrentPlayback(generation)) return;
      await ttsBackgroundHandler?.interrupt();
      if (!_isCurrentPlayback(generation)) return;
      await _readCard(cardIndex, generation, previewStep: step);
    } catch (error) {
      debugPrint('Flashcard step preview failed: $error');
    } finally {
      if (_isCurrentPlayback(generation)) {
        setState(() {
          _previewStepIndex = null;
          _isPlaying = false;
          _isPaused = _routinePosition != null;
        });
        _syncScreenAwake();
        await (_pendingPlaybackStop = _stopPlaybackAudio());
      }
    }
  }

  Future<void> _readCard(
    int index,
    int generation, {
    FlashcardReadingStep? previewStep,
  }) async {
    final advanced = _advancedReading;
    final card = _cards[index];
    final frontText = (card['text'] as String? ?? '').trim();
    final backText = (card['meaning'] as String? ?? '').trim();
    final cardKey = _cardSplitKey(card, frontText);
    final activeIndices =
        previewStep == null ? _readingStepIndicesForCard(card) : const <int>[];
    final activeSteps = previewStep == null
        ? [for (final index in activeIndices) advanced.steps[index]]
        : [previewStep];
    final resume = previewStep == null ? _routinePosition : null;
    final audioBySide = <bool, GeneratedTtsAudio?>{};
    var attemptedSegmentPreparation = false;
    if (activeSteps.isEmpty) {
      if (previewStep == null) _studyTracker?.resetPass();
      await _waitForTransition(generation, 0.5, track: false);
      return;
    }
    for (var i = 0; i < activeSteps.length; i++) {
      if (!_isCurrentPlayback(generation)) return;
      final stepIndex = previewStep == null ? activeIndices[i] : 0;
      if (resume != null && stepIndex < resume.step) continue;
      final step = activeSteps[i];
      final front = step.kind != FlashcardReadingKind.meaning;
      final text = front ? frontText : backText;
      final pieces = step.pieces(
        text,
        boundaryOffsets:
            front ? advanced.manualBoundaries(cardKey, text) : null,
      );
      final isResumingStep = resume != null && stepIndex == resume.step;
      final firstRepeat = isResumingStep ? resume.repeat : 0;
      final firstPiece = isResumingStep ? resume.piece : 0;
      if (previewStep == null) {
        _routinePosition = (
          card: index,
          step: stepIndex,
          repeat: firstRepeat,
          piece: firstPiece
        );
      }
      setState(() {
        _showMeaning = !front;
        if (previewStep == null) _activeRoutineStepIndex = stepIndex;
      });
      GeneratedTtsAudio? audio;
      if (!step.deviceVoice) {
        audio = audioBySide[front];
        final prepareSegments = front &&
            pieces.length > 1 &&
            advanced.autoPrepareSegments &&
            !advanced.cacheOnly &&
            !attemptedSegmentPreparation;
        if (!audioBySide.containsKey(front) ||
            (prepareSegments && audio != null && audio.alignment == null)) {
          attemptedSegmentPreparation |= prepareSegments;
          audio = await _loadCardAudio(
                index: index,
                generation: generation,
                front: front,
                text: text,
                prepareSegments: prepareSegments,
              ) ??
              audio;
          audioBySide[front] = audio;
        }
      }
      final repeats = previewStep == null ? step.repeat : 1;
      for (var repeat = firstRepeat; repeat < repeats; repeat++) {
        for (var j = repeat == firstRepeat ? firstPiece : 0;
            j < pieces.length;
            j++) {
          if (!_isCurrentPlayback(generation)) return;
          var listened = false;
          try {
            listened = await _speakPiece(
              piece: pieces[j],
              sentenceLength: text.length,
              generation: generation,
              front: front,
              speed: step.speed,
              audio: audio,
            );
          } catch (error) {
            debugPrint('Flashcard playback failed: $error');
          }
          if (!_isCurrentPlayback(generation)) return;
          final hasNextPiece = j + 1 < pieces.length;
          if (previewStep == null) {
            _routineHadAudioError |= !listened;
            // Keep the current piece until it finishes. Pausing in a gap
            // should resume at the next piece rather than replay finished audio.
            _routinePosition = hasNextPiece
                ? (card: index, step: stepIndex, repeat: repeat, piece: j + 1)
                : repeat + 1 < repeats
                    ? (
                        card: index,
                        step: stepIndex,
                        repeat: repeat + 1,
                        piece: 0
                      )
                    : (
                        card: index,
                        step: i + 1 < activeIndices.length
                            ? activeIndices[i + 1]
                            : advanced.steps.length,
                        repeat: 0,
                        piece: 0,
                      );
            if (_routinePosition!.step < advanced.steps.length) {
              _saveProgress(index);
            }
          }
          if (hasNextPiece &&
              !await _waitForTransition(generation, step.effectivePieceGap)) {
            return;
          }
        }
        if (repeat + 1 < repeats &&
            !await _waitForTransition(generation, step.repeatGap)) {
          return;
        }
      }
      if (previewStep != null) return;
      if (!_isCurrentPlayback(generation)) return;
      setState(() => _activeRoutineStepIndex = null);
      final lastStep = i + 1 == activeSteps.length;
      if (lastStep) {
        _playCount++;
        final tracker = _studyTracker;
        if (tracker != null) {
          final completed =
              tracker.finishCard(index, listened: !_routineHadAudioError);
          unawaited(tracker.flush());
          if (completed && !_announcedCompletion && mounted) {
            _announcedCompletion = true;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('플래시카드 세트 1회 완주')),
            );
          }
        }
        _saveProgress((index + 1) % _cards.length);
      }
      final gap = lastStep ? advanced.cardGap : step.afterGap;
      if (!await _waitForTransition(generation, gap)) return;
    }
  }

  Future<void> _givePoints() async {
    final count = _playCount;
    if (count == 0) return;
    _playCount = 0;
    try {
      await _studyRepository.addPointLog(
        type: '플래시카드 학습',
        amount: count,
        description: '플래시카드 $count장 학습',
      );
    } catch (_) {
      _playCount += count;
      rethrow;
    }
  }
}

class _ReadingStepChips extends StatefulWidget {
  const _ReadingStepChips({
    required this.steps,
    required this.activeIndex,
    required this.onPressed,
    required this.canPlay,
    required this.onLongPress,
    required this.onAdd,
    this.onReorder,
  });

  final List<FlashcardReadingStep> steps;
  final int? activeIndex;
  final ValueChanged<int> onPressed;
  final bool Function(FlashcardReadingStep) canPlay;
  final ValueChanged<int> onLongPress;
  final VoidCallback onAdd;
  final VoidCallback? onReorder;

  @override
  State<_ReadingStepChips> createState() => _ReadingStepChipsState();
}

class _ReadingStepChipsState extends State<_ReadingStepChips> {
  final _chipKeys = <GlobalKey>[];

  @override
  void initState() {
    super.initState();
    _revealActiveChip();
  }

  @override
  void didUpdateWidget(covariant _ReadingStepChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeIndex != widget.activeIndex) _revealActiveChip();
  }

  void _revealActiveChip() {
    final index = widget.activeIndex;
    if (index == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.activeIndex != index ||
          index >= _chipKeys.length) {
        return;
      }
      final target = _chipKeys[index].currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignment: 0.5,
          duration: const Duration(milliseconds: 180),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    while (_chipKeys.length < widget.steps.length) {
      _chipKeys.add(GlobalKey());
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < widget.steps.length; i++)
              Padding(
                key: _chipKeys[i],
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: _chip(context, i),
              ),
            IconButton(
              tooltip: '읽기 단계 추가',
              icon: const Icon(Icons.add, size: 19),
              onPressed: widget.onAdd,
            ),
            if (widget.onReorder != null)
              IconButton(
                tooltip: '재생 순서 변경',
                onPressed: widget.onReorder,
                icon: const Icon(Icons.swap_horiz),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chip(BuildContext context, int index) {
    final step = widget.steps[index];
    final kind = step.kind;
    final active = widget.activeIndex == index;
    return Tooltip(
      message: '${index + 1}단계 · ${kind.label} 1회 재생',
      triggerMode: TooltipTriggerMode.manual,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: () => widget.onLongPress(index),
        child: Semantics(
          selected: active,
          child: ActionChip(
            avatar: active
                ? const Icon(Icons.volume_up, size: 15, color: Colors.black87)
                : null,
            backgroundColor: active ? Colors.amber.shade300 : null,
            labelStyle: active ? const TextStyle(color: Colors.black87) : null,
            label: Text(kind.shortLabel),
            onPressed:
                widget.canPlay(step) ? () => widget.onPressed(index) : null,
          ),
        ),
      ),
    );
  }
}

class _ReadingStepReorderBar extends StatelessWidget {
  const _ReadingStepReorderBar({
    required this.steps,
    required this.order,
    required this.onReorder,
    required this.onDone,
  });

  final List<FlashcardReadingStep> steps;
  final List<int> order;
  final ReorderCallback onReorder;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 48,
        child: Row(
          children: [
            Expanded(
              child: ReorderableListView.builder(
                scrollDirection: Axis.horizontal,
                buildDefaultDragHandles: false,
                itemCount: order.length,
                onReorderItem: onReorder,
                itemBuilder: (context, index) {
                  final id = order[index];
                  final kind = steps[id].kind;
                  return Padding(
                    key: ValueKey(id),
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ReorderableDelayedDragStartListener(
                      index: index,
                      child: Center(
                        child: Chip(
                          avatar: const Icon(Icons.drag_indicator, size: 17),
                          label: Text(kind.shortLabel),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            IconButton(
              tooltip: '재생 순서 저장',
              onPressed: onDone,
              icon: const Icon(Icons.check),
            ),
          ],
        ),
      );
}

class _FlashcardContent extends StatelessWidget {
  final String text;
  final String imageUrl;
  final bool hasImage;
  final bool isLandscape;
  final bool isTablet;
  final double maxFontSize;
  final List<int> boundaries;
  final ValueChanged<int>? onWordHeld;
  final ValueChanged<int>? onBoundaryRemoved;

  const _FlashcardContent({
    required this.text,
    required this.imageUrl,
    required this.hasImage,
    required this.isLandscape,
    required this.isTablet,
    required this.maxFontSize,
    required this.boundaries,
    this.onWordHeld,
    this.onBoundaryRemoved,
  });

  @override
  Widget build(BuildContext context) {
    final textPane = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: _ResponsiveCardText(
        text: text,
        maxFontSize: maxFontSize,
        minFontSize: isLandscape ? 22 : 24,
        boundaries: boundaries,
        onWordHeld: onWordHeld,
        onBoundaryRemoved: onBoundaryRemoved,
      ),
    );

    if (!hasImage) {
      return Center(child: textPane);
    }

    final imagePane = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isLandscape ? 36 : 20,
        vertical: 12,
      ),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: imageUrl.startsWith('http')
              ? CachedNetworkImage(
                  imageUrl: imageUrl,
                  fit: BoxFit.contain,
                  placeholder: (ctx, _) =>
                      const Center(child: CircularProgressIndicator()),
                  errorWidget: (ctx, _, __) =>
                      const Icon(Icons.broken_image, size: 48),
                )
              : Image.file(
                  File(imageUrl),
                  fit: BoxFit.contain,
                  errorBuilder: (ctx, _, __) =>
                      const Icon(Icons.broken_image, size: 48),
                ),
        ),
      ),
    );

    if (isLandscape) {
      return Row(
        children: [
          Expanded(flex: isTablet ? 5 : 4, child: imagePane),
          Expanded(flex: isTablet ? 4 : 5, child: textPane),
        ],
      );
    }

    return Column(
      children: [
        Expanded(flex: 3, child: imagePane),
        Expanded(flex: 6, child: textPane),
      ],
    );
  }
}

class _ResponsiveCardText extends StatefulWidget {
  final String text;
  final double maxFontSize;
  final double minFontSize;
  final List<int> boundaries;
  final ValueChanged<int>? onWordHeld;
  final ValueChanged<int>? onBoundaryRemoved;

  const _ResponsiveCardText({
    required this.text,
    required this.maxFontSize,
    required this.minFontSize,
    required this.boundaries,
    this.onWordHeld,
    this.onBoundaryRemoved,
  });

  @override
  State<_ResponsiveCardText> createState() => _ResponsiveCardTextState();
}

class _ResponsiveCardTextState extends State<_ResponsiveCardText> {
  final _wordGestures = <int, LongPressGestureRecognizer>{};
  final _boundaryGestures = <int, TapGestureRecognizer>{};

  void _clearGestures() {
    for (final gesture in [
      ..._wordGestures.values,
      ..._boundaryGestures.values
    ]) {
      gesture.dispose();
    }
    _wordGestures.clear();
    _boundaryGestures.clear();
  }

  @override
  void didUpdateWidget(covariant _ResponsiveCardText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _clearGestures();
  }

  @override
  void dispose() {
    _clearGestures();
    super.dispose();
  }

  List<InlineSpan> _spans(Color boundaryColor) {
    final text = widget.text;
    if (widget.onWordHeld == null && widget.boundaries.isEmpty) {
      return [TextSpan(text: text)];
    }
    final spans = <InlineSpan>[];
    var end = 0;
    final boundaries = widget.boundaries.toSet();
    for (final word in RegExp(r'\S+').allMatches(text)) {
      if (word.start > end)
        spans.add(TextSpan(text: text.substring(end, word.start)));
      final offset = word.end;
      final gesture = widget.onWordHeld == null
          ? null
          : (_wordGestures.putIfAbsent(offset, LongPressGestureRecognizer.new)
            ..onLongPress = () => widget.onWordHeld?.call(offset));
      spans.add(TextSpan(text: word.group(0), recognizer: gesture));
      if (boundaries.contains(offset)) {
        final tap = widget.onBoundaryRemoved == null
            ? null
            : (_boundaryGestures.putIfAbsent(offset, TapGestureRecognizer.new)
              ..onTap = () => widget.onBoundaryRemoved?.call(offset));
        spans.add(TextSpan(
          text: ' /',
          semanticsLabel: tap == null ? '구간 경계' : '구간 경계 삭제',
          style: TextStyle(color: boundaryColor, fontWeight: FontWeight.bold),
          recognizer: tap,
        ));
      }
      end = offset;
    }
    if (end < text.length) spans.add(TextSpan(text: text.substring(end)));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final spans = _spans(Theme.of(context).colorScheme.primary);
    final style = DefaultTextStyle.of(context).style.copyWith(height: 1.18);

    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          textAlign: TextAlign.center,
          textDirection: textDirection,
          textScaler: textScaler,
        );
        bool fits(double size) {
          painter.text = TextSpan(
            children: spans,
            style: style.copyWith(fontSize: size),
          );
          painter.layout(maxWidth: constraints.maxWidth);
          return painter.height <= constraints.maxHeight;
        }

        var low = widget.minFontSize;
        var high = widget.maxFontSize;
        final fitsAtMinimum = fits(low);
        if (fitsAtMinimum) {
          for (var i = 0; i < 10; i++) {
            final mid = (low + high) / 2;
            if (fits(mid)) {
              low = mid;
            } else {
              high = mid;
            }
          }
        }
        painter.dispose();
        final content = Text.rich(
          TextSpan(children: spans),
          textAlign: TextAlign.center,
          style: style.copyWith(fontSize: low),
        );

        if (fitsAtMinimum) {
          return Center(child: content);
        }

        return Center(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: content,
          ),
        );
      },
    );
  }
}
