import 'package:flutter/material.dart';
import 'package:langbat/src/db/app_database.dart';
import 'package:langbat/src/repos/study_repository.dart';

import '../garden/garden_screen.dart';
import 'storybook_study_puzzle.dart';

class StudyHistoryScreen extends StatefulWidget {
  const StudyHistoryScreen(
      {super.key, this.repository, this.now = DateTime.now});

  final StudyRepository? repository;
  final DateTime Function() now;

  @override
  State<StudyHistoryScreen> createState() => _StudyHistoryScreenState();
}

class _StudyHistoryScreenState extends State<StudyHistoryScreen> {
  late final _repository = widget.repository ?? StudyRepository();
  late DateTime _selected = DateUtils.dateOnly(widget.now());
  late DateTime _month = DateTime(_selected.year, _selected.month);
  late Stream<List<FlashcardStudyDay>> _records =
      _repository.watchFlashcardStudyMonth(_month);
  bool _showPuzzle = true;

  void _showMonth(DateTime date) {
    setState(() {
      final month = DateTime(date.year, date.month);
      if (_month != month) {
        _month = month;
        _records = _repository.watchFlashcardStudyMonth(_month);
      }
      _selected = date;
    });
  }

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(widget.now());
    final chapter = StorybookChapter.forMonth(_month);
    final dayCount = DateUtils.getDaysInMonth(_month.year, _month.month);
    final canGoForward = _month.isBefore(DateTime(today.year, today.month));
    return Scaffold(
      appBar: AppBar(
        title: const Text('학습 기록'),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const GardenScreen()),
            ),
            icon: const Icon(Icons.park_outlined, size: 18),
            label: const Text('정원 보기'),
          ),
        ],
      ),
      body: StreamBuilder<List<FlashcardStudyDay>>(
        stream: _records,
        builder: (context, snapshot) {
          final rows = snapshot.connectionState == ConnectionState.waiting
              ? const <FlashcardStudyDay>[]
              : snapshot.data ?? const <FlashcardStudyDay>[];
          final markedDays = rows.map((row) => row.day).toSet();
          final selectedRows =
              rows.where((row) => row.day == studyDayKey(_selected)).toList();
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: '이전 달',
                        onPressed: () =>
                            _showMonth(DateTime(_month.year, _month.month - 1)),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: Text(
                          '${_month.year}년 ${_month.month}월',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        tooltip: '다음 달',
                        onPressed: canGoForward
                            ? () {
                                final next =
                                    DateTime(_month.year, _month.month + 1);
                                _showMonth(DateUtils.isSameMonth(next, today)
                                    ? today
                                    : next);
                              }
                            : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                      TextButton(
                        onPressed: () => _showMonth(today),
                        child: const Text('오늘'),
                      ),
                    ],
                  ),
                  if (chapter != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () =>
                            setState(() => _showPuzzle = !_showPuzzle),
                        icon: Icon(_showPuzzle
                            ? Icons.calendar_month_outlined
                            : Icons.extension_outlined),
                        label: Text(_showPuzzle ? '달력 보기' : '퍼즐 보기'),
                      ),
                    ),
                  if (chapter != null && _showPuzzle)
                    StorybookStudyPuzzle(
                      chapter: chapter,
                      month: _month,
                      selectedDay: _selected.day,
                      today: DateUtils.isSameMonth(_month, today)
                          ? today.day
                          : null,
                      revealedDays: {
                        for (var day = 1; day <= dayCount; day++)
                          if (markedDays.contains(studyDayKey(
                              DateTime(_month.year, _month.month, day))))
                            day,
                      },
                      onSelected: (day) => setState(() {
                        _selected = DateTime(_month.year, _month.month, day);
                      }),
                    )
                  else
                    _CalendarMonth(
                      month: _month,
                      today: today,
                      selected: _selected,
                      markedDays: markedDays,
                      onSelected: (date) => setState(() => _selected = date),
                    ),
                  const Divider(height: 24),
                  Text(
                    '${_selected.month}월 ${_selected.day}일',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (snapshot.hasError)
                    const Text('학습 기록을 불러오지 못했습니다.')
                  else if (snapshot.connectionState == ConnectionState.waiting)
                    const Center(child: CircularProgressIndicator())
                  else if (selectedRows.isEmpty)
                    const Text('이날의 플래시카드 학습 기록이 없어요.')
                  else
                    for (final row in selectedRows)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.headphones),
                        title: Text(row.setTitle),
                        subtitle: Text('완주 ${row.completedPasses}회 · 학습 '
                            '${_formatStudyTime(row.activeMilliseconds)}'),
                      ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _formatStudyTime(int milliseconds) {
    if (milliseconds > 0 && milliseconds < 1000) return '1초 미만';
    final elapsed = Duration(milliseconds: milliseconds);
    final minutes = elapsed.inMinutes.remainder(60);
    final seconds = elapsed.inSeconds.remainder(60);
    return [
      if (elapsed.inHours > 0) '${elapsed.inHours}시간',
      if (minutes > 0) '$minutes분',
      if (seconds > 0 || elapsed.inMinutes == 0) '$seconds초',
    ].join(' ');
  }
}

class _CalendarMonth extends StatelessWidget {
  const _CalendarMonth({
    required this.month,
    required this.today,
    required this.selected,
    required this.markedDays,
    required this.onSelected,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final Set<String> markedDays;
  final ValueChanged<DateTime> onSelected;
  static const _weekdays = ['일', '월', '화', '수', '목', '금', '토'];

  @override
  Widget build(BuildContext context) {
    final leading = month.weekday % 7;
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final color = Theme.of(context).colorScheme;
    return Column(
      children: [
        Row(
          children: [
            for (final weekday in _weekdays)
              Expanded(child: Center(child: Text(weekday))),
          ],
        ),
        GridView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisExtent: 46,
          ),
          itemCount: leading + days,
          itemBuilder: (context, index) {
            final day = index - leading + 1;
            if (day < 1) return const SizedBox.shrink();
            final date = DateTime(month.year, month.month, day);
            final active = date == selected;
            final recorded = markedDays.contains(studyDayKey(date));
            return Semantics(
              button: true,
              selected: active,
              label: '${month.month}월 $day일${recorded ? ', 학습 기록 있음' : ''}',
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Ink(
                  decoration: BoxDecoration(
                    color: active ? color.primaryContainer : null,
                    border:
                        date == today ? Border.all(color: color.primary) : null,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => onSelected(date),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ExcludeSemantics(child: Text('$day')),
                        SizedBox(
                          width: 4,
                          height: 4,
                          child: recorded
                              ? DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: color.primary,
                                    shape: BoxShape.circle,
                                  ),
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
