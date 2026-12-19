import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/tv_prefs.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/search_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';

void main() {
  const MethodChannel channel = MethodChannel('apexduanju/device');
  final List<String> calls = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call.method);
          return true;
        });
  });

  tearDown(() {
    tvControlModeNotifier.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> pumpSearch(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const SearchScreen(),
        ),
      ),
    );
    // autofocus 落焦与帧后调起各需一帧；同时推进 mock 热搜的延迟定时器。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  testWidgets('遥控模式进搜索页时强制调起系统键盘', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = true;

    await pumpSearch(tester);

    expect(calls, contains('showKeyboard'));
  });

  testWidgets('非遥控模式进搜索页不调起系统键盘', (
    WidgetTester tester,
  ) async {
    tvControlModeNotifier.value = false;

    await pumpSearch(tester);

    expect(calls, isNot(contains('showKeyboard')));
  });
}
