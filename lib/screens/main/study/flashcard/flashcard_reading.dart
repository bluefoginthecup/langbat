enum FlashcardReadingKind {
  sentence('전체 문장', '전체'),
  words('단어 읽기', '단어'),
  chunks('구간 읽기', '구간'),
  meaning('뒷면 뜻', '뜻');

  const FlashcardReadingKind(this.label, this.shortLabel);
  final String label;
  final String shortLabel;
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

  List<ReadingPiece> pieces(
    String text, {
    String? manualSplit,
    List<int>? boundaryOffsets,
  }) {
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
    final boundaries =
        boundaryOffsets ?? flashcardSplitOffsets(text, manualSplit);
    final ends = boundaries == null
        ? _automaticChunkEnds(words, chunkCount)
        : [
            for (var i = 0; i < words.length - 1; i++)
              if (boundaries.contains(words[i].end)) i + 1,
            words.length,
          ];
    var first = 0;
    final pieces = <ReadingPiece>[];
    for (final end in ends) {
      pieces.add(piece(first, end - 1));
      first = end;
    }
    return pieces;
  }
}

List<int> _automaticChunkEnds(List<RegExpMatch> words, int maxChunks) {
  final raw = words.map((match) => match.group(0)!).toList();
  final terms = raw
      .map((word) => word.toLowerCase().replaceAll(_edgePunctuation, ''))
      .toList();
  final ends = [0, words.length];
  while (ends.length <= maxChunks) {
    var bestIndex = -1;
    var bestPriority = 0;
    var bestMargin = 0;
    for (var segment = 1; segment < ends.length; segment++) {
      final start = ends[segment - 1];
      final end = ends[segment];
      // Keep short clauses intact once a stronger boundary has separated them.
      final allowPhraseBoundary = ends.length == 2 || end - start >= 8;
      var hasVerb = false;
      for (var i = start + 1; i <= end - 2; i++) {
        hasVerb |= _looksLikeFiniteVerb(terms[i - 1]);
        if (i == start + 1) continue;
        var priority = _boundaryPriority(raw, terms, i, end);
        if (priority == 0 &&
            allowPhraseBoundary &&
            _hasPhraseBoundary(terms, start, i, end, hasVerb)) {
          priority = 1;
        }
        final margin = (i - start < end - i) ? i - start : end - i;
        if (priority > bestPriority ||
            (priority == bestPriority && priority > 0 && margin > bestMargin)) {
          bestIndex = i;
          bestPriority = priority;
          bestMargin = margin;
        }
      }
    }
    if (bestIndex < 0) break;
    ends.add(bestIndex);
    ends.sort();
  }
  return ends.sublist(1);
}

final _edgePunctuation = RegExp(r'^[^a-záéíóúüñ0-9]+|[^a-záéíóúüñ0-9]+$');
final _sentenceEnd = RegExp(r'[.;:!?…][»”")\]]*$');
final _commaEnd = RegExp(r',[»”")\]]*$');
final _verbEnding = RegExp(
  r'^[a-záéíóúüñ]{2,}(?:aremos|eremos|iremos|arás|erás|irás|ará|erá|irá|arán|erán|irán|aría|ería|iría|aban|ábamos|íamos|aron|ieron|aste|iste|amos|emos|imos|ó)$',
);
const _abbreviations = {
  'sr',
  'sra',
  'srta',
  'dr',
  'dra',
  'ud',
  'uds',
  'etc',
  'pág',
  'núm',
};
const _clauseConnectors = {
  'y',
  'e',
  'o',
  'u',
  'ni',
  'pero',
  'sino',
  'aunque',
  'porque',
  'mientras',
};
const _verbForms = {
  'es',
  'son',
  'está',
  'están',
  'era',
  'eran',
  'será',
  'hay',
  'había',
  'ha',
  'han',
  'he',
  'hace',
  'hacen',
  'fue',
  'fueron',
  'va',
  'van',
  'voy',
  'vamos',
  'tiene',
  'tienen',
  'tengo',
  'puede',
  'pueden',
  'puedo',
  'quiere',
  'quieren',
  'quiero',
  'debe',
  'deben',
  'dice',
  'dicen',
  'dijo',
  'sabe',
  'saben',
  'acepta',
  'aceptan',
  'busca',
  'buscan',
  'come',
  'comen',
  'compra',
  'compran',
  'estudia',
  'estudian',
  'habla',
  'hablan',
  'lee',
  'leen',
  'llega',
  'llegan',
  'sale',
  'salen',
  'trabaja',
  'trabajan',
  'vende',
  'venden',
  'vive',
  'viven',
};
const _beforeVerb = {
  'yo',
  'tú',
  'él',
  'ella',
  'usted',
  'nosotros',
  'vosotros',
  'ellos',
  'ellas',
  'ustedes',
  'me',
  'te',
  'se',
  'nos',
  'os',
  'lo',
  'la',
  'los',
  'las',
  'le',
  'les',
  'no',
  'ya',
  'también',
  'luego',
  'después',
  'mañana',
  'entonces',
};

