enum FlashcardReadingKind {
  sentence('앞면 전체 문장'),
  words('앞면 단어별'),
  chunks('앞면 구간별'),
  meaning('뒷면 뜻');

  const FlashcardReadingKind(this.label);
  final String label;
}

typedef ReadingPiece = ({String text, int start, int end});

class FlashcardReadingStep {
  static const minimumWordGap = 0.25;

  const FlashcardReadingStep({
    this.kind = FlashcardReadingKind.sentence,
    this.repeat = 1,
    this.speed = 1,
    this.pieceGap = 0.5,
    this.repeatGap = 1,
    this.afterGap = 1,
    this.chunkCount = 2,
    this.deviceVoice = false,
  });

  final FlashcardReadingKind kind;
  final int repeat;
  final double speed;
  final double pieceGap;
  final double repeatGap;
  final double afterGap;
  final int chunkCount;
  final bool deviceVoice;

  double get effectivePieceGap =>
      kind == FlashcardReadingKind.words && pieceGap < minimumWordGap
          ? minimumWordGap
          : pieceGap;

  FlashcardReadingStep copyWith({
    FlashcardReadingKind? kind,
    int? repeat,
    double? speed,
    double? pieceGap,
    double? repeatGap,
    double? afterGap,
    int? chunkCount,
    bool? deviceVoice,
  }) =>
      FlashcardReadingStep(
        kind: kind ?? this.kind,
        repeat: repeat ?? this.repeat,
        speed: speed ?? this.speed,
        pieceGap: pieceGap ?? this.pieceGap,
        repeatGap: repeatGap ?? this.repeatGap,
        afterGap: afterGap ?? this.afterGap,
        chunkCount: chunkCount ?? this.chunkCount,
        deviceVoice: deviceVoice ?? this.deviceVoice,
      );

  Map<String, Object> toJson() => {
        'kind': kind.name,
        'repeat': repeat,
        'speed': speed,
        'pieceGap': pieceGap,
        'repeatGap': repeatGap,
        'afterGap': afterGap,
        'chunkCount': chunkCount,
        'deviceVoice': deviceVoice,
      };

  factory FlashcardReadingStep.fromJson(Map<String, dynamic> json) {
    double number(String key, double fallback, double min, double max) =>
        ((json[key] as num?)?.toDouble() ?? fallback)
            .clamp(min, max)
            .toDouble();
    return FlashcardReadingStep(
      kind: FlashcardReadingKind.values.byName(json['kind'] as String),
      repeat: number('repeat', 1, 1, 20).round(),
      speed: number('speed', 1, 0.5, 1.5),
      pieceGap: number('pieceGap', 0.5, 0, 20),
      repeatGap: number('repeatGap', 1, 0, 20),
      afterGap: number('afterGap', 1, 0, 20),
      chunkCount: number('chunkCount', 2, 2, 4).round(),
      deviceVoice: json['deviceVoice'] == true,
    );
  }

  List<ReadingPiece> pieces(String text, {String? manualSplit}) {
    if (text.isEmpty) return [];
    final whole = (text: text, start: 0, end: text.length);
    if (kind == FlashcardReadingKind.sentence ||
        kind == FlashcardReadingKind.meaning) {
      return [whole];
    }
    final words = RegExp(r'\S+').allMatches(text).toList();
    if (words.length <= 1) return [whole];

    ReadingPiece piece(int first, int last) {
      final start = words[first].start;
      final end = words[last].end;
      return (text: text.substring(start, end), start: start, end: end);
    }

    if (kind == FlashcardReadingKind.words) {
      return [for (var i = 0; i < words.length; i++) piece(i, i)];
    }
    final counts = _manualChunkSizes(text, manualSplit);
    if (counts != null) {
      var first = 0;
      final pieces = <ReadingPiece>[];
      for (final count in counts) {
        pieces.add(piece(first, first + count - 1));
        first += count;
      }
      return pieces;
    }
    final count = chunkCount.clamp(1, words.length);
    return [
      for (var i = 0; i < count; i++)
        piece(
          (i * words.length / count).ceil(),
          ((i + 1) * words.length / count).ceil() - 1,
        ),
    ];
  }
}

bool isValidFlashcardSplit(String text, String split) =>
    _manualChunkSizes(text, split) != null;

List<int>? _manualChunkSizes(String text, String? split) {
  if (split == null || !split.contains('/')) return null;
  final spaces = RegExp(r'\s+');
  final chunks = split.split('/').map((chunk) => chunk.trim()).toList();
  if (chunks.any((chunk) => chunk.isEmpty) ||
      chunks.join(' ').replaceAll(spaces, ' ') !=
          text.trim().replaceAll(spaces, ' ')) {
    return null;
  }
  return [for (final chunk in chunks) chunk.split(spaces).length];
}

class FlashcardReadingSettings {
  const FlashcardReadingSettings({
    this.enabled = false,
    this.steps = analysisPreset,
    this.cardGap = 0.5,
    this.cloudMeaning = false,
    this.cacheOnly = false,
    this.autoPrepareSegments = false,
    this.splits = const {},
  });

  static const analysisPreset = [
    FlashcardReadingStep(),
    FlashcardReadingStep(
      kind: FlashcardReadingKind.words,
      repeat: 3,
      deviceVoice: true,
    ),
    FlashcardReadingStep(kind: FlashcardReadingKind.chunks, repeat: 2),
    FlashcardReadingStep(kind: FlashcardReadingKind.meaning),
  ];
  static const focusPreset = [
    FlashcardReadingStep(repeat: 10),
    FlashcardReadingStep(kind: FlashcardReadingKind.meaning),
  ];

  final bool enabled;
  final List<FlashcardReadingStep> steps;
  final double cardGap;
  final bool cloudMeaning;
  final bool cacheOnly;
  final bool autoPrepareSegments;
  final Map<String, String> splits;

  Map<String, Object> toJson() => {
        'enabled': enabled,
        'steps': steps.map((step) => step.toJson()).toList(),
        'cardGap': cardGap,
        'cloudMeaning': cloudMeaning,
        'cacheOnly': cacheOnly,
        'autoPrepareSegments': autoPrepareSegments,
        'splits': splits,
      };

  factory FlashcardReadingSettings.fromJson(Map<String, dynamic> json) {
    final steps = (json['steps'] as List?)
        ?.map((value) => FlashcardReadingStep.fromJson(
              Map<String, dynamic>.from(value as Map),
            ))
        .toList();
    return FlashcardReadingSettings(
      enabled: json['enabled'] == true,
      steps: steps == null || steps.isEmpty ? analysisPreset : steps,
      cardGap: ((json['cardGap'] as num?)?.toDouble() ?? 0.5)
          .clamp(0, 20)
          .toDouble(),
      cloudMeaning: json['cloudMeaning'] == true,
      cacheOnly: json['cacheOnly'] == true,
      autoPrepareSegments: json['autoPrepareSegments'] == true,
      splits: Map<String, String>.from((json['splits'] as Map?) ?? {}),
    );
  }
}
