import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/theme_controller.dart';
import 'package:audiobook_reader/ui/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const keys = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(keys, (_) async => null));
  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(keys, null));

  Future<void> open(WidgetTester tester, Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    final settings = await SettingsService.load();
    final theme = await ThemeController.load();
    await tester.binding.setSurfaceSize(const Size(800, 4000));
    await tester.pumpWidget(MaterialApp(
        home: SettingsScreen(settings: settings, theme: theme)));
    await tester.pumpAndSettle();
  }

  testWidgets('shows Auto and this computer, and folds the cloud away',
      (tester) async {
    await open(tester, {});
    expect(find.text('Auto (recommended)'), findsOneWidget);
    expect(find.text('On this computer (Ollama)'), findsOneWidget);
    expect(find.text('Cloud AI'), findsOneWidget);
    expect(find.text('OpenAI'), findsNothing);
    expect(find.text('My own AI server'), findsNothing);

    await tester.tap(find.text('Cloud AI'));
    await tester.pumpAndSettle();
    expect(find.text('OpenAI'), findsOneWidget);
    expect(find.text('Groq'), findsNothing, reason: 'under More providers');
  });

  testWidgets('a provider in use is never folded away', (tester) async {
    await open(tester, {'provider_id': 'groq'});
    expect(find.text('Groq'), findsOneWidget);

    await open(tester, {'provider_id': 'local'});
    expect(find.text('My own AI server'), findsOneWidget);
  });
}
