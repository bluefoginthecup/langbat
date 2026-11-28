import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:langarden_common/widgets/tts_controls.dart';
import 'package:langbat/features/photo_flashcards/data/eleven_labs_tts_service.dart';
import 'package:langbat/services/audio_handler.dart';
import 'package:langbat/services/point_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:langbat/src/repos/flashcard_repository.dart';

import 'flashcard_reading.dart';
import 'flashcard_reading_settings_screen.dart';

class FlashcardStudyScreen extends StatefulWidget {
  final List<Map<String, dynamic>> flashcards;

  const FlashcardStudyScreen({
    super.key,
    required this.flashcards,
    this.elevenLabs = const ElevenLabsTtsService(),
  });

  final ElevenLabsTtsService elevenLabs;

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
  String _readingMode = "앞뒤";
  int _repeatCount = 1;
  int _timerMinutes = 0;
  bool _isPlaying = false;
  bool _isPaused = false;
  int _playbackGeneration = 0;
  bool _resumeAfterSlider = false;
  final FlutterTts _flutterTts = FlutterTts();
  ElevenLabsTtsService get _elevenLabs => widget.elevenLabs;
  final FlashcardRepository _flashcardRepository = FlashcardRepository();
  bool get _ttsEnabled => true;
  String _frontLanguage = "es-ES";
  String _backLanguage = "ko-KR";
  List<Map<String, String>> _availableVoices = [];
  Map<String, String>? _frontVoice;
  Map<String, String>? _backVoice;
  double _fontSize = 28.0;
  double _ttsSpeed = 0.5;
  double _cardIntervalSeconds = 0.5;
  bool _useElevenLabs = false;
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

  bool get _elevenLabsConfigured =>
      (_advancedReading.cacheOnly || _elevenLabsApiKey.trim().isNotEmpty) &&
      (_elevenLabsFrontVoiceId.trim().isNotEmpty ||
          (_advancedReading.cloudMeaning &&
              _elevenLabsBackVoiceId.trim().isNotEmpty));

  Timer? _countdownTimer;
  Duration? _remainingTime;

  @override
  void initState() {
    super.initState();
    _cards = List.from(widget.flashcards);
    if (!_ttsEnabled) {
      _initializeTTSSettings();
      return;
    }
    _flutterTts.setSpeechRate(_ttsSpeed);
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
    await loadTTSSettingsLocally();
    if (_elevenLabsApiKey.trim().isNotEmpty) {
      _loadElevenLabsUsage(showError: false);
    }
    await _loadAvailableVoices();
  }

  Future<bool> _onWillPop() async {
    final shouldExit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("학습을 종료할까요?"),
        content: Text(
          _playCount > 0
              ? "지금까지 플래시카드 ${_playCount}장을 학습했어요.\n종료하면 포인트가 저장됩니다."
              : "현재 학습 화면을 닫습니다.",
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
    await _givePoints();
    return true;
  }

  Future<void> _stopPlaybackForExit() async {
    _playbackGeneration += 1;
    _isPlaying = false;
    _isPaused = false;
    _stopCountdown();
    if (_ttsEnabled) {
      await _flutterTts.stop();
      await ttsBackgroundHandler?.stop();
    }
  }

  @override
  void dispose() {
    _playbackGeneration += 1;
    _isPlaying = false;
    _isPaused = false;
    _stopCountdown();
    if (_ttsEnabled) {
      _flutterTts.stop();
      ttsBackgroundHandler?.stop();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_cards.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text("플래시카드 학습")),
        body: const Center(child: Text("학습할 카드가 없습니다.")),
      );
    }

    final currentCard = _cards[_currentIndex];
    final frontText = (currentCard["text"] ?? "") as String; // 스페인어
    final backText = (currentCard["meaning"] ?? "") as String; // 한국어
    final imageUrl = (currentCard["imageUrl"] ?? "") as String; // ✅ 단일 이미지
    final displayText = _showMeaning ? backText : frontText; // 텍스트만 전환
    final size = MediaQuery.of(context).size;
    final isLandscape = size.width > size.height;
    final isTablet = size.shortestSide >= 600;
    final hasImage = imageUrl.isNotEmpty;

