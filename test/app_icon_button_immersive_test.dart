import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('immersive 轻雾面：40 视觉圆面带毛玻璃，44 热区四角都能点中且具按钮语义', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    try {
      int taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Center(
              child: AppIconButton(
                icon: Icons.arrow_back_ios_new_rounded,
                tooltip: '返回',
                onPressed: () => taps++,
                size: 40,
                iconSize: 18,
                immersive: true,
                hitSize: 44,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final Finder tip = find.byTooltip('返回');
      final Finder backdrop = find.descendant(
        of: tip,
        matching: find.byType(BackdropFilter),
      );
      final Finder tint = find.descendant(
        of: backdrop,
        matching: find.byWidgetPredicate(
          (Widget w) =>
              w is ColoredBox && w.color == Colors.black.withValues(alpha: 0.32),
        ),
      );
      final Finder disc = find.descendant(
        of: tip,
        matching: find.byWidgetPredicate(
          (Widget w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      );
      expect(backdrop, findsOneWidget);
      expect(tint, findsOneWidget);
      expect(tester.getSize(disc), const Size(40, 40));
      expect(tester.getSize(tip), const Size(44, 44));
      expect(
        tester.getSize(find.descendant(of: tip, matching: find.byType(InkWell))),
        const Size(44, 44),
        reason: 'InkWell 自身尺寸就是 44，不是只有外层 SizedBox 撑大',
      );
      expect(
        tester.getSemantics(tip),
        matchesSemantics(
          isButton: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
          tooltip: '返回',
        ),
      );

      final Offset center = tester.getCenter(tip);
      await tester.tapAt(center);
      await tester.pump();
      expect(taps, 1);

      for (final Offset corner in const <Offset>[
        Offset(-20, -20),
        Offset(20, -20),
        Offset(-20, 20),
        Offset(20, 20),
      ]) {
        await tester.tapAt(center + corner);
        await tester.pump();
      }
      expect(taps, 5, reason: '40 圆面外、44 槽位内的四个角也必须触发返回');

      await tester.tapAt(center + const Offset(24, 24));
      await tester.pump();
      expect(taps, 5, reason: '44 热区之外不误触');
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('普通模式支持 hitSize：44 视觉圆面，48 方形热区边缘与四角均可点且具按钮语义', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    try {
      int taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Center(
              child: AppIconButton(
                icon: Icons.arrow_back_ios_new_rounded,
                tooltip: '返回',
                onPressed: () => taps++,
                size: 44,
                iconSize: 19,
                hitSize: 48,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final Finder tip = find.byTooltip('返回');
      final Finder disc = find.descendant(
        of: tip,
        matching: find.byWidgetPredicate(
          (Widget w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.getSize(disc), const Size(44, 44));
      expect(tester.getSize(tip), const Size(48, 48));
      expect(
        tester.getSemantics(tip),
        matchesSemantics(
          isButton: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
          tooltip: '返回',
        ),
      );

      final Offset center = tester.getCenter(tip);
      for (final Offset offset in const <Offset>[
        Offset(0, 23),
        Offset(-22, -22),
        Offset(22, 22),
      ]) {
        await tester.tapAt(center + offset);
        await tester.pump();
      }
      expect(taps, 3, reason: '44 圆面外、48 方形热区内的边缘与角落必须触发点击');

      await tester.tapAt(center + const Offset(26, 26));
      await tester.pump();
      expect(taps, 3, reason: '48 热区之外不误触');
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('非 immersive 的 AppIconButton 仍是原 40 圆面且无模糊层、四角可点', (
    WidgetTester tester,
  ) async {
    int taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Center(
            child: AppIconButton(
              icon: Icons.search_rounded,
              tooltip: '搜索',
              onPressed: () => taps++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final Finder tip = find.byTooltip('搜索');
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.getSize(tip), const Size(40, 40));
    final Offset center = tester.getCenter(tip);
    await tester.tapAt(center + const Offset(18, 18));
    await tester.pump();
    expect(taps, 1, reason: '40×40 方形热区四角不被圆形裁剪挡住');
  });

  testWidgets('详情页圆面返回键：40 视觉圆面、44 完整热区边缘可点且具按钮语义', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    try {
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
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DramaDetailScreen(drama: mockHero),
                      ),
                    ),
                    child: const Text('进详情'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('进详情'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      final Finder tip = find.byTooltip('返回');
      final Finder disc = find.descendant(
        of: tip,
        matching: find.byWidgetPredicate(
          (Widget w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      );
      expect(tester.getSize(disc), const Size(40, 40));
      expect(tester.getSize(tip), const Size(44, 44));
      expect(
        tester.getSemantics(tip),
        matchesSemantics(
          isButton: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
          tooltip: '返回',
        ),
      );

      // 点在 40pt 圆面外、44pt 热区边缘（距中心 21pt）。
      await tester.tapAt(tester.getCenter(tip) + const Offset(21, 0));
      await tester.pumpAndSettle();
      expect(find.byType(DramaDetailScreen), findsNothing);
      expect(find.text('进详情'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });
}
