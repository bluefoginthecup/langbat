import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:langbat/src/services/study_preferences.dart';

import 'package:langbat/features/photo_flashcards/data/eleven_labs_tts_service.dart';
import 'package:langbat/features/photo_flashcards/data/photo_flashcard_models.dart';
import 'package:langbat/features/photo_flashcards/data/photo_flashcard_repository.dart';
import 'package:langbat/features/photo_flashcards/presentation/widgets/photo_card_image.dart';
import 'package:langbat/services/audio_handler.dart';
import 'package:langbat/src/services/app_path_service.dart';

enum _TtsSide { front, back }

class PhotoStudyScreen extends StatefulWidget {
  const PhotoStudyScreen({
    super.key,
    required this.deckTitle,
    required this.cards,
  });

  final String deckTitle;
  final List<PhotoFlashcard> cards;

  @override
  State<PhotoStudyScreen> createState() => _PhotoStudyScreenState();
}

class _PhotoStudyScreenState extends State<PhotoStudyScreen> {
  final _tts = FlutterTts();
  final _repo = PhotoFlashcardRepository();
  final _paths = const AppPathService().pinned;
  late final _elevenLabs = ElevenLabsTtsService(paths: _paths);
  int _cardIndex = 0;
  int _stage = 0;
  int _speakGeneration = 0;
  bool _speaking = false;
  bool _generatingAudio = false;
  bool _autoPlay = false;
  bool _shuffleEnabled = false;
  bool _useElevenLabs = false;
  String _readingMode = '앞뒤';
  int _repeatCount = 1;
  double _ttsSpeed = 0.48;
  double _cardIntervalSeconds = 2.0;
  String _frontLanguage = 'es-ES';
  String _backLanguage = 'ko-KR';
  String _elevenLabsApiKey = '';
  String _elevenLabsFrontVoiceId = '';
  String _elevenLabsBackVoiceId = '';
  String _elevenLabsModelId = 'eleven_flash_v2_5';
  int _elevenLabsStartOffsetMs = 0;
  String? _lastElevenLabsError;
  bool _validatingElevenLabsKey = false;
  bool _loadingElevenLabsVoices = false;
  bool _loadingElevenLabsUsage = false;
  ElevenLabsSubscriptionUsage? _elevenLabsUsage;
  List<ElevenLabsVoice> _elevenLabsVoices = [];
  Map<String, String>? _frontVoice;
  Map<String, String>? _backVoice;
  List<Map<String, String>> _availableVoices = [];
  bool get _ttsEnabled => true;

  Duration get _transitionDuration => Duration(
        milliseconds: (_cardIntervalSeconds * 1000).round(),
      );

  PhotoFlashcard get _card => widget.cards[_cardIndex];

  @override
  void initState() {
    super.initState();
    _initializeTtsAndStart();
  }

  Future<void> _initializeTtsAndStart() async {
    await _configureTts();
    if (!mounted) return;
    if (_autoPlay) {
      await _runAutoPlay();
    } else {
      await _speakSpanish();
    }
  }