const _subjectPhraseStarts = {
  'el',
  'la',
  'los',
  'las',
  'un',
  'una',
  'unos',
  'unas',
  'mi',
  'mis',
  'tu',
  'tus',
  'su',
  'sus',
  'nuestro',
  'nuestra',
  'este',
  'esta',
  'estos',
  'estas',
  'ese',
  'esa',
  'esos',
  'esas',
};
const _predicatePrefix = {
  'me',
  'te',
  'se',
  'nos',
  'os',
  'lo',
  'la',
  'los',
  'las',
  'le',
  'les',
  'no',
  'ya',
  'también',
};
const _phraseOpeners = {
  'a',
  'al',
  'en',
  'con',
  'sin',
  'desde',
  'hasta',
  'durante',
  'para',
  'por',
};
final _infinitive = RegExp(r'^[a-záéíóúüñ]{2,}(?:ar|er|ir)(?:se)?$');

bool _looksLikeFiniteVerb(String term) =>
    _verbForms.contains(term) || _verbEnding.hasMatch(term);

bool _hasPhraseBoundary(
  List<String> terms,
  int start,
  int at,
  int end,
  bool hasVerb,
) {
  final before = terms[at - 1];
  final next = terms[at];
  // Don't leave an article, a preposition, or a verbal prefix at a cut.
  if (before.isEmpty ||
      next.isEmpty ||
      _subjectPhraseStarts.contains(before) ||
      _predicatePrefix.contains(before) ||
      _clauseConnectors.contains(before) ||
      _phraseOpeners.contains(before) ||
      before == 'de' ||
      before == 'del' ||
      before == 'que') {
    return false;
  }
  if (!hasVerb && _subjectPhraseStarts.contains(terms[start])) {
    var verb = at;
    while (verb < end && _predicatePrefix.contains(terms[verb])) {
      verb++;
    }
    return verb < end &&
        _looksLikeFiniteVerb(terms[verb]) &&
        !terms.getRange(start, at).contains('que');
  }
  return hasVerb &&
      at - start >= 3 &&
      _phraseOpeners.contains(next) &&
      !(next == 'a' && _infinitive.hasMatch(terms[at + 1]));
}

int _boundaryPriority(List<String> raw, List<String> terms, int i, int end) {
  final preceding = raw[i - 1];
  if (terms[i].isEmpty || terms[i - 1].isEmpty) return 0;
  if (_sentenceEnd.hasMatch(preceding) &&
      !_abbreviations.contains(terms[i - 1])) {
    return 4;
  }
  if (_commaEnd.hasMatch(preceding)) return 3;
  if (!_clauseConnectors.contains(terms[i])) return 0;

  // A conjunction between nouns is not a reading boundary. Look for a
  // likely finite verb near the start of the second clause instead.
  for (var j = i + 1; j < end && j <= i + 4; j++) {
    final term = terms[j];
    if (_looksLikeFiniteVerb(term)) return 2;
    if (!_beforeVerb.contains(term)) break;
  }
  return 0;
}

bool isValidFlashcardSplit(String text, String split) =>
    _manualChunkSizes(text, split) != null;

