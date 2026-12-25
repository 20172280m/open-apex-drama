import 'package:apexduanju/app_state/danmaku_prefs.dart';
import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/screens/playback_settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    playbackRateNotifier.value = kDefaultPlaybackRate;
    portraitControlsModeNotifier.value = kDefaultPortraitControlsMode;
    preferredDefinitionNotifier.value = '';
    autoPlayNotifier.value = true;
    danmakuEnabledNotifier.value = true;
    danmakuSettingsNotifier.value = const DanmakuSettings();
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const PlaybackSettingsScreen()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('默认倍速点选后写入全局偏好并落盘', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(find.text('默认倍速'), findsOneWidget);
    expect(find.text('1x'), findsOneWidget);

    await tester.tap(find.text('默认倍速'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.5x'));
    await tester.pumpAndSettle();

    expect(playbackRateNotifier.value, 1.5);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('playback.rate.v1'), 1.5);
  });

  testWidgets('4x、5x、6x 均可在短窗口中选中并落盘', (WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await pumpScreen(tester);
    final SharedPreferences prefs = await SharedPreferences.getInstance();

    for (final int rate in <int>[4, 5, 6]) {
      await tester.tap(find.text('默认倍速'));
      await tester.pumpAndSettle();
      expect(find.text('2.5x'), findsOneWidget);
      expect(find.text('3x'), findsOneWidget);
      final Finder option = find.text('${rate}x');
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();

      expect(playbackRateNotifier.value, rate.toDouble());
      expect(prefs.getDouble('playback.rate.v1'), rate.toDouble());
    }
  });

  testWidgets('默认清晰度可改为指定档位并记住', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(find.text('自动'), findsOneWidget);
    await tester.tap(find.text('默认清晰度'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1080p'));
    await tester.pumpAndSettle();

    expect(preferredDefinitionNotifier.value, '1080p');
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('playback.definition.v1'), '1080p');
  });

  testWidgets('自动连播开关写入全局偏好', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    expect(autoPlayNotifier.value, isFalse);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('playback.autoPlay.v1'), isFalse);
  });

  testWidgets('弹幕字号档位与播放页面板共用同一份设置', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.ensureVisible(find.text('大'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('大'));
    await tester.pumpAndSettle();

    expect(danmakuSettingsNotifier.value.fontSize, 19);
  });

  test('新偏好启动加载时恢复，脏值回落默认', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'playback.autoPlay.v1': false,
      'playback.definition.v1': '720p',
      'playback.portraitControls.v1': 'alwaysVisible',
    });
    await loadPlaybackPrefs();
    expect(autoPlayNotifier.value, isFalse);
    expect(preferredDefinitionNotifier.value, '720p');
    expect(
      portraitControlsModeNotifier.value,
      PortraitControlsMode.alwaysVisible,
    );

    SharedPreferences.setMockInitialValues(<String, Object>{
      'playback.portraitControls.v1': 'bogus',
    });
    await loadPlaybackPrefs();
    expect(
      portraitControlsModeNotifier.value,
      kDefaultPortraitControlsMode,
    );

    SharedPreferences.setMockInitialValues(<String, Object>{});
    await loadPlaybackPrefs();
    expect(autoPlayNotifier.value, isTrue);
    expect(preferredDefinitionNotifier.value, '');
    expect(playbackRateNotifier.value, kDefaultPlaybackRate);
  });

  test('竖屏控制栏档位可写入全局偏好并落盘', () async {
    await savePortraitControlsMode(PortraitControlsMode.pauseWithControls);

    expect(
      portraitControlsModeNotifier.value,
      PortraitControlsMode.pauseWithControls,
    );
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('playback.portraitControls.v1'),
        'pauseWithControls');
    expect(PortraitControlsMode.pauseWithControls.label, '单击暂停并出现');
  });
}
