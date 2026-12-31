import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('immersive 轻雾面：40 视觉圆面带毛玻璃，44 热区四角都能点中', (
    WidgetTester tester,
  ) async {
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
  });

  testWidgets('非 immersive 的 AppIconButton 仍是原 40 圆面且无模糊层', (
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

    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.getSize(find.byTooltip('搜索')), const Size(40, 40));
    await tester.tap(find.byTooltip('搜索'));
    await tester.pump();
    expect(taps, 1);
  });
}