List<int>? flashcardSplitOffsets(String text, String? split) {
  final sizes = _manualChunkSizes(text, split);
  if (sizes == null) return null;
  final words = RegExp(r'\S+').allMatches(text).toList();
  var wordCount = 0;
  return [
    for (final size in sizes.take(sizes.length - 1))
      words[(wordCount += size) - 1].end,
  ];
}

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
    this.steps = defaultPreset,
    this.cardGap = defaultCardGap,
    this.cloudMeaning = false,
    this.cacheOnly = false,
    this.autoPrepareSegments = defaultAutoPrepareSegments,
    this.splits = const {},
    this.cardBoundaries = const {},
  });

  static const defaultCardGap = 3.0;
  static const defaultAutoPrepareSegments = true;
  static const defaultChunkStep = FlashcardReadingStep(
    kind: FlashcardReadingKind.chunks,
    repeat: 5,
    speed: 0.8,
    pieceGap: 5,
    repeatGap: 3,
    afterGap: 3,
    chunkCount: 4,
  );
  static const defaultPreset = [
    FlashcardReadingStep(speed: 0.8),
    FlashcardReadingStep(kind: FlashcardReadingKind.meaning),
    defaultChunkStep,
    FlashcardReadingStep(speed: 0.7),
  ];

  static const shadowingPreset = [
    FlashcardReadingStep(speed: 0.6, afterGap: 5),
    FlashcardReadingStep(
      kind: FlashcardReadingKind.chunks,
      repeat: 3,
      speed: 0.6,
      pieceGap: 5,
      repeatGap: 5,
      afterGap: 5,
      chunkCount: 3,
    ),
    FlashcardReadingStep(speed: 0.6),
  ];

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
  // A null entry opts out of a legacy override stored by sentence text.
  // An empty list is a manual choice to read the card as one piece.
  final Map<String, List<int>?> cardBoundaries;

  List<int>? manualBoundaries(String cardKey, String text) =>
      cardBoundaries.containsKey(cardKey)
          ? cardBoundaries[cardKey]
          : flashcardSplitOffsets(text, splits[text]);

  FlashcardReadingSettings withCardBoundaries(
    String cardKey,
    String text,
    List<int>? boundaries,
  ) {
    final updated = {...cardBoundaries};
    if (boundaries == null && !splits.containsKey(text)) {
      updated.remove(cardKey);
    } else {
      updated[cardKey] = boundaries;
    }
    return copyWith(cardBoundaries: updated);
  }

  FlashcardReadingSettings copyWith({
    bool? enabled,
    List<FlashcardReadingStep>? steps,
    double? cardGap,
    bool? cloudMeaning,
    bool? cacheOnly,
    bool? autoPrepareSegments,
    Map<String, List<int>?>? cardBoundaries,
  }) =>
      FlashcardReadingSettings(
        enabled: enabled ?? this.enabled,
        steps: steps ?? this.steps,
        cardGap: cardGap ?? this.cardGap,
        cloudMeaning: cloudMeaning ?? this.cloudMeaning,
        cacheOnly: cacheOnly ?? this.cacheOnly,
        autoPrepareSegments: autoPrepareSegments ?? this.autoPrepareSegments,
        splits: splits,
        cardBoundaries: cardBoundaries ?? this.cardBoundaries,
      );

  Map<String, Object> toJson() => {
        'enabled': enabled,
        'steps': steps.map((step) => step.toJson()).toList(),
        'cardGap': cardGap,
        'cloudMeaning': cloudMeaning,
        'cacheOnly': cacheOnly,
        'autoPrepareSegments': autoPrepareSegments,
        'splits': splits,
        'cardBoundaries': cardBoundaries,
      };

  factory FlashcardReadingSettings.fromJson(Map<String, dynamic> json) {
    final steps = (json['steps'] as List?)
        ?.map((value) => FlashcardReadingStep.fromJson(
              Map<String, dynamic>.from(value as Map),
            ))
        .toList();
    return FlashcardReadingSettings(
      enabled: json['enabled'] == true,
      steps: steps == null || steps.isEmpty ? defaultPreset : steps,
      cardGap: ((json['cardGap'] as num?)?.toDouble() ?? defaultCardGap)
          .clamp(0, 20)
          .toDouble(),
      cloudMeaning: json['cloudMeaning'] == true,
      cacheOnly: json['cacheOnly'] == true,
      autoPrepareSegments:
          json['autoPrepareSegments'] as bool? ?? defaultAutoPrepareSegments,
      splits: Map<String, String>.from((json['splits'] as Map?) ?? {}),
      cardBoundaries: (json['cardBoundaries'] as Map<String, dynamic>? ?? {})
          .map((key, value) => MapEntry(key, (value as List?)?.cast<int>())),
    );
  }
}
