import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;

import 'package:langbat/src/services/app_path_service.dart';

TTSBackgroundHandler? ttsBackgroundHandler;

enum TtsMediaCommand { play, pause, stop }

class TTSBackgroundHandler extends BaseAudioHandler {
  TTSBackgroundHandler() {
    _player.playbackEventStream.listen(
      (_) => _broadcastState(),
      onError: (_, __) => _broadcastState(),
    );
    _keepAlivePlayer.playbackEventStream.listen(
      (_) => _broadcastState(),
      onError: (_, __) => _broadcastState(),
    );
  }

  final AudioPlayer _player = AudioPlayer();
  final AudioPlayer _keepAlivePlayer = AudioPlayer();
  final AppPathService _paths = const AppPathService();
  int _playbackGeneration = 0;
  bool _continuousSessionActive = false;
  Future<void> Function(TtsMediaCommand)? onFlashcardCommand;

  Future<void> configureSpeechSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.speech());
  }

  Future<bool> playLocalFile({
    required String path,
    required String title,
    Duration startOffset = Duration.zero,
    ({Duration start, Duration end})? range,
    double speed = 1.0,
  }) async {
    final generation = ++_playbackGeneration;
    final file = File(path);
    if (!await file.exists() || await file.length() == 0) {
      throw StateError('Audio cache file is missing or empty: $path');
    }

    await beginContinuousSession();
    final session = await AudioSession.instance;
    if (generation != _playbackGeneration) return false;
    await _player.pause();
    await _player.stop();
    await _player.setLoopMode(LoopMode.off);
    await _player.setVolume(1.0);
    await _player.setSpeed(speed.clamp(0.5, 2.0).toDouble());
    mediaItem.add(MediaItem(id: path, title: title, album: 'Langbat'));
    if (generation != _playbackGeneration) return false;
    final duration = range == null
        ? await _player.setFilePath(path)
        : await _player.setAudioSource(
            ClippingAudioSource(
              child: AudioSource.uri(Uri.file(path)),
              start: range.start,
              end: range.end,
            ),
          );
    if (generation != _playbackGeneration) return false;
    if (range == null &&
        startOffset > Duration.zero &&
        (duration == null || startOffset < duration)) {
      await _player.seek(startOffset);
    }
    if (generation != _playbackGeneration) return false;
    await session.setActive(true);
    if (generation != _playbackGeneration) return false;
    await _player.play();
    if (generation != _playbackGeneration) return false;
    await _player.stop();
    return true;
  }

  Future<bool> playSilentInterval(Duration duration) async {
    if (duration <= Duration.zero) return true;
    final generation = ++_playbackGeneration;
    await beginContinuousSession();
    mediaItem.add(
      const MediaItem(
          id: 'langbat://transition', title: '다음 카드 준비', album: 'Langbat'),
    );
    await Future<void>.delayed(duration);
    return generation == _playbackGeneration;
  }

  Future<void> startSilentKeepAlive() async {
    await beginContinuousSession();
  }

  Future<void> beginContinuousSession() async {
    if (_continuousSessionActive && _keepAlivePlayer.playing) return;
    await configureSpeechSession();
    final file = await _silentWav(const Duration(seconds: 10));
    await _keepAlivePlayer.pause();
    await _keepAlivePlayer.stop();
    mediaItem.add(
      MediaItem(id: file.path, title: '음성 준비 중', album: 'Langbat'),
    );
    await _keepAlivePlayer.setLoopMode(LoopMode.one);
    await _keepAlivePlayer.setVolume(1.0);
    await _keepAlivePlayer.setSpeed(1.0);
    await _keepAlivePlayer.setFilePath(file.path);
    final session = await AudioSession.instance;
    await session.setActive(true);
    _continuousSessionActive = true;
    _broadcastState();
    unawaited(_keepAlivePlayer.play());
  }

  Future<void> interrupt() async {
    _playbackGeneration += 1;
    await _player.stop();
    _broadcastState();
  }

  Future<File> _silentWav(Duration duration) async {
    final milliseconds = duration.inMilliseconds.clamp(1, 10000);
    final root = await _paths.generatedAudioRoot();
    final directory = Directory(p.join(root.path, 'silence'));
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, 'silence_$milliseconds.wav'));
    if (await file.exists() && await file.length() > 44) return file;

    const sampleRate = 8000;
    const channels = 1;
    const bitsPerSample = 16;
    final sampleCount = (sampleRate * milliseconds / 1000).ceil();
    final dataSize = sampleCount * channels * (bitsPerSample ~/ 8);
    final bytes = Uint8List(44 + dataSize);
    final data = ByteData.sublistView(bytes);

    void ascii(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        bytes[offset + i] = value.codeUnitAt(i);
      }
    }

    ascii(0, 'RIFF');
    data.setUint32(4, 36 + dataSize, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little);
    data.setUint16(22, channels, Endian.little);
    data.setUint32(24, sampleRate, Endian.little);
    data.setUint32(
      28,
      sampleRate * channels * (bitsPerSample ~/ 8),
      Endian.little,
    );
    data.setUint16(32, channels * (bitsPerSample ~/ 8), Endian.little);
    data.setUint16(34, bitsPerSample, Endian.little);
    ascii(36, 'data');
    data.setUint32(40, dataSize, Endian.little);

    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    if (await file.exists()) await file.delete();
    return temporary.rename(file.path);
  }

  void _broadcastState() {
    final playing = _continuousSessionActive || _player.playing;
    final processingState = _continuousSessionActive
        ? AudioProcessingState.ready
        : const {
            ProcessingState.idle: AudioProcessingState.idle,
            ProcessingState.loading: AudioProcessingState.loading,
            ProcessingState.buffering: AudioProcessingState.buffering,
            ProcessingState.ready: AudioProcessingState.ready,
            ProcessingState.completed: AudioProcessingState.completed,
          }[_player.processingState]!;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.stop,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1],
        processingState: processingState,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
      ),
    );
  }

  @override
  Future<void> play() async {
    if (onFlashcardCommand case final command?) {
      return command(TtsMediaCommand.play);
    }
    await beginContinuousSession();
    await _player.play();
  }

  @override
  Future<void> pause() async {
    if (onFlashcardCommand case final command?) {
      return command(TtsMediaCommand.pause);
    }
    await _pausePlayers();
  }

  Future<void> pausePlayback() async {
    _playbackGeneration += 1;
    await _pausePlayers();
  }

  Future<void> _pausePlayers() async {
    _continuousSessionActive = false;
    await _player.pause();
    await _keepAlivePlayer.pause();
    _broadcastState();
  }

  @override
  Future<void> stop() =>
      onFlashcardCommand?.call(TtsMediaCommand.stop) ?? stopPlayback();

  Future<void> stopPlayback() async {
    _playbackGeneration += 1;
    _continuousSessionActive = false;
    await _player.setLoopMode(LoopMode.off);
    await _player.stop();
    await _keepAlivePlayer.setLoopMode(LoopMode.off);
    await _keepAlivePlayer.stop();
    await super.stop();
  }
}
