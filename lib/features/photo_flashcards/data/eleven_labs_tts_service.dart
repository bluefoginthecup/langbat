import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'package:langbat/src/services/app_path_service.dart';

class GeneratedTtsAudio {
  final String relativePath;
  final String absolutePath;
  final ElevenLabsAlignment? alignment;
  final double synthesisSpeed;

  const GeneratedTtsAudio({
    required this.relativePath,
    required this.absolutePath,
    this.alignment,
    this.synthesisSpeed = 1,
  });
}

class ElevenLabsAlignment {
  final Map<int, Duration> _starts;
  final Map<int, Duration> _ends;
  final Map<int, int> _spaceEnds;
  final Map<int, int> _spaceStarts;

  const ElevenLabsAlignment._(
    this._starts,
    this._ends,
    this._spaceEnds,
    this._spaceStarts,
  );

  static ElevenLabsAlignment? parse(Object? raw, String text) {
    if (raw is! Map) return null;
    final characters = raw['characters'];
    final starts = raw['character_start_times_seconds'];
    final ends = raw['character_end_times_seconds'];
    if (characters is! List ||
        starts is! List ||
        ends is! List ||
        characters.length != starts.length ||
        characters.length != ends.length) {
      return null;
    }

    final decoded = StringBuffer();
    final startOffsets = <int, Duration>{};
    final endOffsets = <int, Duration>{};
    var offset = 0;
    var previousStart = 0.0;
    var previousEnd = 0.0;
    for (var i = 0; i < characters.length; i++) {
      final character = characters[i];
      final start = starts[i];
      final end = ends[i];
      if (character is! String ||
          character.isEmpty ||
          start is! num ||
          end is! num ||
          !start.isFinite ||
          !end.isFinite ||
          start < previousStart ||
          end < previousEnd ||
          end < start ||
          end > 3600) {
        return null;
      }
      decoded.write(character);
      startOffsets[offset] = Duration(microseconds: (start * 1000000).round());
      offset += character.length;
      endOffsets[offset] = Duration(microseconds: (end * 1000000).round());
      previousStart = start.toDouble();
      previousEnd = end.toDouble();
    }
    if (decoded.toString() != text) return null;
    final spaces = RegExp(r'\s+').allMatches(text).toList();
    return ElevenLabsAlignment._(
      startOffsets,
      endOffsets,
      {for (final space in spaces) space.start: space.end},
      {for (final space in spaces) space.end: space.start},
    );
  }

  ({Duration start, Duration end})? range(int startOffset, int endOffset) {
    final start = _starts[startOffset];
    final end = _ends[endOffset];
    if (start == null || end == null || end <= start) return null;
    return (start: start, end: end);
  }

  ({Duration start, Duration end})? segmentRange(
      int startOffset, int endOffset) {
    final spoken = range(startOffset, endOffset);
    if (spoken == null) return null;
    final previousEnd =
        startOffset == 0 ? Duration.zero : _ends[_spaceStarts[startOffset]];
    final nextStart = _starts[_spaceEnds[endOffset]];

    // Share at most half of a gap with each neighbor. A joined pronunciation
    // may have no gap, so keep its measured endpoints in that case.
    Duration padding(Duration gap, int maxMs) => Duration(
          microseconds: (gap.inMicroseconds ~/ 2).clamp(0, maxMs * 1000),
        );
    return (
      start: previousEnd == null
          ? spoken.start
          : spoken.start - padding(spoken.start - previousEnd, 40),
      end: nextStart == null
          ? spoken.end
          : spoken.end + padding(nextStart - spoken.end, 65),
    );
  }
}

class ElevenLabsTtsException implements Exception {
  final int statusCode;
  final String message;

  const ElevenLabsTtsException(this.statusCode, this.message);

  @override
  String toString() => 'ElevenLabsTtsException($statusCode): $message';
}

class ElevenLabsVoice {
  final String voiceId;
  final String name;
  final String category;

  const ElevenLabsVoice({
    required this.voiceId,
    required this.name,
    required this.category,
  });