    return WillPopScope(
      onWillPop: _onWillPop,
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 48,
          title: const Text("플래시카드 학습"),
          actions: [
            IconButton(
              tooltip: '고급 읽기 설정',
              icon: const Icon(Icons.tune),
              onPressed: _openAdvancedReading,
            ),
            IconButton(
              tooltip: "첫 카드",
              icon: const Icon(Icons.first_page),
              onPressed: _goToFirstCard,
            ),
            IconButton(
              tooltip: "마지막 카드",
              icon: const Icon(Icons.last_page),
              onPressed: _goToLastCard,
            ),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              isLandscape ? 56 : 20,
              12,
              isLandscape ? 56 : 20,
              8,
            ),
            child: GestureDetector(
              onTap: () => setState(() => _showMeaning = !_showMeaning),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _FlashcardContent(
                      text: displayText,
                      imageUrl: imageUrl,
                      hasImage: hasImage,
                      isLandscape: isLandscape,
                      isTablet: isTablet,
                      maxFontSize: _fontSize,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _NavButton(
                      icon: Icons.chevron_left,
                      onPressed: _currentIndex > 0 || _repeatEnabled
                          ? _goToPreviousCard
                          : null,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: _NavButton(
                      icon: Icons.chevron_right,
                      onPressed:
                          _currentIndex < _cards.length - 1 || _repeatEnabled
                              ? _goToNextCard
                              : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: Padding(
          padding: EdgeInsets.zero,
          child: TTSControls(
            onToggleTTS: _toggleTTS,
            onChangeReadingMode: _changeReadingMode,
            onChangeSpeed: _changeSpeed,
            onChangeCardInterval: _changeCardInterval,
            currentTtsSpeed: _ttsSpeed,
            currentCardIntervalSeconds: _cardIntervalSeconds,
            useElevenLabs: _useElevenLabs,
            elevenLabsConfigured: _elevenLabsConfigured,
            onToggleElevenLabs: _changeElevenLabs,
            elevenLabsUsageText: _elevenLabsUsageText,
            onRefreshElevenLabsUsage: _loadElevenLabsUsage,
            currentFontSize: _fontSize,
            onChangeRepeat: _changeRepeat,
            onToggleShuffle: _toggleShuffle,
            onChangeTimer: _setTimer,
            onCardSliderChanged: _onCardSliderChanged,
            onCardSliderChangeEnd: _onCardSliderChangeEnd,
            onChangeFrontLanguage: _changeFrontLanguage,
            onChangeBackLanguage: _changeBackLanguage,
            onFontSizeChanged: _changeFontSize,
            currentCardIndex: _currentIndex,
            totalCards: _cards.length,
            isPlaying: _isPlaying,
            isPaused: _isPaused,
            frontLanguage: _frontLanguage,
            backLanguage: _backLanguage,
            frontVoice: _frontVoice,
            backVoice: _backVoice,
            availableVoices: _availableVoices,
            onChangeFrontVoice: _changeFrontVoice,
            onChangeBackVoice: _changeBackVoice,
            remainingTime: _remainingTime,
          ),
        ),
      ),
    );
  }

  // === 아래 로직은 그대로 ===

  void _startTTS({bool preserveRemainingTime = false}) async {
    if (_cards.isEmpty) return;
    if (!_ttsEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("macOS에서는 현재 음성 재생을 비활성화했습니다.")),
      );
      return;
    }

    final generation = ++_playbackGeneration;
    setState(() {
      _isPlaying = true;
      _isPaused = false;
      if (!preserveRemainingTime) {
        _remainingTime =
            _timerMinutes > 0 ? Duration(minutes: _timerMinutes) : null;
      }
    });

    if (_remainingTime != null) _startCountdown();
    await ttsBackgroundHandler?.beginContinuousSession();

    int index = _currentIndex;
    while (_isPlaying && generation == _playbackGeneration) {
      if (_isPaused) {
        await Future.delayed(const Duration(milliseconds: 200));
        continue;
      }

      if (_remainingTime != null && _remainingTime!.inSeconds <= 0) break;

      await _playCard(index, generation);
      if (generation != _playbackGeneration) return;
      index = (index + 1) % _cards.length;
    }

    if (generation != _playbackGeneration) return;
    await _flutterTts.stop();
    await ttsBackgroundHandler?.stop();
    _stopCountdown();

    if (!mounted) return;
    setState(() {
      _isPlaying = false;
      _isPaused = false;
      _remainingTime = null;
    });
  }

