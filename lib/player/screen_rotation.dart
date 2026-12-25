import 'package:flutter/material.dart';

/// 播放页桌面「旋转画面」的全局状态：0 = 不旋转，1 = 顺时针 90°，
/// 3 = 逆时针 90°。只影响当前会话，不做持久化（配合显示器物理竖放
/// 是临时场景， remembering 反而容易让下一部剧莫名歪着）。
///
/// 旋转必须包在 [MaterialApp.builder] 层、把整个 App 子树（含根
/// Navigator）一起转，而不是只转播放页：播放页的选集 / 清晰度 /
/// 倍速等弹层都走 `showModalBottomSheet` 的根导航器，只转播放页
/// 子树会漏掉它们，弹层会横着出现在物理竖放的屏幕上。播放页此时
/// 铺满全屏，转整个子树在视觉上与只转播放页等价。
final ValueNotifier<int> screenRotationTurns = ValueNotifier<int>(0);

/// 旋转按钮的提示文案：描述「下一步点下去会发生什么」。
String screenRotationTooltip(int turns) {
  switch (turns % 4) {
    case 1:
      return '旋转画面（逆时针）';
    case 3:
      return '还原画面方向';
    default:
      return '旋转画面（顺时针）';
  }
}

/// 包住整个 App：旋转生效时把子树转 [screenRotationTurns] 个直角，
/// 并把 MediaQuery 的尺寸换成转置后的——旋转子树里的布局与
/// `MediaQuery.sizeOf` 的消费方（弹幕区域、进度条、手势分区）要按
/// 「旋转后的虚拟屏幕」取值，否则按窗口原始宽高计算会错位。
class ScreenRotationScope extends StatelessWidget {
  const ScreenRotationScope({
    super.key,
    required this.child,
    this.rotateInsets = false,
  });

  final Widget child;

  /// 安卓伪横屏（issue #160）专用：连 MediaQuery 的 padding/viewPadding
  /// 一起按直角轮转（打孔屏/手势条的安全区在旋转后要落在正确的边），
  /// 且窗口本身已是横屏时不再转第二次——个别机型忽略竖屏锁时内容
  /// 会被转回竖着，必须让布局按窗口真实尺寸走。桌面维持原行为
  /// （只转 size，窗口横竖都不守卫），保持零影响。
  final bool rotateInsets;

  /// 顺时针 90° 的安全区轮转：旋转后子树的左缘来自窗口的上缘，
  /// 上缘来自窗口的左缘，右缘来自窗口的下缘，下缘来自窗口的右缘。
  /// 逆时针为其逆映射。
  static EdgeInsets _rotatedInsets(EdgeInsets insets, int quarter) {
    return switch (quarter) {
      1 => EdgeInsets.only(
        left: insets.top,
        top: insets.left,
        right: insets.bottom,
        bottom: insets.right,
      ),
      _ => EdgeInsets.only(
        left: insets.bottom,
        top: insets.right,
        right: insets.top,
        bottom: insets.left,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: screenRotationTurns,
      builder: (BuildContext context, int turns, Widget? rotated) {
        final Widget content = rotated ?? child;
        final int quarter = turns % 4;
        if (quarter == 0) {
          return content;
        }
        final MediaQueryData data = MediaQuery.of(context);
        final Size size = data.size;
        if (rotateInsets && size.width > size.height) {
          return content;
        }
        return MediaQuery(
          data: data.copyWith(
            size: Size(size.height, size.width),
            padding: rotateInsets
                ? _rotatedInsets(data.padding, quarter)
                : data.padding,
            viewPadding: rotateInsets
                ? _rotatedInsets(data.viewPadding, quarter)
                : data.viewPadding,
          ),
          child: RotatedBox(quarterTurns: quarter, child: content),
        );
      },
    );
  }
}
