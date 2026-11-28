import 'package:flutter/material.dart';

import 'flashcard_reading.dart';
import 'flashcard_step_editor.dart';

class FlashcardReadingSettingsScreen extends StatelessWidget {
  const FlashcardReadingSettingsScreen({
    super.key,
    required this.settings,
    required this.onPreset,
    required this.onEditStep,
    required this.onAddStep,
    required this.onCardGap,
    required this.onCardGapSaved,
    required this.onRestartCard,
    required this.audioOptions,
    required this.studyOptions,
  });

  final FlashcardReadingSettings settings;
  final ValueChanged<List<FlashcardReadingStep>> onPreset;
  final ValueChanged<int> onEditStep;
  final VoidCallback onAddStep;
  final ValueChanged<double> onCardGap;
  final ValueChanged<double> onCardGapSaved;
  final VoidCallback onRestartCard;
  final List<Widget> audioOptions;
  final List<Widget> studyOptions;

  static const _front = FlashcardReadingStep();
  static const _back = FlashcardReadingStep(kind: FlashcardReadingKind.meaning);
  static const _presets = {
    '기본 루틴': FlashcardReadingSettings.defaultPreset,
    '구간 따라 말하기': FlashcardReadingSettings.shadowingPreset,
    '문장 분석': FlashcardReadingSettings.analysisPreset,
    '원문 10회 · 뜻 1회': FlashcardReadingSettings.focusPreset,
    '앞면 → 뒷면': [_front, _back],
    '뒷면 → 앞면': [_back, _front],
    '앞면만': [_front],
    '뒷면만': [_back],
  };

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('플래시카드 설정')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '읽기 루틴',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              trailing: PopupMenuButton<List<FlashcardReadingStep>>(
                tooltip: '프리셋 선택',
                onSelected: onPreset,
                itemBuilder: (context) => [
                  for (final preset in _presets.entries)
                    PopupMenuItem(value: preset.value, child: Text(preset.key)),
                ],
                child: const Text('프리셋'),
              ),
            ),
            for (var i = 0; i < settings.steps.length; i++)
              ListTile(
                title: Text('${i + 1}. ${settings.steps[i].kind.label}'),
                subtitle: Text(
                  '${settings.steps[i].repeat}회 · '
                  '${settings.steps[i].speed.toStringAsFixed(1)}배',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => onEditStep(i),
              ),
            TextButton.icon(
              onPressed: onAddStep,
              icon: const Icon(Icons.add),
              label: const Text('읽기 단계 추가'),
            ),
            ReadingValueSlider(
              label: '다음 카드까지 간격',
              value: settings.cardGap,
              min: 0,
              max: 20,
              unit: '초',
              onChanged: onCardGap,
              onChangeEnd: onCardGapSaved,
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.replay),
              title: const Text('이 카드 처음부터'),
              onTap: onRestartCard,
            ),
            ExpansionTile(
              key: const PageStorageKey('flashcard-voice-options'),
              title: const Text('음성'),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: audioOptions,
            ),
            ExpansionTile(
              key: const PageStorageKey('flashcard-study-options'),
              title: const Text('학습 및 화면'),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: studyOptions,
            ),
          ],
        ),
      );
}
