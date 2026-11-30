import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

enum StorybookChapter {
  rescuePrologue('도냐 페파가 달려오다', 'november-pepa'),
  villagePrologue('겨울 마을의 불빛', 'december-intro'),
  coin('빗자루 끝의 은화', 'january-coin'),
  ribbon('빨간 리본', 'february-ribbon'),
  suitors('세 가지 노랫소리', 'march-suitors'),
  moonlight('달빛 아래 첫 데이트', 'april-moonlight'),
  wedding('정원의 결혼식', 'may-wedding'),
  soup('손님을 위한 수프', 'june-soup'),
  salt('소금을 사러 간 날', 'july-salt'),
  onion('황금빛 양파', 'august-onion'),
  birds('마을에 퍼진 울음', 'september-birds'),
  fountain('멈춘 분수와 깨진 물동이', 'october-fountain'),
  rescue('페레스를 구하러', 'november-rescue'),
  celebration('다시 흐르는 분수', 'december-celebration');

  const StorybookChapter(this.title, this._assetName);

  final String title;
  final String _assetName;
  String get assetPath => 'assets/study_calendar/$_assetName.webp';

  static StorybookChapter? forMonth(DateTime month) {
    final chapterIndex = (month.year - 2026) * 12 + month.month - 11;
    return chapterIndex >= 0 && chapterIndex < values.length
        ? values[chapterIndex]
        : null;
  }
}

class StorybookStudyPuzzle extends StatelessWidget {
  const StorybookStudyPuzzle({
    super.key,
    required this.chapter,
    required this.month,
    required this.revealedDays,
    required this.selectedDay,
    required this.today,
    required this.onSelected,
  });

