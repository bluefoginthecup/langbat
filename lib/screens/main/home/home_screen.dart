import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:langarden_common/providers/theme_provider.dart';
import 'package:langbat/src/services/study_preferences.dart';

import '../account/account_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('홈')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.palette_outlined, color: colors.primary),
                  title: const Text('테마 설정'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                        builder: (_) => const _ThemeSettingsScreen()),
                  ),
                ),
                Divider(height: 1, indent: 56, color: colors.outlineVariant),
                ListTile(
                  leading: Icon(Icons.person_outline, color: colors.primary),
                  title: const Text('계정'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const AccountScreen()),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeSettingsScreen extends ConsumerWidget {
  const _ThemeSettingsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(themeModeProvider);
    const labels = {
      ThemeMode.system: '시스템 설정',
      ThemeMode.light: '라이트 모드',
      ThemeMode.dark: '다크 모드',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('테마 설정')),
      body: ListView(
        children: [
          for (final option in labels.entries)
            ListTile(
              title: Text(option.value),
              trailing: current == option.key ? const Icon(Icons.check) : null,
              onTap: () async {
                final prefs = await StudyPreferences.getInstance();
                final saved =
                    await prefs.setString('themeMode', option.key.name);
                if (saved && context.mounted) {
                  ref.read(themeModeProvider.notifier).setTheme(option.key);
                }
              },
            ),
        ],
      ),
    );
  }
}
