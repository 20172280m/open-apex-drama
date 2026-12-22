import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/app_state/update_channel_prefs.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    updateChannelNotifier.value = UpdateChannel.prerelease;
  });

  Future<void> pumpSettings(WidgetTester tester) async {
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
          theme: AppTheme.light,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('设置页展示更新通道入口，默认预发布且带箭头', (WidgetTester tester) async {
    await pumpSettings(tester);
    await tester.scrollUntilVisible(
      find.text('更新通道'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('更新通道'), findsOneWidget);
    expect(find.text('预发布'), findsWidgets);
    // 入口行必须有 chevron，否则看起来不可点击（trailing 会替换默认箭头）。
    final Finder tile = find.ancestor(
      of: find.text('更新通道'),
      matching: find.byType(InkWell),
    );
    expect(
      find.descendant(
        of: tile,
        matching: find.byIcon(Icons.chevron_right_rounded),
      ),
      findsOneWidget,
    );
  });

  testWidgets('切换到预发布后 notifier 更新且入口文案变化', (WidgetTester tester) async {
    updateChannelNotifier.value = UpdateChannel.stable;
    await pumpSettings(tester);
    await tester.scrollUntilVisible(
      find.text('更新通道'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新通道'));
    await tester.pumpAndSettle();

    // 弹出的选择框里两项带说明文案。
    expect(find.text('预发布更新更及时，稳定更稳定'), findsOneWidget);
    await tester.tap(find.text('预发布').last);
    await tester.pumpAndSettle();

    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
    // 入口右侧摘要应显示当前通道。
    expect(find.text('预发布'), findsWidgets);
  });
}
