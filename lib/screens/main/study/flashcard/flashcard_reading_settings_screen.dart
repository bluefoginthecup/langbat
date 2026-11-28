import 'package:flutter/material.dart';

import 'flashcard_reading.dart';

class FlashcardReadingSettingsScreen extends StatefulWidget {
  const FlashcardReadingSettingsScreen({
    super.key,
    required this.settings,
    required this.sentence,
    required this.hasCloudMeaningVoice,
    required this.onClose,
    this.onPrepareSegments,
  });

  final FlashcardReadingSettings settings;
  final String sentence;
  final bool hasCloudMeaningVoice;
  final ValueChanged<FlashcardReadingSettings> onClose;
  final Future<bool> Function()? onPrepareSegments;

  @override
  State<FlashcardReadingSettingsScreen> createState() =>
      _FlashcardReadingSettingsScreenState();
}

class _FlashcardReadingSettingsScreenState
    extends State<FlashcardReadingSettingsScreen> {
  late bool _enabled = widget.settings.enabled;
  late bool _cloudMeaning = widget.settings.cloudMeaning;
  late bool _cacheOnly = widget.settings.cacheOnly;
  late bool _autoPrepareSegments = widget.settings.autoPrepareSegments;
  late double _cardGap = widget.settings.cardGap;
  late List<FlashcardReadingStep> _steps = [...widget.settings.steps];
  bool _preparingSegments = false;
  bool _segmentsReady = false;
  late final _split = TextEditingController(
    text: widget.settings.splits[widget.sentence] ?? '',
  );

  @override
  void dispose() {
    _split.dispose();
    super.dispose();
  }

  void _applyPreset(List<FlashcardReadingStep> steps) {
    setState(() {
      _enabled = true;
      _steps = [...steps];
    });
  }

  void _save() {
    final split = _split.text.trim();
    if (split.isNotEmpty && !isValidFlashcardSplit(widget.sentence, split)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('원문은 그대로 두고 단어 사이에 /를 넣으세요.')),
      );
      return;
    }
    Navigator.of(context).pop();
  }

  void _saveOnClose() {
    final splits = {...widget.settings.splits};
    final split = _split.text.trim();
    if (split.isEmpty) {
      splits.remove(widget.sentence);
    } else if (isValidFlashcardSplit(widget.sentence, split)) {
      splits[widget.sentence] = split;
    }
    widget.onClose(FlashcardReadingSettings(
      enabled: _enabled,
      steps: _steps,
      cardGap: _cardGap,
      cloudMeaning: _cloudMeaning,
      cacheOnly: _cacheOnly,
      autoPrepareSegments: _autoPrepareSegments,
      splits: splits,
    ));
  }

  Future<void> _prepareSegments() async {
    final prepare = widget.onPrepareSegments;
    if (prepare == null || _preparingSegments || _cacheOnly) return;
    setState(() => _preparingSegments = true);
    String message;
    try {
      final ready = await prepare();
      if (!mounted) return;
      _segmentsReady = ready;
      message = ready
          ? '현재 카드의 단어·구간을 ElevenLabs 음성으로 읽을 수 있어요.'
          : '음성에 구간 정보가 없어 끊어읽기는 기기 음성을 사용합니다.';
    } catch (_) {
      if (!mounted) return;
      message = 'ElevenLabs 음성을 준비하지 못했습니다. 설정과 사용량을 확인하세요.';
    }
    setState(() => _preparingSegments = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _saveOnClose();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('고급 읽기 설정'),
          actions: [TextButton(onPressed: _save, child: const Text('저장'))],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            SwitchListTile(
              title: const Text('고급 읽기 사용'),
              subtitle: const Text('설정한 순서대로 읽습니다. 뒤로 가도 설정이 저장됩니다.'),
              value: _enabled,
              onChanged: (value) => setState(() => _enabled = value),
            ),
            SwitchListTile(
              title: const Text('ElevenLabs 저장 음성만 사용'),
              subtitle: const Text(
                'ElevenLabs가 켜져 있을 때 저장 음성이 없으면 기기 음성으로 읽습니다.',
              ),
              value: _cacheOnly,
              onChanged: (value) => setState(() => _cacheOnly = value),
            ),
            SwitchListTile(
              title: const Text('뜻도 ElevenLabs로 읽기'),
              subtitle: Text(widget.hasCloudMeaningVoice
                  ? '기본값은 기기 음성입니다.'
                  : 'ElevenLabs 뒷면 목소리를 먼저 설정하세요.'),
              value: _cloudMeaning,
              onChanged: widget.hasCloudMeaningVoice || _cloudMeaning
                  ? (value) => setState(() => _cloudMeaning = value)
                  : null,
            ),
            if (_enabled) ...[
              const Divider(),
              SwitchListTile(
                title: const Text('ElevenLabs 끊어읽기 자동 준비'),
                subtitle: Text(_cacheOnly
                    ? '저장 음성 전용 모드에서는 새로 합성하지 않습니다.'
                    : '단어·구간을 처음 읽을 때 구간 정보가 없으면 문장당 한 번 합성합니다.'),
                value: _autoPrepareSegments,
                onChanged: _cacheOnly
                    ? null
                    : (value) => setState(() => _autoPrepareSegments = value),
              ),
              if (!_autoPrepareSegments &&
                  widget.sentence.trim().split(RegExp(r'\s+')).length > 1 &&
                  _steps.any((step) =>
                      !step.deviceVoice &&
                      (step.kind == FlashcardReadingKind.words ||
                          step.kind == FlashcardReadingKind.chunks)))
                ListTile(
                  leading: const Icon(Icons.graphic_eq),
                  title: Text(_segmentsReady
                      ? '현재 카드의 끊어읽기 음성 준비됨'
                      : '현재 카드의 ElevenLabs 끊어읽기 준비'),
                  subtitle: Text(_cacheOnly
                      ? '준비하려면 저장 음성 전용 모드를 끄세요.'
                      : widget.onPrepareSegments == null
                          ? '학습 음성 설정에서 ElevenLabs를 켜세요.'
                          : '구간 정보가 없으면 이 문장만 한 번 합성합니다.'),
                  trailing: _preparingSegments
                      ? const SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : FilledButton.tonal(
                          onPressed: _cacheOnly ||
                                  _segmentsReady ||
                                  widget.onPrepareSegments == null
                              ? null
                              : _prepareSegments,
                          child: const Text('준비'),
                        ),
                ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () =>
                        _applyPreset(FlashcardReadingSettings.analysisPreset),
                    child: const Text('문장 분석'),
                  ),
                  OutlinedButton(
                    onPressed: () =>
                        _applyPreset(FlashcardReadingSettings.focusPreset),
                    child: const Text('원문 10회 · 뜻 1회'),
                  ),
                ],
              ),
              _slider('다음 카드까지', _cardGap, 0, 20, '초',
                  (value) => setState(() => _cardGap = value)),
              for (var i = 0; i < _steps.length; i++) _stepEditor(i),
              OutlinedButton.icon(
                onPressed: () =>
                    setState(() => _steps.add(const FlashcardReadingStep())),
                icon: const Icon(Icons.add),
                label: const Text('읽기 단계 추가'),
              ),
              if (widget.sentence.isNotEmpty &&
                  _steps.any(
                      (step) => step.kind == FlashcardReadingKind.chunks)) ...[
                const SizedBox(height: 16),
                _SplitField(
                  controller: _split,
                  sentence: widget.sentence,
                ),
              ],
            ],
          ],
        ),
      ));

  Widget _stepEditor(int index) {
    final step = _steps[index];
    final split = step.kind == FlashcardReadingKind.words ||
        step.kind == FlashcardReadingKind.chunks;
    void update(FlashcardReadingStep value) =>
        setState(() => _steps[index] = value);
    void move(int target) => setState(() {
          _steps.removeAt(index);
          _steps.insert(target, step);
        });

    return Card(
      key: ValueKey(index),
      child: ExpansionTile(
        title: Text('${index + 1}. ${step.kind.label} · ${step.repeat}회'),
        subtitle: step.kind == FlashcardReadingKind.words
            ? Text(step.deviceVoice ? '기기 음성' : 'ElevenLabs 설정 따름')
            : null,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          DropdownButtonFormField<FlashcardReadingKind>(
            key: ValueKey(step.kind),
            initialValue: step.kind,
            decoration: const InputDecoration(labelText: '읽기 방식'),
            items: [
              for (final kind in FlashcardReadingKind.values)
                DropdownMenuItem(value: kind, child: Text(kind.label)),
            ],
            onChanged: (kind) {
              if (kind != null && kind != step.kind) {
                update(step.copyWith(
                  kind: kind,
                  deviceVoice: kind == FlashcardReadingKind.words,
                ));
              }
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('이 단계는 기기 음성 사용'),
            subtitle: step.kind == FlashcardReadingKind.words
                ? const Text('문장 음원을 자르는 대신 각 단어를 따로 발음합니다.')
                : null,
            value: step.deviceVoice,
            onChanged: (value) => update(step.copyWith(deviceVoice: value)),
          ),
          _slider('반복', step.repeat.toDouble(), 1, 20, '회',
              (value) => update(step.copyWith(repeat: value.round())),
              increment: 1),
          _slider('속도', step.speed, 0.5, 1.5, '배',
              (value) => update(step.copyWith(speed: value)),
              increment: 0.1),
          if (split)
            _slider(
              step.kind == FlashcardReadingKind.words ? '단어 사이' : '조각 사이',
              step.effectivePieceGap,
              step.kind == FlashcardReadingKind.words
                  ? FlashcardReadingStep.minimumWordGap
                  : 0,
              20,
              '초',
              (value) => update(step.copyWith(pieceGap: value)),
              increment: step.kind == FlashcardReadingKind.words ? 0.25 : 0.5,
            ),
          if (step.kind == FlashcardReadingKind.chunks)
            _slider('자동 분할 개수', step.chunkCount.toDouble(), 2, 4, '개',
                (value) => update(step.copyWith(chunkCount: value.round())),
                increment: 1),
          _slider('반복 사이', step.repeatGap, 0, 20, '초',
              (value) => update(step.copyWith(repeatGap: value))),
          if (index < _steps.length - 1)
            _slider('다음 단계까지', step.afterGap, 0, 20, '초',
                (value) => update(step.copyWith(afterGap: value))),
          Row(
            children: [
              IconButton(
                tooltip: '위로 이동',
                onPressed: index > 0 ? () => move(index - 1) : null,
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                tooltip: '아래로 이동',
                onPressed:
                    index + 1 < _steps.length ? () => move(index + 1) : null,
                icon: const Icon(Icons.arrow_downward),
              ),
              const Spacer(),
              IconButton(
                tooltip: '단계 삭제',
                onPressed: _steps.length > 1
                    ? () => setState(() => _steps.removeAt(index))
                    : null,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    String unit,
    ValueChanged<double> onChanged, {
    double increment = 0.5,
  }) {
    final precision = increment == 0.25 ? 2 : (increment == 1 ? 0 : 1);
    final display = '${value.toStringAsFixed(precision)}$unit';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label · $display'),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: ((max - min) / increment).round(),
          label: display,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _SplitField extends StatelessWidget {
  const _SplitField({required this.controller, required this.sentence});

  final TextEditingController controller;
  final String sentence;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        minLines: 1,
        maxLines: 3,
        decoration: InputDecoration(
          labelText: '현재 문장 직접 분할',
          hintText: sentence,
          helperText: '원문 단어 사이에 /를 넣으세요. 비워두면 자동 분할합니다.',
          helperMaxLines: 2,
          suffixIcon: IconButton(
            tooltip: '원문 넣기',
            icon: const Icon(Icons.content_copy),
            onPressed: () => controller.text = sentence,
          ),
        ),
      );
}
