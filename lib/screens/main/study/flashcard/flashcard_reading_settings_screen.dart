import 'package:flutter/material.dart';

import 'flashcard_reading.dart';
import 'flashcard_step_editor.dart';

typedef FlashcardReadingTemplate = ({
  List<FlashcardReadingStep> steps,
  double? cardGap,
});

class FlashcardReadingSettingsScreen extends StatelessWidget {
  const FlashcardReadingSettingsScreen({
    super.key,
    required this.settings,
    required this.templates,
    required this.onPreset,
    required this.onSaveTemplate,
    required this.onEditStep,
    required this.onAddStep,
    required this.onCardGap,
    required this.onCardGapSaved,
    required this.onRestartCard,
    required this.audioOptions,
    required this.studyOptions,
  });

  final FlashcardReadingSettings settings;
  final Map<String, FlashcardReadingTemplate> templates;
  final ValueChanged<FlashcardReadingTemplate> onPreset;
  final ValueChanged<String> onSaveTemplate;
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
    '기본': FlashcardReadingSettings.defaultPreset,
    '전체 → 뜻': [_front, _back],
    '구간 따라 말하기': FlashcardReadingSettings.shadowingPreset,
    '문장 분석': FlashcardReadingSettings.analysisPreset,
    '원문 10회 · 뜻 1회': FlashcardReadingSettings.focusPreset,
    '뒷면 → 앞면': [_back, _front],
    '앞면만': [_front],
    '뒷면만': [_back],
  };

  Future<void> _promptForTemplateName(BuildContext context) async {
    final form = GlobalKey<FormState>();
    var input = '';
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        void submit() {
          if (form.currentState!.validate()) {
            Navigator.of(dialogContext).pop(input.trim());
          }
        }

        return AlertDialog(
          title: const Text('재생 템플릿 저장'),
          content: Form(
            key: form,
            child: TextFormField(
              autofocus: true,
              maxLength: 30,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(labelText: '템플릿 이름'),
              onChanged: (value) => input = value,
              onFieldSubmitted: (_) => submit(),
              validator: (value) {
                final name = value?.trim() ?? '';
                if (name.isEmpty) return '템플릿 이름을 입력하세요.';
                if ([..._presets.keys, ...templates.keys].any(
                  (existing) => existing.toLowerCase() == name.toLowerCase(),
                )) {
                  return '이미 같은 이름의 템플릿이 있어요.';
                }
                return null;
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('취소'),
            ),
            FilledButton(onPressed: submit, child: const Text('저장')),
          ],
        );
      },
    );
    if (name != null && context.mounted) onSaveTemplate(name);
  }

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
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PopupMenuButton<FlashcardReadingTemplate>(
                    tooltip: '템플릿 선택',
                    onSelected: onPreset,
                    itemBuilder: (context) => [
                      for (final preset in _presets.entries)
                        PopupMenuItem(
                          value: (
                            steps: preset.value,
                            cardGap: preset.key == '기본'
                                ? FlashcardReadingSettings.defaultCardGap
                                : null,
                          ),
                          child: Text(preset.key),
                        ),
                      if (templates.isNotEmpty) ...[
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                          enabled: false,
                          child: Text('내 템플릿'),
                        ),
                        for (final template in templates.entries)
                          PopupMenuItem(
                            value: template.value,
                            child: Text(template.key),
                          ),
                      ],
                    ],
                    child: const Text('템플릿'),
                  ),
                  IconButton(
                    tooltip: '현재 순서를 템플릿으로 저장',
                    onPressed: () => _promptForTemplateName(context),
                    icon: const Icon(Icons.bookmark_add_outlined),
                  ),
                ],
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