  Future<void> _configureTts() async {
    await _loadTtsSettings();
    if (_elevenLabsApiKey.trim().isNotEmpty) {
      _loadElevenLabsUsage(showError: false);
    }
    if (!_ttsEnabled) return;
    await _tts.setLanguage(_frontLanguage);
    await _tts.setSpeechRate(_ttsSpeed);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
    await _tts.awaitSpeakCompletion(true);
    if (Platform.isIOS) {
      await _tts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playback,
        [IosTextToSpeechAudioCategoryOptions.mixWithOthers],
      );
    }
    await ttsBackgroundHandler?.configureSpeechSession();
    await _loadAvailableVoices();
  }

  @override
  void dispose() {
    FocusManager.instance.primaryFocus?.unfocus();
    _autoPlay = false;
    ttsBackgroundHandler?.stop();
    if (_ttsEnabled) {
      _tts.stop();
    }
    super.dispose();
  }

  Future<void> _speakSpanish() async {
    await _speak(
      side: _TtsSide.front,
      text: _card.spanishText,
      language: _frontLanguage,
      voice: _frontVoice,
    );
  }

  Future<void> _speakKorean() async {
    await _speak(
      side: _TtsSide.back,
      text: _card.koreanText,
      language: _backLanguage,
      voice: _backVoice,
    );
  }

  Future<void> _speak({
    required _TtsSide side,
    required String text,
    required String language,
    required Map<String, String>? voice,
  }) async {
    if (!_ttsEnabled) return;
    final spoken = text.trim();
    if (spoken.isEmpty || _speaking) return;
    final generation = ++_speakGeneration;
    setState(() => _speaking = true);
    try {
      await _stopCurrentSpeech(invalidate: false);
      for (var i = 0; i < _repeatCount; i += 1) {
        if (!mounted || generation != _speakGeneration) return;
        final playedByElevenLabs = await _tryPlayElevenLabs(
          side: side,
          text: spoken,
          generation: generation,
        );
        if (!mounted || generation != _speakGeneration) return;
        if (!playedByElevenLabs) {
          await ttsBackgroundHandler?.configureSpeechSession();
          await _applyTtsVoice(language: language, voice: voice);
          await _tts.setSpeechRate(_ttsSpeed);
          await _tts.speak(spoken);
        }
        if (i < _repeatCount - 1) {
          await _backgroundDelay(_transitionDuration);
        }
      }
    } finally {
      if (mounted) setState(() => _speaking = false);
    }
  }

  Future<bool> _tryPlayElevenLabs({
    required _TtsSide side,
    required String text,
    required int generation,
  }) async {
    if (!_useElevenLabs) return false;
    final apiKey = _elevenLabsApiKey.trim();
    final voiceId = side == _TtsSide.front
        ? _elevenLabsFrontVoiceId.trim()
        : _elevenLabsBackVoiceId.trim();
    if (apiKey.isEmpty || voiceId.isEmpty) {
      _recordElevenLabsError('API Key 또는 Voice ID가 비어 있어 기본 TTS로 재생합니다.');
      return false;
    }

    final card = _card;
    try {
      await ttsBackgroundHandler?.startSilentKeepAlive();
      if (mounted) setState(() => _generatingAudio = true);
      final generated = await _elevenLabs.generateAndStore(
        apiKey: apiKey,
        voiceId: voiceId,
        modelId: _elevenLabsModelId,
        text: text,
        speed: _elevenLabsSpeed,
        languageCode: side == _TtsSide.front ? 'es' : 'ko',
      );
      final currentPath =
          side == _TtsSide.front ? card.audioFrontPath : card.audioBackPath;
      if (currentPath != generated.relativePath) {
        await _repo.updateCardAudioPath(
          termId: card.termId,
          front: side == _TtsSide.front,
          relativePath: generated.relativePath,
        );
        final updatedCard = side == _TtsSide.front
            ? card.copyWith(
                audioFrontPath: generated.relativePath,
                audioFrontAbsolutePath: generated.absolutePath,
              )
            : card.copyWith(
                audioBackPath: generated.relativePath,
                audioBackAbsolutePath: generated.absolutePath,
              );
        widget.cards[_cardIndex] = updatedCard;
      }

      if (!mounted || generation != _speakGeneration) return false;
      final handler = ttsBackgroundHandler;
      if (handler == null) return false;
      if (!mounted || generation != _speakGeneration) return false;
      final completed = await handler.playLocalFile(
        path: generated.absolutePath,
        title: text,
        startOffset: Duration(milliseconds: _elevenLabsStartOffsetMs),
      );
      if (!completed) return false;
      if (!mounted || generation != _speakGeneration) return false;
      return true;
    } catch (e) {
      await ttsBackgroundHandler?.interrupt();
      _recordElevenLabsError(_elevenLabsErrorMessage(e));
      debugPrint('ElevenLabs playback failed, falling back to native TTS: $e');
      return false;
    } finally {
      if (mounted) setState(() => _generatingAudio = false);
    }
  }

  void _recordElevenLabsError(String message) {
    _lastElevenLabsError = message;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  String _elevenLabsErrorMessage(Object error) {
    if (error is ElevenLabsTtsException) {
      if (error.statusCode == 401) {
        return 'ElevenLabs 인증 실패: API Key를 확인하세요.';
      }
      if (error.statusCode == 404) {
        return 'ElevenLabs Voice ID를 찾을 수 없습니다.';
      }
      if (error.statusCode == 422) {
        return 'ElevenLabs 요청 형식 오류: Voice ID/모델/문장을 확인하세요.';
      }
      if (error.statusCode == 429) {
        return 'ElevenLabs 사용량 제한 또는 잔액 부족입니다.';
      }
      return 'ElevenLabs 오류 ${error.statusCode}: 설정을 확인하세요.';
    }
    return 'ElevenLabs 재생 실패: 네트워크 또는 설정을 확인하세요.';
  }

  double get _elevenLabsSpeed {
    // ElevenLabs speed currently has a narrower practical range than flutter_tts.
    // Map the UI's 0.3-1.0 range onto a slower 0.7-1.0 generation range.
    final normalized = ((_ttsSpeed - 0.3) / 0.7).clamp(0.0, 1.0);
    return 0.7 + (normalized * 0.3);
  }

  Future<void> _validateElevenLabsApiKey() async {
    if (_validatingElevenLabsKey) return;
    setState(() => _validatingElevenLabsKey = true);
    try {
      await _elevenLabs.validateApiKey(_elevenLabsApiKey);
      if (!mounted) return;
      setState(() => _lastElevenLabsError = null);
      await _loadElevenLabsUsage(showError: false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ElevenLabs API Key가 유효합니다.')),
      );
    } catch (e) {
      _recordElevenLabsError(_elevenLabsErrorMessage(e));
    } finally {
      if (mounted) setState(() => _validatingElevenLabsKey = false);
    }
  }

  Future<void> _loadElevenLabsUsage({bool showError = true}) async {
    if (_loadingElevenLabsUsage || _elevenLabsApiKey.trim().isEmpty) return;
    if (mounted) setState(() => _loadingElevenLabsUsage = true);
    try {
      final usage = await _elevenLabs.fetchSubscriptionUsage(_elevenLabsApiKey);
      if (!mounted) return;
      setState(() => _elevenLabsUsage = usage);
    } catch (error) {
      if (showError) _recordElevenLabsError(_elevenLabsErrorMessage(error));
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

  Future<void> _clearCurrentCardElevenLabsCache() async {
    await _clearElevenLabsCacheForCards([_card]);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('현재 카드의 ElevenLabs 캐시를 삭제했습니다.')),
    );
  }

  Future<void> _clearDeckElevenLabsCache() async {
    await _clearElevenLabsCacheForCards(widget.cards);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('이 덱의 ElevenLabs 캐시를 삭제했습니다.')),
    );
  }

  Future<void> _clearElevenLabsCacheForCards(List<PhotoFlashcard> cards) async {
    for (var index = 0; index < cards.length; index += 1) {
      final card = cards[index];
      await _deleteFileIfExists(card.audioFrontAbsolutePath);
      await _deleteFileIfExists(card.audioBackAbsolutePath);
      final audioDir = Directory(
        '${(await _paths.generatedAudioRoot()).path}/${card.termId}',
      );
      if (await audioDir.exists()) {
        await for (final entity in audioDir.list()) {
          if (entity is File && entity.path.contains('elevenlabs_')) {
            await entity.delete();
          }
        }
      }
      await _repo.clearCardAudioPaths(card.termId);
      final cleared = card.copyWith(
        audioFrontPath: '',
        audioFrontAbsolutePath: '',
        audioBackPath: '',
        audioBackAbsolutePath: '',
      );
      final liveIndex =
          widget.cards.indexWhere((item) => item.termId == card.termId);
      if (liveIndex >= 0) {
        widget.cards[liveIndex] = cleared;
      }
    }
  }

  Future<void> _deleteFileIfExists(String? path) async {
    if (path == null || path.isEmpty) return;
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> _loadElevenLabsVoices() async {
    if (_loadingElevenLabsVoices) return;
    setState(() => _loadingElevenLabsVoices = true);
    try {
      final voices = await _elevenLabs.fetchVoices(_elevenLabsApiKey);
      if (!mounted) return;
      setState(() {
        _elevenLabsVoices = voices
            .where((voice) => voice.category.toLowerCase() != 'library')
            .toList(growable: false);
        _lastElevenLabsError = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '사용 가능한 ElevenLabs voice ${_elevenLabsVoices.length}개를 불러왔습니다.',
          ),
        ),
      );
    } catch (e) {
      _recordElevenLabsError(_elevenLabsErrorMessage(e));
    } finally {
      if (mounted) setState(() => _loadingElevenLabsVoices = false);
    }
  }

  Future<void> _advance() async {
    await _stopCurrentSpeech();
    if (_stage < 2) {
      setState(() => _stage += 1);
      if (_stage == 1) {
        await _speakSpanish();
      } else if (_stage == 2) {
        await _speakKorean();
      }
      return;
    }
    _nextCard();
  }

  void _previousCard() {
    if (_cardIndex == 0) return;
    _stopCurrentSpeech();
    setState(() {
      _cardIndex -= 1;
      _stage = 0;
    });
    _speakSpanish();
  }

  void _nextCard() {
    if (_cardIndex >= widget.cards.length - 1) {
      Navigator.pop(context);
      return;
    }
    _stopCurrentSpeech();
    setState(() {
      _cardIndex += 1;
      _stage = 0;
    });
    _speakSpanish();
  }

  Future<void> _replayCurrentStage() async {
    await _stopCurrentSpeech();
    if (_stage == 2) {
      await _speakKorean();
    } else {
      await _speakSpanish();
    }
  }

  Future<void> _toggleAutoPlay() async {
    if (!_ttsEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('macOS에서는 현재 음성 재생을 비활성화했습니다.')),
      );
      return;
    }
    setState(() => _autoPlay = !_autoPlay);
    await _saveTtsSettings();
    if (_autoPlay) {
      await _runAutoPlay();
    } else {
      await _stopCurrentSpeech(endSession: true);
    }
  }

  Future<void> _stopCurrentSpeech({
    bool invalidate = true,
    bool endSession = false,
  }) async {
    if (invalidate) _speakGeneration += 1;
    try {
      if (endSession) {
        await ttsBackgroundHandler?.stop();
      } else {
        await ttsBackgroundHandler?.interrupt();
      }
    } catch (_) {}
    if (_ttsEnabled) {
      try {
        await _tts.stop();
      } catch (_) {}
    }
  }

  Future<void> _backgroundDelay(Duration duration) async {
    final handler = ttsBackgroundHandler;
    if (handler == null) {
      await Future.delayed(duration);
      return;
    }
    await handler.playSilentInterval(duration);
  }

  Future<void> _runAutoPlay() async {
    await ttsBackgroundHandler?.beginContinuousSession();
    while (mounted && _autoPlay) {
      await _stopCurrentSpeech();
      setState(() => _stage = 0);
      await _playCurrentCardSequence();
      if (!mounted || !_autoPlay) return;
      if (_cardIndex >= widget.cards.length - 1) {
        await _stopCurrentSpeech(endSession: true);
        setState(() => _autoPlay = false);
        return;
      }
      await _stopCurrentSpeech();
      setState(() {
        _cardIndex += 1;
        _stage = 0;
      });
      await _backgroundDelay(_transitionDuration);
    }
  }

  Future<void> _playCurrentCardSequence() async {
    final mode = _readingMode;
    if (mode == '앞뒤' || mode == '앞면만') {
      await _speakSpanish();
      if (!mounted || !_autoPlay) return;
    }

    setState(() => _stage = 1);
    if (mode == '앞뒤') {
      await _backgroundDelay(_transitionDuration);
    }

    if (mode == '뒤앞') {
      await _speakKorean();
      if (!mounted || !_autoPlay) return;
      setState(() => _stage = 2);
      await _backgroundDelay(_transitionDuration);
      setState(() => _stage = 1);
      await _speakSpanish();
      return;
    }

    if (mode == '뒷면만') {
      setState(() => _stage = 2);
      await _speakKorean();
      return;
    }

    if (mode == '앞뒤') {
      setState(() => _stage = 2);
      await _speakKorean();
    }
  }

  Future<void> _loadTtsSettings() async {
    final prefs = await StudyPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _readingMode = prefs.getString('photoTtsReadingMode') ??
          prefs.getString('readingMode') ??
          _readingMode;
      _repeatCount = prefs.getInt('photoTtsRepeatCount') ??
          prefs.getInt('repeatCount') ??
          _repeatCount;
      _shuffleEnabled = prefs.getBool('photoTtsShuffleEnabled') ??
          prefs.getBool('shuffleEnabled') ??
          _shuffleEnabled;
      _ttsSpeed = prefs.getDouble('photoTtsSpeed') ??
          prefs.getDouble('ttsSpeed') ??
          _ttsSpeed;
      _cardIntervalSeconds = prefs.getDouble('photoTtsCardIntervalSeconds') ??
          prefs.getDouble('cardIntervalSeconds') ??
          _cardIntervalSeconds;
      _frontLanguage = prefs.getString('photoTtsFrontLanguage') ??
          prefs.getString('frontLanguage') ??
          _frontLanguage;
      _backLanguage = prefs.getString('photoTtsBackLanguage') ??
          prefs.getString('backLanguage') ??
          _backLanguage;
      _autoPlay = prefs.getBool('photoTtsAutoPlay') ?? _autoPlay;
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
  }

  Future<void> _saveTtsSettings() async {
    final prefs = await StudyPreferences.getInstance();
    await prefs.setString('photoTtsReadingMode', _readingMode);
    await prefs.setInt('photoTtsRepeatCount', _repeatCount);
    await prefs.setBool('photoTtsShuffleEnabled', _shuffleEnabled);
    await prefs.setDouble('photoTtsSpeed', _ttsSpeed);
    await prefs.setDouble(
      'photoTtsCardIntervalSeconds',
      _cardIntervalSeconds,
    );
    await prefs.setString('photoTtsFrontLanguage', _frontLanguage);
    await prefs.setString('photoTtsBackLanguage', _backLanguage);
    await prefs.setString('photoTtsFrontVoiceName', _frontVoice?['name'] ?? '');
    await prefs.setString(
        'photoTtsFrontVoiceLocale', _frontVoice?['locale'] ?? '');
    await prefs.setString('photoTtsBackVoiceName', _backVoice?['name'] ?? '');
    await prefs.setString(
        'photoTtsBackVoiceLocale', _backVoice?['locale'] ?? '');
    await prefs.setBool('photoTtsAutoPlay', _autoPlay);
    await prefs.setBool('photoTtsUseElevenLabs', _useElevenLabs);
    await prefs.setString('photoTtsElevenLabsApiKey', _elevenLabsApiKey);
    await prefs.setString(
      'photoTtsElevenLabsFrontVoiceId',
      _elevenLabsFrontVoiceId,
    );
    await prefs.setString(
      'photoTtsElevenLabsBackVoiceId',
      _elevenLabsBackVoiceId,
    );
    await prefs.setString('photoTtsElevenLabsModelId', _elevenLabsModelId);
    await prefs.setInt(
      'photoTtsElevenLabsStartOffsetMs',
      _elevenLabsStartOffsetMs,
    );
  }

  Future<void> _loadAvailableVoices() async {
    if (!_ttsEnabled) return;
    try {
      final voices = await _tts.getVoices;
      if (voices is! List) return;

      final normalizedVoices = <Map<String, String>>[];
      final seen = <String>{};
      for (final rawVoice in voices) {
        if (rawVoice is! Map) continue;
        final name = rawVoice['name']?.toString() ?? '';
        final locale =
            (rawVoice['locale'] ?? rawVoice['language'])?.toString() ?? '';
        if (name.isEmpty || locale.isEmpty) continue;
        if (seen.add('$name|$locale')) {
          normalizedVoices.add({'name': name, 'locale': locale});
        }
      }
      normalizedVoices.sort((a, b) {
        final localeCompare = (a['locale'] ?? '').compareTo(b['locale'] ?? '');
        return localeCompare == 0
            ? (a['name'] ?? '').compareTo(b['name'] ?? '')
            : localeCompare;
      });

      final prefs = await StudyPreferences.getInstance();
      final frontVoice = _findStoredVoice(
        normalizedVoices,
        prefs.getString('photoTtsFrontVoiceName') ??
            prefs.getString('frontVoiceName'),
        prefs.getString('photoTtsFrontVoiceLocale') ??
            prefs.getString('frontVoiceLocale'),
      );
      final backVoice = _findStoredVoice(
        normalizedVoices,
        prefs.getString('photoTtsBackVoiceName') ??
            prefs.getString('backVoiceName'),
        prefs.getString('photoTtsBackVoiceLocale') ??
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
      debugPrint('Failed to load photo TTS voices: $e');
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
      if (voice['name'] == name && voice['locale'] == locale) return voice;
    }
    return null;
  }

  bool _voiceMatchesLanguage(Map<String, String>? voice, String language) {
    if (voice == null) return false;
    final locale = voice['locale'] ?? '';
    final prefix = language.split('-').first;
    return locale == language ||
        locale.startsWith('$prefix-') ||
        locale.startsWith('${prefix}_');
  }

  Future<void> _applyTtsVoice({
    required String language,
    required Map<String, String>? voice,
  }) async {
    if (_voiceMatchesLanguage(voice, language)) {
      await _tts.setVoice(voice!);
    } else {
      await _tts.setLanguage(language);
    }
  }

  void _shuffleCardsIfNeeded(bool enabled) {
    setState(() {
      _shuffleEnabled = enabled;
      if (enabled) {
        widget.cards.shuffle();
        _cardIndex = 0;
        _stage = 0;
      }
    });
    _saveTtsSettings();
  }

  List<Map<String, String>> _voicesForLanguage(String language) {
    final voices = _availableVoices
        .where((voice) => _voiceMatchesLanguage(voice, language))
        .toList();
    voices.sort((a, b) {
      final localeCompare = (a['locale'] ?? '').compareTo(b['locale'] ?? '');
      return localeCompare == 0
          ? (a['name'] ?? '').compareTo(b['name'] ?? '')
          : localeCompare;
    });
    return voices;
  }

  String _voiceLabel(Map<String, String> voice) {
    final name = voice['name'] ?? 'Unknown';
    final locale = voice['locale'] ?? '';
    return locale.isEmpty ? name : '$name ($locale)';
  }

  Map<String, String>? _matchingVoice(
    Map<String, String>? selected,
    List<Map<String, String>> voices,
  ) {
    if (selected == null) return null;
    for (final voice in voices) {
      if (voice['name'] == selected['name'] &&
          voice['locale'] == selected['locale']) {
        return voice;
      }
    }
    return null;
  }

  Future<void> _showTtsSettingsSheet() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final languages = {
      'Spanish': 'es-ES',
      'Korean': 'ko-KR',
      'English': 'en-US',
      'French': 'fr-FR',
      'German': 'de-DE',
    };
    final apiKeyController = TextEditingController(text: _elevenLabsApiKey);
    final frontVoiceIdController =
        TextEditingController(text: _elevenLabsFrontVoiceId);
    final backVoiceIdController =
        TextEditingController(text: _elevenLabsBackVoiceId);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            void refresh(VoidCallback update) {
              if (!mounted) return;
              setState(update);
              setSheetState(() {});
              _saveTtsSettings();
            }

            final frontVoices = _voicesForLanguage(_frontLanguage);
            final backVoices = _voicesForLanguage(_backLanguage);
            final frontVoiceValue = _matchingVoice(_frontVoice, frontVoices);
            final backVoiceValue = _matchingVoice(_backVoice, backVoices);
            final frontElevenLabsVoiceValue = _elevenLabsVoices
                    .any((voice) => voice.voiceId == _elevenLabsFrontVoiceId)
                ? _elevenLabsFrontVoiceId
                : null;
            final backElevenLabsVoiceValue = _elevenLabsVoices
                    .any((voice) => voice.voiceId == _elevenLabsBackVoiceId)
                ? _elevenLabsBackVoiceId
                : null;
            final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
            var lastStateUpdate = DateTime.now();

            void refreshThrottled(VoidCallback update) {
              if (!mounted) return;
              setState(update);
              final now = DateTime.now();
              if (now.difference(lastStateUpdate).inMilliseconds > 120) {
                lastStateUpdate = now;
                setSheetState(() {});
              }
              _saveTtsSettings();
            }

            return SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottomInset),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.78,
                  ),
                  child: ListView(
                    shrinkWrap: true,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'TTS 설정',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '닫기',
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(context),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('ElevenLabs 고품질 음성'),
                        subtitle: const Text('생성된 mp3는 로컬에 저장됩니다.'),
                        value: _useElevenLabs,
                        onChanged: !_ttsEnabled
                            ? null
                            : (value) {
                                refresh(() => _useElevenLabs = value);
                              },
                      ),
                      if (_useElevenLabs) ...[
                        Text(
                          '입력된 값이 저장되면 다음 재생부터 ElevenLabs mp3를 생성합니다.',
                          style: TextStyle(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: apiKeyController,
                          autocorrect: false,
                          autofillHints: const [],
                          enableSuggestions: false,
                          keyboardType: TextInputType.text,
                          textCapitalization: TextCapitalization.none,
                          decoration: const InputDecoration(
                            labelText: 'ElevenLabs API Key',
                            helperText: 'sk_ 또는 xi_로 시작하는 API 키를 붙여넣으세요.',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (value) {
                            refreshThrottled(
                                () => _elevenLabsApiKey = value.trim());
                          },
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _elevenLabsApiKey.isEmpty
                                ? 'API 키 미입력'
                                : 'API 키 저장됨 (${_elevenLabsApiKey.length}자)',
                            style: TextStyle(
                              color: _elevenLabsApiKey.isEmpty
                                  ? Theme.of(context).colorScheme.error
                                  : Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.data_usage_outlined),
                          title: const Text('ElevenLabs 남은 할당량'),
                          subtitle: Text(_elevenLabsUsageText),
                          trailing: IconButton(
                            tooltip: '할당량 새로고침',
                            onPressed: _loadingElevenLabsUsage ||
                                    _elevenLabsApiKey.trim().isEmpty
                                ? null
                                : () async {
                                    await _loadElevenLabsUsage();
                                    if (context.mounted) {
                                      setSheetState(() {});
                                    }
                                  },
                            icon: _loadingElevenLabsUsage
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.refresh),
                          ),
                        ),
                        const SizedBox(height: 4),
                        OutlinedButton.icon(
                          onPressed: _validatingElevenLabsKey
                              ? null
                              : _validateElevenLabsApiKey,
                          icon: _validatingElevenLabsKey
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.verified_outlined),
                          label: Text(_validatingElevenLabsKey
                              ? 'API Key 확인 중'
                              : 'API Key 유효성 확인'),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _loadingElevenLabsVoices
                              ? null
                              : _loadElevenLabsVoices,
                          icon: _loadingElevenLabsVoices
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.record_voice_over_outlined),
                          label: Text(_loadingElevenLabsVoices
                              ? 'Voice 목록 불러오는 중'
                              : '내 Voice 목록 불러오기'),
                        ),
                        if (_elevenLabsVoices.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            value: frontElevenLabsVoiceValue,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: '스페인어 ElevenLabs Voice',
                              border: OutlineInputBorder(),
                            ),
                            items: _elevenLabsVoices
                                .map(
                                  (voice) => DropdownMenuItem<String>(
                                    value: voice.voiceId,
                                    child: Text(
                                      voice.label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) {
                              if (value == null) return;
                              frontVoiceIdController.text = value;
                              refresh(() => _elevenLabsFrontVoiceId = value);
                            },
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                            value: backElevenLabsVoiceValue,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: '한국어 ElevenLabs Voice',
                              border: OutlineInputBorder(),
                            ),
                            items: _elevenLabsVoices
                                .map(
                                  (voice) => DropdownMenuItem<String>(
                                    value: voice.voiceId,
                                    child: Text(
                                      voice.label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) {
                              if (value == null) return;
                              backVoiceIdController.text = value;
                              refresh(() => _elevenLabsBackVoiceId = value);
                            },
                          ),
                        ],
                        if (_elevenLabsVoices.isEmpty) ...[
                          const SizedBox(height: 12),
                          Text(
                            '무료 계정에서 API로 사용할 수 있는 voice가 아직 없습니다. Voice Library 음성은 유료 플랜이 필요해서 목록에서 제외했습니다.',
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        TextField(
                          controller: frontVoiceIdController,
                          autocorrect: false,
                          enableSuggestions: false,
                          textCapitalization: TextCapitalization.none,
                          decoration: const InputDecoration(
                            labelText: '스페인어 Voice ID 직접 입력',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (value) {
                            refreshThrottled(
                                () => _elevenLabsFrontVoiceId = value.trim());
                          },
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: backVoiceIdController,
                          autocorrect: false,
                          enableSuggestions: false,
                          textCapitalization: TextCapitalization.none,
                          decoration: const InputDecoration(
                            labelText: '한국어 Voice ID 직접 입력',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (value) {
                            refreshThrottled(
                                () => _elevenLabsBackVoiceId = value.trim());
                          },
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          value: _elevenLabsModelId,
                          decoration: const InputDecoration(
                            labelText: 'ElevenLabs 모델',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem<String>(
                              value: 'eleven_flash_v2_5',
                              child: Text('Flash v2.5'),
                            ),
                            DropdownMenuItem<String>(
                              value: 'eleven_multilingual_v2',
                              child: Text('Multilingual v2'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            refresh(() => _elevenLabsModelId = value);
                          },
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const Expanded(child: Text('시작 더듬음 보정')),
                            IconButton(
                              icon: const Icon(Icons.remove),
                              onPressed: _elevenLabsStartOffsetMs <= 0
                                  ? null
                                  : () {
                                      final next =
                                          (_elevenLabsStartOffsetMs - 50)
                                              .clamp(0, 500);
                                      refresh(() =>
                                          _elevenLabsStartOffsetMs = next);
                                    },
                            ),
                            Text('${_elevenLabsStartOffsetMs}ms'),
                            IconButton(
                              icon: const Icon(Icons.add),
                              onPressed: _elevenLabsStartOffsetMs >= 500
                                  ? null
                                  : () {
                                      final next =
                                          (_elevenLabsStartOffsetMs + 50)
                                              .clamp(0, 500);
                                      refresh(() =>
                                          _elevenLabsStartOffsetMs = next);
                                    },
                            ),
                          ],
                        ),
                        Text(
                          '첫 음절이 반복되면 100-200ms 정도로 올려보세요. 캐시 삭제 없이 바로 적용됩니다.',
                          style: TextStyle(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _clearCurrentCardElevenLabsCache,
                                icon: const Icon(Icons.delete_sweep_outlined),
                                label: const Text('현재 카드 캐시 삭제'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _clearDeckElevenLabsCache,
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('덱 전체 캐시 삭제'),
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 28),
                      ],
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('자동 재생'),
                        value: _autoPlay,
                        onChanged: !_ttsEnabled
                            ? null
                            : (value) {
                                refresh(() => _autoPlay = value);
                              },
                      ),
                      DropdownButtonFormField<String>(
                        value: _readingMode,
                        decoration: const InputDecoration(labelText: '읽기 모드'),
                        items: ['앞뒤', '뒤앞', '앞면만', '뒷면만']
                            .map((value) => DropdownMenuItem<String>(
                                  value: value,
                                  child: Text(value),
                                ))
                            .toList(),
                        onChanged: (value) {
                          if (value == null) return;
                          refresh(() => _readingMode = value);
                        },
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Expanded(child: Text('TTS 속도')),
                          IconButton(
                            icon: const Icon(Icons.remove),
                            onPressed: _ttsSpeed <= 0.3
                                ? null
                                : () {
                                    final next =
                                        (_ttsSpeed - 0.1).clamp(0.3, 1.0);
                                    refresh(() => _ttsSpeed = next);
                                    if (_ttsEnabled) {
                                      _tts.setSpeechRate(next);
                                    }
                                  },
                          ),
                          Text('${_ttsSpeed.toStringAsFixed(1)}x'),
                          IconButton(
                            icon: const Icon(Icons.add),
                            onPressed: _ttsSpeed >= 1.0
                                ? null
                                : () {
                                    final next =
                                        (_ttsSpeed + 0.1).clamp(0.3, 1.0);
                                    refresh(() => _ttsSpeed = next);
                                    if (_ttsEnabled) {
                                      _tts.setSpeechRate(next);
                                    }
                                  },
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          const Expanded(child: Text('전환 간격')),
                          Text('${_cardIntervalSeconds.toStringAsFixed(1)}초'),
                        ],
                      ),
                      Slider(
                        value: _cardIntervalSeconds.clamp(0.5, 10.0),
                        min: 0.5,
                        max: 10.0,
                        divisions: 19,
                        label: '${_cardIntervalSeconds.toStringAsFixed(1)}초',
                        onChanged: (value) {
                          refresh(() => _cardIntervalSeconds = value);
                        },
                      ),
                      DropdownButtonFormField<int>(
                        value: _repeatCount,
                        decoration: const InputDecoration(labelText: '반복 횟수'),
                        items: List.generate(10, (index) => index + 1)
                            .map((value) => DropdownMenuItem<int>(
                                  value: value,
                                  child: Text('$value회'),
                                ))
                            .toList(),
                        onChanged: (value) {
                          if (value == null) return;
                          refresh(() => _repeatCount = value);
                        },
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('셔플'),
                        value: _shuffleEnabled,
                        onChanged: _shuffleCardsIfNeeded,
                      ),
                      const Divider(height: 28),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _frontLanguage,
                              decoration:
                                  const InputDecoration(labelText: '앞면 언어'),
                              items: languages.entries
                                  .map((entry) => DropdownMenuItem<String>(
                                        value: entry.value,
                                        child: Text(entry.key),
                                      ))
                                  .toList(),
                              onChanged: (value) {
                                if (value == null) return;
                                refresh(() {
                                  _frontLanguage = value;
                                  _frontVoice = null;
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _backLanguage,
                              decoration:
                                  const InputDecoration(labelText: '뒷면 언어'),
                              items: languages.entries
                                  .map((entry) => DropdownMenuItem<String>(
                                        value: entry.value,
                                        child: Text(entry.key),
                                      ))
                                  .toList(),
                              onChanged: (value) {
                                if (value == null) return;
                                refresh(() {
                                  _backLanguage = value;
                                  _backVoice = null;
                                });
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<Map<String, String>?>(
                        value: frontVoiceValue,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '스페인어 음성'),
                        items: [
                          const DropdownMenuItem<Map<String, String>?>(
                            value: null,
                            child: Text('자동'),
                          ),
                          ...frontVoices.map(
                            (voice) => DropdownMenuItem<Map<String, String>?>(
                              value: voice,
                              child: Text(
                                _voiceLabel(voice),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: !_ttsEnabled
                            ? null
                            : (value) => refresh(() => _frontVoice = value),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<Map<String, String>?>(
                        value: backVoiceValue,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '한국어 음성'),
                        items: [
                          const DropdownMenuItem<Map<String, String>?>(
                            value: null,
                            child: Text('자동'),
                          ),
                          ...backVoices.map(
                            (voice) => DropdownMenuItem<Map<String, String>?>(
                              value: voice,
                              child: Text(
                                _voiceLabel(voice),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: !_ttsEnabled
                            ? null
                            : (value) => refresh(() => _backVoice = value),
                      ),
                      if (!_ttsEnabled) ...[
                        const SizedBox(height: 12),
                        Text(
                          'macOS에서는 현재 TTS를 비활성화했습니다. iOS에서는 설정이 적용됩니다.',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      if (_lastElevenLabsError != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _lastElevenLabsError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 36),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    final size = MediaQuery.of(context).size;
    final isLandscape = size.width > size.height;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.deckTitle),
        actions: [
          IconButton(
            tooltip: 'TTS 설정',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _showTtsSettingsSheet,
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Text('${_cardIndex + 1} / ${widget.cards.length}'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            isLandscape ? 48 : 18,
            12,
            isLandscape ? 48 : 18,
            16,
          ),
          child: Column(
            children: [
              Expanded(
                child: isLandscape
                    ? Row(
                        children: [
                          Expanded(
                            flex: 5,
                            child: _StudyImage(card: card),
                          ),
                          const SizedBox(width: 20),
                          Expanded(
                            flex: 4,
                            child: _StagePanel(stage: _stage, card: card),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(
                            flex: 6,
                            child: _StudyImage(card: card),
                          ),
                          const SizedBox(height: 14),
                          Expanded(
                            flex: 4,
                            child: _StagePanel(stage: _stage, card: card),
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: '이전 카드',
                    onPressed: _cardIndex == 0 ? null : _previousCard,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: _generatingAudio
                        ? 'ElevenLabs 음성 생성 중'
                        : _stage == 2
                            ? '한국어 다시 듣기'
                            : '스페인어 다시 듣기',
                    onPressed: !_ttsEnabled || _speaking || _generatingAudio
                        ? null
                        : _replayCurrentStage,
                    icon: _generatingAudio
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(_speaking ? Icons.volume_up : Icons.hearing),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: _autoPlay ? '자동 재생 정지' : '자동 재생',
                    onPressed: _toggleAutoPlay,
                    icon: Icon(
                      _autoPlay ? Icons.pause : Icons.play_arrow,
                    ),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _advance,
                    icon: Icon(_stage < 2
                        ? Icons.keyboard_arrow_down
                        : Icons.chevron_right),
                    label: Text(_stage < 2 ? '다음 단계' : '다음 카드'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudyImage extends StatelessWidget {
  const _StudyImage({required this.card});

  final PhotoFlashcard card;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: PhotoCardImage(
          path: card.imageAbsolutePath,
          fit: BoxFit.contain,
          borderRadius: 8,
          cacheWidth: 1400,
        ),
      ),
    );
  }
}

class _StagePanel extends StatelessWidget {
  const _StagePanel({
    required this.stage,
    required this.card,
  });

  final int stage;
  final PhotoFlashcard card;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final String text;
    final IconData icon;

    if (stage == 0) {
      text = '듣고 사진을 보세요';
      icon = Icons.volume_up_outlined;
    } else if (stage == 1) {
      text = card.spanishText.trim().isEmpty ? '스페인어 문장 없음' : card.spanishText;
      icon = Icons.record_voice_over_outlined;
    } else {
      text = card.koreanText.trim().isEmpty ? '한국어 뜻 없음' : card.koreanText;
      icon = Icons.translate_outlined;
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: colorScheme.primary),
                const SizedBox(height: 12),
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: stage == 0 ? 22 : 26,
                    height: 1.22,
                    letterSpacing: 0,
                    color: stage == 0
                        ? colorScheme.onSurfaceVariant
                        : colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