  factory ElevenLabsVoice.fromJson(Map<String, dynamic> json) {
    return ElevenLabsVoice(
      voiceId: json['voice_id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Unnamed voice',
      category: json['category']?.toString() ?? '',
    );
  }

  String get label => category.isEmpty ? name : '$name ($category)';
}

class ElevenLabsSubscriptionUsage {
  final String tier;
  final int used;
  final int limit;
  final DateTime? resetsAt;

  const ElevenLabsSubscriptionUsage({
    required this.tier,
    required this.used,
    required this.limit,
    required this.resetsAt,
  });

  int get remaining => (limit - used).clamp(0, limit);

  factory ElevenLabsSubscriptionUsage.fromJson(Map<String, dynamic> json) {
    final resetUnix =
        (json['next_character_count_reset_unix'] as num?)?.toInt();
    return ElevenLabsSubscriptionUsage(
      tier: json['tier']?.toString() ?? '',
      used: (json['character_count'] as num?)?.toInt() ?? 0,
      limit: (json['character_limit'] as num?)?.toInt() ?? 0,
      resetsAt: resetUnix == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              resetUnix * 1000,
              isUtc: true,
            ).toLocal(),
    );
  }
}

class ElevenLabsTtsService {
  const ElevenLabsTtsService({
    this.paths = const AppPathService(),
    http.Client? client,
  }) : _client = client;

  final AppPathService paths;
  final http.Client? _client;
  static final Map<String, Future<GeneratedTtsAudio>> _inFlightGenerations = {};

  Future<GeneratedTtsAudio?> sentenceAudio({
    required String apiKey,
    required String voiceId,
    required String modelId,
    required String text,
    required String languageCode,
    required bool cacheOnly,
    Iterable<double> legacySpeeds = const [],
    bool prepareSegments = false,
  }) =>
      _resolveAudio(
        apiKey: apiKey,
        voiceId: voiceId,
        modelId: modelId,
        text: text,
        speed: 1,
        languageCode: languageCode,
        withTimestamps: true,
        cacheOnly: cacheOnly,
        legacySpeeds: legacySpeeds,
        prepareSegments: prepareSegments,
      );

  Future<GeneratedTtsAudio> generateAndStore({
    required String apiKey,
    required String voiceId,
    required String modelId,
    required String text,
    required double speed,
    required String languageCode,
  }) async =>
      (await _resolveAudio(
        apiKey: apiKey,
        voiceId: voiceId,
        modelId: modelId,
        text: text,
        speed: speed,
        languageCode: languageCode,
      ))!;

