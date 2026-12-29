import 'package:flutter/material.dart';

import '../player/player_stage_layout.dart';
import '../theme/app_colors.dart';
import 'duo_layout.dart' show DuoStrip;

/// 播放页外框：画面窗格常驻，[panel] 按需出现在折痕另一侧。
///
/// [child] 始终位于同一个树位置，折叠、展开、收起面板都只改约束，播放器
/// 视图不会重新挂载。面板放在画面的手势层之外，滚动列表不会误触切集。
class PlayerStage extends StatelessWidget {
  const PlayerStage({
    super.key,
    required this.layout,
    required this.child,
    this.panel,
    this.strip,
  });

  final PlayerStageLayout layout;
  final Widget child;
  final Widget? panel;

  /// 竖栏里的操作栏（[DuoStrip]），压在最上层：分栏时竖栏归面板那半边，
  /// 放在画面窗格里够不着。
  final Widget? strip;

  @override
  Widget build(BuildContext context) {
    final MediaQueryData data = MediaQuery.of(context);
    final Widget? panel = this.panel;
    // 竖栏在左时左右互换：面板挨着竖栏，画面在折痕另一侧。
    final bool mirrored = layout.stripOnLeft;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          left: layout.stageLeft,
          right: layout.stageRight,
          child: MediaQuery(
            // 分栏时竖栏归面板那半边，画面窗格里没有水平安全区。
            data: panel == null
                ? data
                : data.copyWith(
                    size: layout.stage,
                    padding: data.padding.copyWith(left: 0, right: 0),
                  ),
            child: child,
          ),
        ),
        if (panel != null)
          Positioned.fill(
            key: const Key('player-episode-panel'),
            left: mirrored ? 0 : layout.stage.width,
            right: mirrored ? layout.stage.width : 0,
            child: ColoredBox(
              color: AppTokens.immersiveSurface,
              child: Padding(
                padding: EdgeInsets.only(
                  left: mirrored ? 0 : layout.creaseWidth,
                  right: mirrored ? layout.creaseWidth : 0,
                ),
                // 只留竖栏那一侧的安全区；折痕一侧的清掉，面板里的
                // SafeArea 才不会再缩进一次。
                child: MediaQuery.removePadding(
                  context: context,
                  removeLeft: !mirrored,
                  removeRight: mirrored,
                  child: SafeArea(child: panel),
                ),
              ),
            ),
          ),
        ?strip,
      ],
    );
  }
}

/// 常驻选集面板的标题行。弹层版的关闭键会 pop 当前路由，常驻时那就是
/// 播放页本身，所以单独一份：右侧按钮只收起面板。
class PlayerPanelHeader extends StatelessWidget {
  const PlayerPanelHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onCollapse,
  });

  final String title;
  final String subtitle;
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
      child: Row(
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: Colors.white.withValues(alpha: 0.48),
              ),
            ),
          ),
          IconButton(
            tooltip: '收起选集',
            onPressed: onCollapse,
            icon: Icon(
              Icons.last_page_rounded,
              size: 20,
              color: Colors.white.withValues(alpha: 0.72),
            ),
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
          ),
        ],
      ),
    );
  }
}
