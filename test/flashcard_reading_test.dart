import 'package:flutter_test/flutter_test.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_reading.dart';

void main() {
  const example =
      'Si mañana hace buen tiempo, iremos temprano al mercado y compraremos fruta fresca.';
  const defaults = FlashcardReadingSettings();
  final defaultSteps = defaults.steps;
  final chunks = defaultSteps[2];

  test('new routines match the selected flashcard settings', () {
    expect(defaultSteps.map((step) => step.kind), [
      FlashcardReadingKind.sentence,
      FlashcardReadingKind.meaning,
      FlashcardReadingKind.chunks,
      FlashcardReadingKind.sentence,
    ]);
    expect(defaultSteps.map((step) => step.repeat), [1, 1, 5, 1]);
    expect(defaultSteps.map((step) => step.speed), [0.8, 1.0, 0.8, 0.7]);
    expect(defaultSteps.take(3).map((step) => step.afterGap), [1, 1, 3]);
    expect(chunks.chunkCount, 4);
    expect(chunks.pieceGap, 5);
    expect(chunks.repeatGap, 3);
    expect(defaults.cardGap, 3);
    expect(defaults.autoPrepareSegments, isTrue);
    expect(defaults.cloudMeaning, isFalse);
    expect(FlashcardReadingSettings.shadowingPreset[1].repeat, 3);
    final saved = FlashcardReadingSettings.fromJson(
      const FlashcardReadingSettings(
              steps: FlashcardReadingSettings.focusPreset,
              autoPrepareSegments: false)
          .toJson(),
    );
    expect(saved.steps.first.repeat, 10);
    expect(saved.autoPrepareSegments, isFalse);
  });

  test('automatic splits keep phrases together and preserve timing offsets',
      () {
    final pieces = chunks.pieces(example);
    expect(pieces.map((piece) => piece.text), [
      'Si mañana hace buen tiempo,',
      'iremos temprano al mercado',
      'y compraremos fruta fresca.',
    ]);
    for (final piece in pieces) {
      expect(example.substring(piece.start, piece.end), piece.text);
    }
    expect(chunks.pieces('Compramos pan y queso.').single.text,
        'Compramos pan y queso.');
    expect(chunks.pieces('Hace frío, así que vamos a casa.').map((p) => p.text),
        ['Hace frío,', 'así que vamos a casa.']);
    expect(chunks.pieces('El edificio es antiguo.').map((p) => p.text),
        ['El edificio', 'es antiguo.']);
    expect(chunks.pieces('El edificio se vende pronto.').map((p) => p.text),
        ['El edificio', 'se vende pronto.']);
    expect(
        chunks.pieces('Se aceptan reservas hasta las ocho.').map((p) => p.text),
        ['Se aceptan reservas', 'hasta las ocho.']);
    expect(
        chunks
            .pieces('La empresa va a contratar más gente.')
            .map((p) => p.text),
        ['La empresa', 'va a contratar más gente.']);
  });

  test('manual split overrides the suggested boundaries and count', () {
    final pieces = chunks.pieces(
      example,
      manualSplit: 'Si mañana hace buen tiempo, / '
          'iremos temprano al mercado y compraremos fruta fresca.',
    );
    expect(pieces.map((piece) => piece.text), [
      'Si mañana hace buen tiempo,',
      'iremos temprano al mercado y compraremos fruta fresca.',
    ]);
  });
}