  Future<GeneratedTtsAudio?> _resolveAudio({
    required String apiKey,
    required String voiceId,
    required String modelId,
    required String text,
    required double speed,
    required String languageCode,
    bool withTimestamps = false,
    bool cacheOnly = false,
    Iterable<double> legacySpeeds = const [],
    bool prepareSegments = false,
  }) async {
    final cleanedApiKey = _cleanApiKey(apiKey);
    final cleanedVoiceId = voiceId.trim();
    final cleanedText = text.trim();
    if (!cacheOnly && cleanedApiKey.isEmpty) {
      throw ArgumentError('ElevenLabs API key is empty.');
    }
    if (cleanedVoiceId.isEmpty) {
      throw ArgumentError('ElevenLabs voice id is empty.');
    }
    if (cleanedText.isEmpty) {
      throw ArgumentError('TTS text is empty.');
    }

    final cleanedModelId =
        modelId.trim().isEmpty ? 'eleven_flash_v2_5' : modelId.trim();
    final cleanedLanguageCode = languageCode.trim();
    final normalizedSpeed = speed.clamp(0.7, 1.2).toDouble();
    String cacheKey(double audioSpeed) => sha256
        .convert(utf8.encode(jsonEncode({
          'provider': 'elevenlabs',
          'voiceId': cleanedVoiceId,
          'modelId': cleanedModelId,
          'text': cleanedText,
          'languageCode': cleanedLanguageCode,
          'speed': audioSpeed,
          'stability': 0.85,
          'similarityBoost': 0.65,
          'style': 0.0,
          'speakerBoost': true,
        })))
        .toString();
    final root = await paths.generatedAudioRoot();
    final cacheDir = Directory(p.join(root.path, 'elevenlabs_cache'));
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    File cacheFile(double speed) =>
        File(p.join(cacheDir.path, '${cacheKey(speed)}.mp3'));
    final originalFile = cacheFile(normalizedSpeed);
    // Keep the original MP3 available if preparing its replacement fails.
    final preparedFile = File(
        p.join(cacheDir.path, '${cacheKey(normalizedSpeed)}.segments.mp3'));
    bool hasAudio(File file) => file.existsSync() && file.lengthSync() > 0;
    if (withTimestamps && hasAudio(preparedFile)) {
      return _storedAudio(preparedFile, cleanedText, normalizedSpeed);
    }

    GeneratedTtsAudio? legacyAudio;
    for (final candidateSpeed in {normalizedSpeed, ...legacySpeeds}) {
      final candidate = cacheFile(candidateSpeed);
      if (await candidate.exists() && await candidate.length() > 0) {
        final audio =
            await _storedAudio(candidate, cleanedText, candidateSpeed);
        if (!prepareSegments || cacheOnly || audio.alignment != null) {
          return audio;
        }
        legacyAudio ??= audio;
      }
    }

    if (cacheOnly) return null;
    final file = withTimestamps ? preparedFile : originalFile;
    final generationKey =
        legacyAudio == null ? originalFile.path : preparedFile.path;
    final existingGeneration = _inFlightGenerations[generationKey];
    if (existingGeneration != null) return existingGeneration;
    // Another caller can finish while this caller checks older cache keys.
    if (hasAudio(preparedFile)) {
      return _storedAudio(preparedFile, cleanedText, normalizedSpeed);
    }
    if (legacyAudio == null && hasAudio(originalFile)) {
      return _storedAudio(originalFile, cleanedText, normalizedSpeed);
    }
    if (hasAudio(file)) {
      return _storedAudio(file, cleanedText, normalizedSpeed);
    }

    final generation = _downloadAndStore(
      file: file,
      apiKey: cleanedApiKey,
      voiceId: cleanedVoiceId,
      modelId: cleanedModelId,
      text: cleanedText,
      languageCode: cleanedLanguageCode,
      speed: normalizedSpeed,
      withTimestamps: withTimestamps,
    );
    _inFlightGenerations[generationKey] = generation;
    try {
      return await generation;
    } finally {
      if (identical(_inFlightGenerations[generationKey], generation)) {
        _inFlightGenerations.remove(generationKey);
      }
    }
  }

  Future<GeneratedTtsAudio> _storedAudio(
    File file,
    String text,
    double speed,
  ) async {
    ElevenLabsAlignment? alignment;
    try {
      final sidecar = File('${file.path}.alignment.json');
      if (await sidecar.exists()) {
        alignment = ElevenLabsAlignment.parse(
          jsonDecode(await sidecar.readAsString()),
          text,
        );
      }
    } on FormatException {
      // The MP3 remains usable if its optional timing data is damaged.
    } on FileSystemException {
      // The MP3 remains usable if its optional timing data is unavailable.
    }
    return GeneratedTtsAudio(
      relativePath: await paths.normalizeToRelativePath(file.path),
      absolutePath: file.path,
      alignment: alignment,
      synthesisSpeed: speed,
    );
  }