  final StorybookChapter chapter;
  final DateTime month;
  final Set<int> revealedDays;
  final int selectedDay;
  final int? today;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final layout =
        _PuzzleLayout(DateUtils.getDaysInMonth(month.year, month.month));
    const artRatio = 1122 / 1402;
    final availableHeight = MediaQuery.sizeOf(context).height - 205;
    final maxWidth = (availableHeight * artRatio).clamp(225.0, 390.0);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    chapter.title,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${revealedDays.length} / ${layout.dayCount} 조각',
                  style: theme.textTheme.labelMedium,
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AspectRatio(
                aspectRatio: artRatio,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: colors.surfaceContainer),
                    if (revealedDays.isNotEmpty)
                      ClipPath(
                        key: const ValueKey('storybook-revealed-pieces'),
                        clipper: _RevealedPieces(layout, revealedDays),
                        child: Image(
                          image: AssetImage(chapter.assetPath),
                          fit: BoxFit.cover,
                          excludeFromSemantics: true,
                        ),
                      ),
                    IgnorePointer(
                      child: CustomPaint(
                        painter: _PuzzleLines(
                          layout: layout,
                          selectedDay: selectedDay,
                          line: colors.onSurface.withValues(alpha: 0.19),
                          highlight: colors.primary,
                          highlightBacking: colors.surface,
                        ),
                      ),
                    ),
                    Material(
                      type: MaterialType.transparency,
                      child: Column(
                        children: [
                          for (var row = 0; row < _PuzzleLayout.rows; row++)
                            Expanded(
                              child: Row(
                                children: [
                                  for (var col = 0;
                                      col < layout.columnsInRow(row);
                                      col++)
                                    Expanded(
                                      child: _dayButton(
                                        context,
                                        row * _PuzzleLayout.regularColumns +
                                            col +
                                            1,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dayButton(BuildContext context, int day) {
    final colors = Theme.of(context).colorScheme;
    final selected = day == selectedDay;
    final revealed = revealedDays.contains(day);
    return Semantics(
      button: true,
      selected: selected,
      label: '${month.month}월 $day일${revealed ? ', 학습 기록 있음' : ', 학습 기록 없음'}',
      onTap: () => onSelected(day),
      child: ExcludeSemantics(
        child: InkWell(
          onTap: () => onSelected(day),
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected
                    ? colors.primary
                    : revealed
                        ? colors.surface.withValues(alpha: 0.9)
                        : null,
                border: day == today ? Border.all(color: colors.primary) : null,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 25, minHeight: 25),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    '$day',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: selected ? colors.onPrimary : colors.onSurface,
                        ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RevealedPieces extends CustomClipper<Path> {
  const _RevealedPieces(this.layout, this.days);

  final _PuzzleLayout layout;
  final Set<int> days;

  @override
  Path getClip(Size size) => days.length == layout.dayCount
      ? (Path()..addRect(Offset.zero & size))
      : layout.pieces(size, days);

  @override
  bool shouldReclip(_RevealedPieces oldClipper) =>
      oldClipper.layout.dayCount != layout.dayCount ||
      !setEquals(oldClipper.days, days);
}

class _PuzzleLines extends CustomPainter {
  const _PuzzleLines({
    required this.layout,
    required this.selectedDay,
    required this.line,
    required this.highlight,
    required this.highlightBacking,
  });

  final _PuzzleLayout layout;
  final int selectedDay;
  final Color line;
  final Color highlight;
  final Color highlightBacking;

  @override
  void paint(Canvas canvas, Size size) {
    final seams = layout.pieces(
      size,
      Iterable.generate(layout.dayCount, (index) => index + 1),
    );
    final pen = Paint()..style = PaintingStyle.stroke;
    canvas.drawPath(seams, pen..color = line);
    final selected = layout.piece(size, selectedDay);
    canvas.drawPath(
        selected,
        pen
          ..color = highlightBacking
          ..strokeWidth = 3.5);
    canvas.drawPath(
        selected,
        pen
          ..color = highlight
          ..strokeWidth = 1.7);
  }

  @override
  bool shouldRepaint(_PuzzleLines oldDelegate) =>
      oldDelegate.layout.dayCount != layout.dayCount ||
      oldDelegate.selectedDay != selectedDay ||
      oldDelegate.line != line ||
      oldDelegate.highlight != highlight ||
      oldDelegate.highlightBacking != highlightBacking;
}

class _PuzzleLayout {
  const _PuzzleLayout(this.dayCount);

  final int dayCount;
  static const regularColumns = 5;
  static const rows = 6;
  static const _lastRow = rows - 1;

  int columnsInRow(int row) =>
      row == _lastRow ? dayCount - regularColumns * _lastRow : regularColumns;

  Path pieces(Size size, Iterable<int> days) {
    final path = Path();
    for (final day in days) {
      path.addPath(piece(size, day), Offset.zero);
    }
    return path;
  }

  Path piece(Size size, int day) {
    final row = math.min((day - 1) ~/ regularColumns, _lastRow);
    final column = day - 1 - row * regularColumns;
    final columns = columnsInRow(row);
    final width = size.width / columns;
    final height = size.height / rows;
    final tab = math.min(width, height) * 0.15;
    final rect = Rect.fromLTWH(column * width, row * height, width, height);
    final path = Path()..moveTo(rect.left, rect.top);
    double direction(int y, int x) => (x + y).isEven ? tab : -tab;

    // When the last row has a different number of pieces, the two rows share
    // a straight seam. The surrounding edges keep their interlocking tabs.
    final lastRowHasDifferentWidth = columnsInRow(_lastRow) != regularColumns;
    final straightTop =
        row == 0 || (row == _lastRow && lastRowHasDifferentWidth);
    final straightBottom =
        row == _lastRow || (row == _lastRow - 1 && lastRowHasDifferentWidth);

    _edge(path, rect.topLeft, rect.topRight,
        straightTop ? 0 : direction(row, column));
    _edge(path, rect.topRight, rect.bottomRight,
        column == columns - 1 ? 0 : direction(row, column + 1));
    _edge(path, rect.bottomRight, rect.bottomLeft,
        straightBottom ? 0 : -direction(row + 1, column));
    _edge(path, rect.bottomLeft, rect.topLeft,
        column == 0 ? 0 : -direction(row, column));
    return path..close();
  }
}

void _edge(Path path, Offset start, Offset end, double tab) {
  if (tab == 0) {
    path.lineTo(end.dx, end.dy);
    return;
  }
  final edge = end - start;
  final normal = Offset(-edge.dy, edge.dx) / edge.distance;
  Offset point(double t, double depth) =>
      start + edge * t + normal * (depth * tab);
  void line(double t) {
    final p = point(t, 0);
    path.lineTo(p.dx, p.dy);
  }

  void curve(Offset a, Offset b, Offset c) =>
      path.cubicTo(a.dx, a.dy, b.dx, b.dy, c.dx, c.dy);

  line(.32);
  curve(point(.39, 0), point(.43, 0), point(.41, .26));
  curve(point(.34, .95), point(.42, 1.1), point(.50, 1.1));
  curve(point(.58, 1.1), point(.66, .95), point(.59, .26));
  curve(point(.57, 0), point(.61, 0), point(.68, 0));
  line(1);
}
