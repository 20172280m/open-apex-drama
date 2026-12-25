import 'package:apexduanju/app_state/boss_key_prefs.dart';
import 'package:apexduanju/screens/playback_settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/setting_tile.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder _switchFor(String title) => find.descendant(
  of: find.widgetWithText(SettingTile, title),
  matching: find.byType(Switch),
);

Future<void> _runDesktopSettingsTest(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.light, home: const PlaybackSettingsScreen()),
  );
  await tester.pumpAndSettle();

  expect(find.text('老板键'), findsWidgets);
  await tester.ensureVisible(_switchFor('老板键'));
  await tester.pumpAndSettle();
  await tester.tap(_switchFor('老板键'));
  await tester.pumpAndSettle();
  expect(bossKeyEnabledNotifier.value, isFalse);

  await tester.ensureVisible(_switchFor('隐藏时自动暂停'));
  await tester.pumpAndSettle();
  await tester.tap(_switchFor('隐藏时自动暂停'));
  await tester.pumpAndSettle();
  expect(bossAutoStopNotifier.value, isFalse);

  final SharedPreferences prefs = await SharedPreferences.getInstance();
  expect(prefs.getBool('bossKey.enabled.v1'), isFalse);
  expect(prefs.getBool('bossKey.autoStop.v1'), isFalse);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
  });

  tearDown(() {
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
  });

  testWidgets('桌面下老板键与自动暂停开关可切换并落盘', (WidgetTester tester) async {
    // foundation 不变量检查先于 addTearDown，必须在用例体内复位。
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await _runDesktopSettingsTest(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('非桌面平台不展示老板键分区', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const PlaybackSettingsScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.text('老板键'), findsNothing);
    expect(find.text('隐藏时自动暂停'), findsNothing);
  });
}
