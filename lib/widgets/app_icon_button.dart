import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Small icon button used for search / settings entry points.
///
/// [plain] renders a bare icon (used on the photo-like top bars of the new
/// prototype), while the default renders a soft circular surface.
/// [immersive] 用在画面之上（播放页）：轻雾面毛玻璃圆面（12 模糊 + 黑 32%
/// 叠色 + 白 28% 描边）与白色图标，不跟随主题。
class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 40,
    this.iconSize = 20,
    this.plain = false,
    this.immersive = false,
    this.hitSize,
  }) : assert(hitSize == null || hitSize >= size);

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double size;
  final double iconSize;
  final bool plain;
  final bool immersive;

  /// 最小点击热区边长（默认等于 [size]，仅放大方形热区、不改视觉圆面）。
  final double? hitSize;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double extent = hitSize ?? size;
    // 视觉圆面在下、透明 Material + InkWell 铺满外层方形热区在上：
    // 1) 圆面外四角和扩大后的 hitSize 槽位都能点中，不被 CircleBorder 裁剪；
    // 2) 水波纹画在表面之上，不会被不透明圆面盖住；
    // 3) immersive 下的 BackdropFilter 不被默认 Material 包裹，避免模糊失效。
    return Semantics(
      container: true,
      button: true,
      child: Tooltip(
        message: tooltip,
        child: SizedBox.square(
          dimension: extent,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              immersive ? _buildImmersiveDisc() : _buildSurfaceDisc(colors),
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onPressed,
                    borderRadius: BorderRadius.circular(extent / 2),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSurfaceDisc(AppColors colors) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: plain ? Colors.transparent : colors.surface,
        shape: BoxShape.circle,
        border: plain ? null : Border.all(color: colors.hairline, width: 0.8),
      ),
      child: Center(
        child: Icon(icon, size: iconSize, color: colors.textPrimary),
      ),
    );
  }

  /// 毛玻璃层放在 ClipOval 下、半透明叠色放在模糊子层内：包进默认 Material
  /// 会隔着独立合成层抓不到背景，导致模糊静默失效。
  Widget _buildImmersiveDisc() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.28),
          width: 0.8,
        ),
      ),
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: ColoredBox(
            color: Colors.black.withValues(alpha: 0.32),
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: Icon(icon, size: iconSize, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