  void _pauseTTS() {
    if (!_isPlaying) return;
    _playbackGeneration += 1;
    setState(() {
      _isPaused = true;
      _isPlaying = false;
    });
    if (_ttsEnabled) {
      _flutterTts.stop();
      ttsBackgroundHandler?.stop();
    }
  }

  void _resumeTTS() {
    if (!_isPaused) return;
    setState(() {
      _isPaused = false;
      _isPlaying = true;
    });
    _startTTS();
  }

  Future<void> saveTTSSettingsLocally() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('readingMode', _readingMode);
    await prefs.setDouble('ttsSpeed', _ttsSpeed);
    await prefs.setDouble('cardIntervalSeconds', _cardIntervalSeconds);
    await prefs.setBool('photoTtsUseElevenLabs', _useElevenLabs);
    await prefs.setInt('repeatCount', _repeatCount);
    await prefs.setBool('shuffleEnabled', _shuffleEnabled);
    await prefs.setInt('timerMinutes', _timerMinutes);
    await prefs.setString('frontLanguage', _frontLanguage);
    await prefs.setString('backLanguage', _backLanguage);
    await prefs.setString('frontVoiceName', _frontVoice?['name'] ?? '');
    await prefs.setString('frontVoiceLocale', _frontVoice?['locale'] ?? '');
    await prefs.setString('backVoiceName', _backVoice?['name'] ?? '');
    await prefs.setString('backVoiceLocale', _backVoice?['locale'] ?? '');
    await prefs.setDouble('fontSize', _fontSize);
  }

  Future<void> loadTTSSettingsLocally() async {
    final prefs = await SharedPreferences.getInstance();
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

    setState(() {
      _readingMode = prefs.getString('readingMode') ?? _readingMode;
      _repeatCount = prefs.getInt('repeatCount') ?? _repeatCount;
      _shuffleEnabled = prefs.getBool('shuffleEnabled') ?? _shuffleEnabled;
      _timerMinutes = prefs.getInt('timerMinutes') ?? _timerMinutes;
      _frontLanguage = prefs.getString('frontLanguage') ?? _frontLanguage;
      _backLanguage = prefs.getString('backLanguage') ?? _backLanguage;
      _fontSize = prefs.getDouble('fontSize') ?? _fontSize;
      _ttsSpeed = prefs.getDouble('ttsSpeed') ?? _ttsSpeed;
      _cardIntervalSeconds =
          (prefs.getDouble('cardIntervalSeconds') ?? _cardIntervalSeconds)
              .clamp(0.5, 10.0)
              .toDouble();
      _useElevenLabs = prefs.getBool('photoTtsUseElevenLabs') ?? _useElevenLabs;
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
    });

    if (_ttsEnabled) {
      _flutterTts.setSpeechRate(_ttsSpeed);
    }
  }

  Future<void> _openAdvancedReading() async {
    if (_isPlaying) _pauseTTS();
    final sentence = (_cards[_currentIndex]['text'] as String? ?? '').trim();
    var settings = _advancedReading;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => FlashcardReadingSettingsScreen(
          settings: _advancedReading,
          sentence: sentence,
          hasCloudMeaningVoice: _elevenLabsBackVoiceId.trim().isNotEmpty,
          onClose: (updated) => settings = updated,
          onPrepareSegments: _useElevenLabs &&
                  _elevenLabsApiKey.trim().isNotEmpty &&
                  _elevenLabsFrontVoiceId.trim().isNotEmpty
              ? () async {
                  final audio = await _elevenLabs.sentenceAudio(
                    apiKey: _elevenLabsApiKey,
                    voiceId: _elevenLabsFrontVoiceId,
                    modelId: _elevenLabsModelId,
                    text: sentence,
                    languageCode: _frontLanguage.split('-').first,
                    cacheOnly: false,
                    legacySpeeds: {
                      _legacyCloudSpeed(_ttsSpeed),
                      ..._legacyCloudSpeeds,
                    },
                    prepareSegments: true,
                  );
                  return audio?.alignment != null;
                }
              : null,
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _advancedReading = settings);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_advancedReadingKey, jsonEncode(settings.toJson()));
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

      final prefs = await SharedPreferences.getInstance();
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

  void _changeReadingMode(String mode) {
    setState(() => _readingMode = mode);
    saveTTSSettingsLocally();
  }

  void _changeSpeed(double speed) {
    setState(() => _ttsSpeed = speed);
    if (_ttsEnabled) {
      _flutterTts.setSpeechRate(speed);
    }
    saveTTSSettingsLocally();
  }

  void _changeCardInterval(double seconds) {
    setState(
      () => _cardIntervalSeconds = seconds.clamp(0.5, 10.0).toDouble(),
    );
    saveTTSSettingsLocally();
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

  void _changeRepeat(int count) {
    setState(() => _repeatCount = count);
    saveTTSSettingsLocally();
  }

  void _toggleShuffle(bool enabled) {
    setState(() {
      _shuffleEnabled = enabled;
      if (enabled) {
        _cards.shuffle();
        _currentIndex = 0;
      }
    });
    saveTTSSettingsLocally();
  }

  void _setTimer(int minutes) {
    setState(() {
      _timerMinutes = minutes;
      if (_isPlaying || _isPaused) {
        _playbackGeneration += 1;
        _isPlaying = false;
        _isPaused = false;
        if (_ttsEnabled) {
          _flutterTts.stop();
          ttsBackgroundHandler?.stop();
        }
        _stopCountdown();
        _remainingTime = null;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("타이머가 변경되어 재생이 중단되었습니다. 다시 재생해주세요.")),
        );
      }
    });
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

  void _changeFontSize(double newSize) {
    setState(() => _fontSize = newSize);
    saveTTSSettingsLocally();
  }

  void _onCardSliderChanged(int index) {
    if (_isPlaying) {
      _resumeAfterSlider = true;
      _playbackGeneration += 1;
      _isPlaying = false;
      _flutterTts.stop();
      ttsBackgroundHandler?.interrupt();
    }
    setState(() {
      _currentIndex = index;
      _showMeaning = false;
    });
  }

  void _onCardSliderChangeEnd(int index) async {
    _onCardSliderChanged(index);
    await _flutterTts.stop();
    await ttsBackgroundHandler?.interrupt();
    if (!mounted || !_resumeAfterSlider) return;
    _resumeAfterSlider = false;
    _startTTS(preserveRemainingTime: true);
  }

  Future<void> _jumpToCard(int index) async {
    final target = index.clamp(0, _cards.length - 1);
    final restartPlayback = _isPlaying;
    _resumeAfterSlider = false;
    _playbackGeneration += 1;
    _isPlaying = false;
    await _flutterTts.stop();
    await ttsBackgroundHandler?.interrupt();
    if (!mounted) return;
    setState(() {
      _currentIndex = target;
      _showMeaning = false;
    });
    if (restartPlayback) {
      _startTTS(preserveRemainingTime: true);
    }
  }

  void _goToFirstCard() => _jumpToCard(0);

  void _goToLastCard() => _jumpToCard(_cards.length - 1);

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

  void _toggleTTS() {
    if (!_ttsEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("macOS에서는 현재 음성 재생을 비활성화했습니다.")),
      );
      return;
    }
    if (_isPlaying) {
      _pauseTTS();
    } else if (_isPaused) {
      _resumeTTS();
    } else {
      _startTTS();
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_remainingTime == null || _remainingTime!.inSeconds <= 0) {
        timer.cancel();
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
        legacySpeeds: {_legacyCloudSpeed(_ttsSpeed), ..._legacyCloudSpeeds},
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

  Future<void> _speakPiece({
    required ReadingPiece piece,
    required int sentenceLength,
    required int generation,
    required bool front,
    required double speed,
    required bool advanced,
    required GeneratedTtsAudio? audio,
  }) async {
    if (!_isCurrentPlayback(generation)) return;
    final whole = piece.start == 0 && piece.end == sentenceLength;
    final range =
        whole ? null : audio?.alignment?.segmentRange(piece.start, piece.end);
    final handler = ttsBackgroundHandler;
    if (handler != null && audio != null && (whole || range != null)) {
      try {
        final completed = await handler.playLocalFile(
          path: audio.absolutePath,
          title: piece.text,
          range: range,
          startOffset: Duration(milliseconds: _elevenLabsStartOffsetMs),
          speed: speed / audio.synthesisSpeed,
        );
        if (completed) _lastElevenLabsError = null;
        return;
      } catch (error) {
        if (!_isCurrentPlayback(generation)) return;
        await handler.interrupt();
        _reportElevenLabsError(error);
      }
    }

    if (!_isCurrentPlayback(generation)) return;
    await handler?.configureSpeechSession();
    if (!_isCurrentPlayback(generation)) return;
    await _applyTtsVoice(
      language: front ? _frontLanguage : _backLanguage,
      voice: front ? _frontVoice : _backVoice,
    );
    if (!_isCurrentPlayback(generation)) return;
    await _flutterTts.setSpeechRate(advanced ? speed * 0.5 : _ttsSpeed);
    if (_isCurrentPlayback(generation)) await _flutterTts.speak(piece.text);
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

  Future<bool> _waitForTransition(int generation, double seconds) async {
    if (!_isCurrentPlayback(generation)) return false;
    if (seconds == 0) return true;
    final total = Duration(milliseconds: (seconds * 1000).round());
    final handler = ttsBackgroundHandler;
    final completed = handler == null
        ? await Future<bool>.delayed(total, () => true)
        : await handler.playSilentInterval(total);

    return completed && _isCurrentPlayback(generation);
  }

  Future<void> _playCard(int index, int generation) async {
    if (!mounted) return;
    if (generation != _playbackGeneration) return;
    if (index < 0 || index >= _cards.length) return;
    if (mounted) setState(() => _currentIndex = index);

    try {
      await _readCard(index, generation);
    } catch (error) {
      debugPrint('Flashcard playback failed: $error');
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (!_isCurrentPlayback(generation)) return;

    _playCount++;

    if (_currentIndex == _cards.length - 1) {
      await _givePoints();
      if (mounted) {
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text("학습 완료!"),
            content: const Text("모든 카드를 학습했어요."),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text("확인"),
              ),
            ],
          ),
        );
      }
      return;
    }
  }

  List<FlashcardReadingStep> _basicReadingSteps() {
    const front = FlashcardReadingStep();
    const back = FlashcardReadingStep(kind: FlashcardReadingKind.meaning);
    return switch (_readingMode) {
      '뒤앞' => [back, front],
      '앞면만' => [front],
      '뒷면만' => [back],
      _ => [front, back],
    };
  }

  Future<void> _readCard(int index, int generation) async {
    final advanced = _advancedReading;
    final frontText = (_cards[index]['text'] as String? ?? '').trim();
    final backText = (_cards[index]['meaning'] as String? ?? '').trim();
    final steps = advanced.enabled ? advanced.steps : _basicReadingSteps();
    final audioBySide = <bool, GeneratedTtsAudio?>{};
    var attemptedSegmentPreparation = false;
    final activeSteps = steps
        .where((step) => step.kind == FlashcardReadingKind.meaning
            ? backText.isNotEmpty
            : frontText.isNotEmpty)
        .toList();
    if (activeSteps.isEmpty) {
      await _waitForTransition(generation, 0.5);
      return;
    }
    final cycles = advanced.enabled ? 1 : _repeatCount;
    for (var cycle = 0; cycle < cycles; cycle++) {
      for (var i = 0; i < activeSteps.length; i++) {
        if (!_isCurrentPlayback(generation)) return;
        final step = activeSteps[i];
        final front = step.kind != FlashcardReadingKind.meaning;
        final text = front ? frontText : backText;
        final pieces = step.pieces(text, manualSplit: advanced.splits[text]);
        setState(() => _showMeaning = !front);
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
        final speed =
            advanced.enabled ? step.speed : _legacyCloudSpeed(_ttsSpeed);
        for (var repeat = 0; repeat < step.repeat; repeat++) {
          for (var j = 0; j < pieces.length; j++) {
            if (!_isCurrentPlayback(generation)) return;
            try {
              await _speakPiece(
                piece: pieces[j],
                sentenceLength: text.length,
                generation: generation,
                front: front,
                speed: speed,
                advanced: advanced.enabled,
                audio: audio,
              );
            } catch (error) {
              debugPrint('Flashcard playback failed: $error');
            }
            if (j + 1 < pieces.length &&
                !await _waitForTransition(generation, step.effectivePieceGap)) {
              return;
            }
          }
          if (repeat + 1 < step.repeat &&
              !await _waitForTransition(generation, step.repeatGap)) {
            return;
          }
        }
        final gap = !advanced.enabled
            ? _cardIntervalSeconds
            : i + 1 < activeSteps.length
                ? step.afterGap
                : advanced.cardGap;
        if (!await _waitForTransition(generation, gap)) return;
      }
    }
  }

  Future<void> _givePoints() async {
    if (_playCount == 0) return;
    await PointService.addPoint(
      type: '플래시카드 학습',
      amount: _playCount,
      description: '플래시카드 $_playCount장 학습',
    );
    _playCount = 0;
  }
}

