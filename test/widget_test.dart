import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:langarden_common/providers/theme_provider.dart';
import 'package:langbat/main.dart';
import 'package:langbat/src/services/auth_service.dart';
import 'package:langbat/theme/langbat_theme.dart';

class _SignedOutAuth implements AuthService {
  @override
  User? get currentUser => null;

  @override
  Stream<User?> get userStream => Stream.value(null);

  @override
  bool get supportsGoogleSignIn => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('shows the login screen in the Langbat light theme',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(child: LangbatApp(authService: _SignedOutAuth())),
    );
    await tester.pumpAndSettle();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme, langbatLightTheme);
    expect(
      app.themeMode,
      ProviderScope.containerOf(tester.element(find.byType(LangbatApp)))
          .read(themeModeProvider),
    );
    expect(find.text('계정으로 계속하기'), findsOneWidget);
  });
}
