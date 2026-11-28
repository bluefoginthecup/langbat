import 'package:flutter_test/flutter_test.dart';
import 'package:langbat/screens/main/study/flashcard/flashcard_reading.dart';

void main() {
  const example =
      'Si mañana hace buen tiempo, iremos temprano al mercado y compraremos fruta fresca.';
  final defaultSteps = const FlashcardReadingSettings().steps;
  final chunks = defaultSteps[1];

  test('new routines default to the three-part speaking template', () {
    expect(defaultSteps.map((step) => step.kind), [
      FlashcardReadingKind.sentence,
      FlashcardReadingKind.chunks,
      FlashcardReadingKind.sentence,
    ]);
    expect(defaultSteps.map((step) => step.repeat), [1, 3, 1]);
    expect(defaultSteps.map((step) => step.speed), everyElement(0.6));
    expect(defaultSteps.take(2).map((step) => step.afterGap), everyElement(5));
    expect(chunks.chunkCount, 3);
    expect(chunks.pieceGap, 5);
    expect(chunks.repeatGap, 5);
    final saved = FlashcardReadingSettings.fromJson(
      const FlashcardReadingSettings(
              steps: FlashcardReadingSettings.focusPreset)
          .toJson(),
    );
    expect(saved.steps.first.repeat, 10);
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
    expect(chunks.pieces('El edificio es antiguo.').length, 1);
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
