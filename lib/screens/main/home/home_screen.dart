// langbat/lib/screens/main/home/home_screen.dart (Riverpod 방식)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:langarden_common/widgets/setting_screen.dart';

import '../account/account_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // onThemeChanged는 전역 상태 업데이트 메서드로 대체됩니다.
    return Scaffold(
      appBar: AppBar(title: const Text('홈')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ElevatedButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => SettingsScreen()),
              ),
              child: const Text('테마 설정'),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const AccountScreen()),
              ),
              child: const Text('계정'),
            ),
          ],
        ),
      ),
    );
  }
}
