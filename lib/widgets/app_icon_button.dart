import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Small icon button used for search / settings entry points.
///
/// [plain] renders a bare icon (used on the photo-like top bars of the new
/// prototype), while the default renders a soft circular surface.
/// [immersive] 用在画面之上（播放页）：半透明深色圆面 + 白色图标，不跟随
/// 主题。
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
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double size;
  final double iconSize;
  final bool plain;
  final bool immersive;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: plain
            ? Colors.transparent
            : immersive
            ? Colors.black.withValues(alpha: 0.36)
            : colors.surface,
        shape: CircleBorder(
          side: BorderSide(
            color: plain
                ? Colors.transparent
                : immersive
                ? Colors.white.withValues(alpha: 0.18)
                : colors.hairline,
            width: 0.8,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Icon(
                icon,
                size: iconSize,
                color: immersive ? Colors.white : colors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
