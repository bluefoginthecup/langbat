import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart'; // Riverpod import
import 'package:firebase_core/firebase_core.dart';
import 'package:langbat/firebase_options.dart';
import 'package:langbat/screens/auth/launch_gate.dart';
import 'package:langbat/src/services/account_sync_service.dart';
import 'package:langbat/src/services/auth_service.dart';
import 'package:langbat/src/services/study_preferences.dart';
import 'screens/main/main_screen.dart';
import 'package:langarden_common/constants.dart';
import 'package:langarden_common/theme.dart';
import 'package:langarden_common/providers/theme_provider.dart';
import 'package:audio_service/audio_service.dart';
import 'package:langbat/services/audio_handler.dart';
import 'package:langbat/theme/langbat_theme.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _ignoreMacOSDebugKeyboardAssert();

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    debugPrint("Firebase initialized");
  } catch (e) {
    debugPrint("Firebase initialization error: $e");
  }

  if (!kIsWeb) {
    ttsBackgroundHandler = await AudioService.init<TTSBackgroundHandler>(
      builder: () => TTSBackgroundHandler(),
      config: AudioServiceConfig(
        androidNotificationChannelId: 'langbat.tts',
        androidNotificationChannelName: 'TTS Playback',
        androidNotificationOngoing: true,
      ),
    );
    await ttsBackgroundHandler!.configureSpeechSession();
  }

  final authService = AuthService();

  runApp(
    ProviderScope(
      child: LangbatApp(
        authService: authService,
      ),
    ),
  );
}

void _ignoreMacOSDebugKeyboardAssert() {
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    final stack = details.stack?.toString() ?? '';
    final isMacOSDebugKeyboardAssert = kDebugMode &&
        defaultTargetPlatform == TargetPlatform.macOS &&
        stack.contains('HardwareKeyboard._assertEventIsRegular');

    if (isMacOSDebugKeyboardAssert) {
      debugPrint('Ignored Flutter macOS debug keyboard assert.');
      return;
    }

    if (previousOnError != null) {
      previousOnError(details);
    } else {
      FlutterError.presentError(details);
    }
  };
}

class LangbatApp extends ConsumerWidget {
  final AuthService authService;

  const LangbatApp({
    super.key,
    required this.authService,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      navigatorKey: navigatorKey, // GlobalKey 할당
      title: AppConstants.appName,
      theme: langbatLightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      builder: (context, child) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque, // opaque 사용
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: child,
        );
      },
      home: LaunchGate(
        authService: authService,
        signedInBuilder: (_) => const _AccountTheme(child: MainScreen()),
      ),
    );
  }
}

class _AccountTheme extends ConsumerStatefulWidget {
  const _AccountTheme({required this.child});
  final Widget child;

  @override
  ConsumerState<_AccountTheme> createState() => _AccountThemeState();
}

class _AccountThemeState extends ConsumerState<_AccountTheme> {
  final _sync = AccountSyncService.current;

  @override
  void initState() {
    super.initState();
    _sync?.preferenceRevision.addListener(_load);
    _load();
  }

  Future<void> _load() async {
    final prefs = await StudyPreferences.getInstance(uid: _sync?.uid);
    final name = prefs.getString('themeMode');
    final mode =
        ThemeMode.values.where((mode) => mode.name == name).firstOrNull ??
            ThemeMode.system;
    if (mounted) ref.read(themeModeProvider.notifier).setTheme(mode);
  }

  @override
  void dispose() {
    _sync?.preferenceRevision.removeListener(_load);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
