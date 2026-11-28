import 'package:flutter/material.dart';

import 'flashcard_reading.dart';

enum FlashcardStepAction { save, delete, addAfter, moveEarlier, moveLater }

typedef FlashcardStepEdit = ({
  FlashcardStepAction action,
  FlashcardReadingStep step,
});

class FlashcardStepEditor extends StatefulWidget {
  const FlashcardStepEditor({
    super.key,
    required this.initialStep,
    required this.index,
    required this.stepCount,
    this.isNew = false,
  });

  final FlashcardReadingStep initialStep;
  final int index;
  final int stepCount;
  final bool isNew;

  @override
  State<FlashcardStepEditor> createState() => _FlashcardStepEditorState();
}

class _FlashcardStepEditorState extends State<FlashcardStepEditor> {
  late var _step = widget.initialStep;

  void _update(FlashcardReadingStep step) => setState(() => _step = step);

  void _finish(FlashcardStepAction action) => Navigator.of(context)
      .pop<FlashcardStepEdit>((action: action, step: _step));

  @override
  Widget build(BuildContext context) {
    final words = _step.kind == FlashcardReadingKind.words;
    final chunks = _step.kind == FlashcardReadingKind.chunks;
    final last = widget.index >= widget.stepCount - 1;
    return FractionallySizedBox(
      heightFactor: 0.88,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.isNew
                          ? '읽기 단계 추가'
                          : '${widget.index + 1}단계 · ${_step.kind.label}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  FilledButton(
                    onPressed: () => _finish(FlashcardStepAction.save),
                    child: Text(widget.isNew ? '추가' : '저장'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                children: [
                  DropdownButtonFormField<FlashcardReadingKind>(
                    initialValue: _step.kind,
                    decoration: const InputDecoration(labelText: '읽기 방식'),
                    items: [
                      for (final kind in FlashcardReadingKind.values)
                        DropdownMenuItem(value: kind, child: Text(kind.label)),
                    ],
                    onChanged: (kind) {
                      if (kind != null && kind != _step.kind) {
                        _update(_step.copyWith(
                          kind: kind,
                          deviceVoice: kind == FlashcardReadingKind.words,
                        ));
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  ReadingValueSlider(
                    label: '반복 횟수',
                    value: _step.repeat.toDouble(),
                    min: 1,
                    max: 20,
                    tick: 1,
                    unit: '회',
                    onChanged: (v) =>
                        _update(_step.copyWith(repeat: v.round())),
                  ),
                  ReadingValueSlider(
                    label: '속도',
                    value: _step.speed,
                    min: 0.5,
                    max: 1.5,
                    tick: 0.1,
                    unit: '배',
                    onChanged: (v) => _update(_step.copyWith(speed: v)),
                  ),
                  if (words || chunks)
                    ReadingValueSlider(
                      label: words ? '단어 사이 간격' : '구간 사이 간격',
                      value: _step.effectivePieceGap,
                      min: words ? FlashcardReadingStep.minimumWordGap : 0,
                      max: 20,
                      tick: words ? 0.25 : 0.5,
                      unit: '초',
                      onChanged: (v) => _update(_step.copyWith(pieceGap: v)),
                    ),
                  if (chunks)
                    ReadingValueSlider(
                      label: '자동 분할 최대 구간 수',
                      value: _step.chunkCount.toDouble(),
                      min: 2,
                      max: 4,
                      tick: 1,
                      unit: '개',
                      onChanged: (v) =>
                          _update(_step.copyWith(chunkCount: v.round())),
                    ),
                  if (_step.repeat > 1)
                    ReadingValueSlider(
                      label: '반복 사이 간격',
                      value: _step.repeatGap,
                      min: 0,
                      max: 20,
                      unit: '초',
                      onChanged: (v) => _update(_step.copyWith(repeatGap: v)),
                    ),
                  if (!last)
                    ReadingValueSlider(
                      label: '다음 단계까지 간격',
                      value: _step.afterGap,
                      min: 0,
                      max: 20,
                      unit: '초',
                      onChanged: (v) => _update(_step.copyWith(afterGap: v)),
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('이 단계는 기기 음성 사용'),
                    value: _step.deviceVoice,
                    onChanged: (v) => _update(_step.copyWith(deviceVoice: v)),
                  ),
                  if (!widget.isNew) ...[
                    const Divider(),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        IconButton(
                          tooltip: '단계를 앞으로 이동',
                          onPressed: widget.index > 0
                              ? () => _finish(FlashcardStepAction.moveEarlier)
                              : null,
                          icon: const Icon(Icons.arrow_upward),
                        ),
                        IconButton(
                          tooltip: '단계를 뒤로 이동',
                          onPressed: last
                              ? null
                              : () => _finish(FlashcardStepAction.moveLater),
                          icon: const Icon(Icons.arrow_downward),
                        ),
                        TextButton(
                          onPressed: () =>
                              _finish(FlashcardStepAction.addAfter),
                          child: const Text('이 단계 뒤에 추가'),
                        ),
                        TextButton(
                          onPressed: widget.stepCount <= 1
                              ? null
                              : () => _finish(FlashcardStepAction.delete),
                          child: const Text('단계 삭제'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ReadingValueSlider extends StatelessWidget {
  const ReadingValueSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.unit,
    required this.onChanged,
    this.onChangeEnd,
    this.tick = 0.5,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String unit;
  final double tick;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final digits = tick == 0.25 ? 2 : (tick >= 1 ? 0 : 1);
    final display = '${value.toStringAsFixed(digits)}$unit';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label · $display'),
        Slider(
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: ((max - min) / tick).round(),
          label: display,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
      ],
    );
  }
}