class _FlashcardContent extends StatelessWidget {
  final String text;
  final String imageUrl;
  final bool hasImage;
  final bool isLandscape;
  final bool isTablet;
  final double maxFontSize;

  const _FlashcardContent({
    required this.text,
    required this.imageUrl,
    required this.hasImage,
    required this.isLandscape,
    required this.isTablet,
    required this.maxFontSize,
  });

  @override
  Widget build(BuildContext context) {
    final textPane = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isLandscape ? 56 : 36,
        vertical: 24,
      ),
      child: _ResponsiveCardText(
        text: text,
        maxFontSize: maxFontSize,
        minFontSize: isLandscape ? 18 : 20,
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
        Expanded(flex: 4, child: imagePane),
        Expanded(flex: 5, child: textPane),
      ],
    );
  }
}

class _ResponsiveCardText extends StatelessWidget {
  final String text;
  final double maxFontSize;
  final double minFontSize;

  const _ResponsiveCardText({
    required this.text,
    required this.maxFontSize,
    required this.minFontSize,
  });

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final maxHeight = constraints.maxHeight;
        final fittedFontSize = _findLargestFittingFontSize(
          text: text,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
          textDirection: textDirection,
        );
        final fitsAtMinimum = _textFits(
          fontSize: fittedFontSize,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
          textDirection: textDirection,
        );
        final content = Text(
          text,
          textAlign: TextAlign.center,
          softWrap: true,
          style: TextStyle(
            fontSize: fittedFontSize,
            height: 1.18,
            letterSpacing: 0,
          ),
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

  double _findLargestFittingFontSize({
    required String text,
    required double maxWidth,
    required double maxHeight,
    required TextDirection textDirection,
  }) {
    var low = minFontSize;
    var high = maxFontSize;

    for (var i = 0; i < 10; i++) {
      final mid = (low + high) / 2;
      if (_textFits(
        fontSize: mid,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
        textDirection: textDirection,
      )) {
        low = mid;
      } else {
        high = mid;
      }
    }

    return low.clamp(minFontSize, maxFontSize);
  }

  bool _textFits({
    required double fontSize,
    required double maxWidth,
    required double maxHeight,
    required TextDirection textDirection,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: fontSize, height: 1.18),
      ),
      textAlign: TextAlign.center,
      textDirection: textDirection,
    )..layout(maxWidth: maxWidth);

    return painter.width <= maxWidth && painter.height <= maxHeight;
  }
}

class _NavButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;

  const _NavButton({
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface.withAlpha(210),
      shape: const CircleBorder(),
      elevation: 1,
      child: IconButton(
        icon: Icon(icon),
        iconSize: 30,
        onPressed: onPressed,
      ),
    );
  }
}