  Future<GeneratedTtsAudio> _downloadAndStore({
    required File file,
    required String apiKey,
    required String voiceId,
    required String modelId,
    required String text,
    required String languageCode,
    required double speed,
    required bool withTimestamps,
  }) async {
    final client = _client ?? http.Client();
    final shouldClose = _client == null;
    try {
      final uri = Uri.https(
        'api.elevenlabs.io',
        '/v1/text-to-speech/$voiceId${withTimestamps ? '/with-timestamps' : ''}',
      );
      final response = await client.post(
        uri,
        headers: {
          'xi-api-key': apiKey,
          'accept': withTimestamps ? 'application/json' : 'audio/mpeg',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'text': text,
          'model_id': modelId,
          'language_code': languageCode.isEmpty ? null : languageCode,
          'previous_text': languageCode == 'ko'
              ? '다음 문장을 또렷하고 자연스럽게 읽습니다.'
              : 'Lee la siguiente frase de forma clara y natural.',
          'next_text': '',
          'voice_settings': {
            'stability': 0.85,
            'similarity_boost': 0.65,
            'style': 0.0,
            'use_speaker_boost': true,
            'speed': speed,
          },
        }),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ElevenLabsTtsException(
          response.statusCode,
          response.body,
        );
      }

      var audioBytes = response.bodyBytes;
      Object? alignment;
      if (withTimestamps) {
        final payload = jsonDecode(response.body);
        audioBytes = base64Decode(payload['audio_base64'] as String);
        alignment = payload['alignment'];
        if (ElevenLabsAlignment.parse(alignment, text) == null) {
          alignment = payload['normalized_alignment'];
        }
      }
      if (audioBytes.isEmpty) throw const FormatException('Empty audio');

      final sidecar = File('${file.path}.alignment.json');
      try {
        if (await sidecar.exists()) await sidecar.delete();
        if (ElevenLabsAlignment.parse(alignment, text) != null) {
          await _writeAtomically(sidecar, utf8.encode(jsonEncode(alignment)));
        }
      } on FileSystemException {
        // Keep the paid audio even if optional timing metadata cannot be saved.
      }

      // Write atomically so an interrupted download can never become a valid
      // cache hit and cause a sentence to be replayed from a partial MP3.
      await _writeAtomically(file, audioBytes);
      return _storedAudio(file, text, speed);
    } finally {
      if (shouldClose) client.close();
    }
  }

  Future<void> _writeAtomically(File file, List<int> bytes) async {
    final temporaryFile = File('${file.path}.tmp');
    await temporaryFile.writeAsBytes(bytes, flush: true);
    await temporaryFile.rename(file.path);
  }

  Future<void> validateApiKey(String apiKey) async {
    final cleanedApiKey = _cleanApiKey(apiKey);
    if (cleanedApiKey.isEmpty) {
      throw ArgumentError('ElevenLabs API key is empty.');
    }

    final client = _client ?? http.Client();
    final shouldClose = _client == null;
    try {
      final response = await client.get(
        Uri.https('api.elevenlabs.io', '/v1/models'),
        headers: {
          'xi-api-key': cleanedApiKey,
          'accept': 'application/json',
        },
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ElevenLabsTtsException(response.statusCode, response.body);
      }
    } finally {
      if (shouldClose) client.close();
    }
  }

  Future<ElevenLabsSubscriptionUsage> fetchSubscriptionUsage(
    String apiKey,
  ) async {
    final cleanedApiKey = _cleanApiKey(apiKey);
    if (cleanedApiKey.isEmpty) {
      throw ArgumentError('ElevenLabs API key is empty.');
    }

    final client = _client ?? http.Client();
    final shouldClose = _client == null;
    try {
      final response = await client.get(
        Uri.https('api.elevenlabs.io', '/v1/user/subscription'),
        headers: {
          'xi-api-key': cleanedApiKey,
          'accept': 'application/json',
        },
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ElevenLabsTtsException(response.statusCode, response.body);
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException(
            'Invalid ElevenLabs subscription response.');
      }
      return ElevenLabsSubscriptionUsage.fromJson(decoded);
    } finally {
      if (shouldClose) client.close();
    }
  }

  Future<List<ElevenLabsVoice>> fetchVoices(String apiKey) async {
    final cleanedApiKey = _cleanApiKey(apiKey);
    if (cleanedApiKey.isEmpty) {
      throw ArgumentError('ElevenLabs API key is empty.');
    }

    final client = _client ?? http.Client();
    final shouldClose = _client == null;
    try {
      final response = await client.get(
        Uri.https('api.elevenlabs.io', '/v1/voices'),
        headers: {
          'xi-api-key': cleanedApiKey,
          'accept': 'application/json',
        },
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ElevenLabsTtsException(response.statusCode, response.body);
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return const [];
      final voices = decoded['voices'];
      if (voices is! List) return const [];

      return voices
          .whereType<Map>()
          .map((voice) => ElevenLabsVoice.fromJson(
                voice.cast<String, dynamic>(),
              ))
          .where((voice) => voice.voiceId.isNotEmpty)
          .toList(growable: false)
        ..sort((a, b) => a.name.compareTo(b.name));
    } finally {
      if (shouldClose) client.close();
    }
  }

  String _cleanApiKey(String value) {
    return value.replaceAll(RegExp(r'\s+'), '').trim();
  }
}
