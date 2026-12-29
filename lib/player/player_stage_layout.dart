import 'package:flutter/widgets.dart';

/// 播放页在窗口里的分区方式。
enum PlayerStageMode {
  /// 画面与控制层铺满窗口（所有平台的常态）。
  single,

  /// Duo 内屏横向看竖屏剧：左画面、右选集。
  split,

  /// Duo 内屏竖向半折立在桌上：上半画面、下半控件。
  tabletop,
}

/// 播放页分区的几何计算，不碰 widget，便于单测。
///
/// 折痕固定穿过内屏正中，默认按 40pt 宽让位：系统的折痕区域比姿态晚到，
/// 等它会在半折瞬间先按错误位置排一帧。区域到了且确实穿过正中时，只把
/// 让位带加宽到它的范围（与 duo_fold.dart 同一规则），不会收窄。
@immutable
class PlayerStageLayout {
  const PlayerStageLayout({
    required this.window,
    this.mode = PlayerStageMode.single,
    this.canSplit = false,
    this.stripOnLeft = false,
    this.creaseStart,
    this.creaseEnd,
  });

  /// [portraitVideo] 为 null 表示片源尺寸未知，按单画面处理。
  factory PlayerStageLayout.resolve({
    required Size window,
    required bool duo,
    required bool partiallyFolded,
    required bool fullscreen,
    required bool? portraitVideo,
    required bool panelOpen,
    bool stripOnLeft = false,
    Iterable<Rect> foldRegions = const <Rect>[],
  }) {
    if (!duo || window.shortestSide < 600) {
      return PlayerStageLayout(window: window);
    }
    final bool landscape = window.width > window.height;
    // 让位带沿折叠方向的起止；只认方向相符且穿过窗口正中的区域，旋转前
    // 残留的旧数据不用。
    final double center = (landscape ? window.width : window.height) / 2;
    double start = center - creaseMargin;
    double end = center + creaseMargin;
    for (final Rect fold in foldRegions) {
      final double from = landscape ? fold.left : fold.top;
      final double to = landscape ? fold.right : fold.bottom;
      if ((landscape ? fold.width < fold.height : fold.height < fold.width) &&
          from <= center &&
          to >= center) {
        start = from < start ? from : start;
        end = to > end ? to : end;
      }
    }
    if (!landscape) {
      return PlayerStageLayout(
        window: window,
        mode: partiallyFolded
            ? PlayerStageMode.tabletop
            : PlayerStageMode.single,
        creaseStart: start,
        creaseEnd: end,
      );
    }
    final bool canSplit = !fullscreen && (portraitVideo ?? false);
    return PlayerStageLayout(
      window: window,
      canSplit: canSplit,
      mode: canSplit && panelOpen
          ? PlayerStageMode.split
          : PlayerStageMode.single,
      stripOnLeft: stripOnLeft,
      creaseStart: start,
      creaseEnd: end,
    );
  }

  /// 折痕两侧各让开的距离（division 区域默认按 40pt 宽）。
  static const double creaseMargin = 20;

  final Size window;
  final PlayerStageMode mode;

  /// 当前窗口与片源是否适合左右分栏（用户收起面板时仍为 true）。
  final bool canSplit;

  /// 竖栏在左侧（设备倒过来横放）。分栏随之左右互换：选集始终挨着竖栏，
  /// 画面始终在另一半，相对硬件的位置不变。
  final bool stripOnLeft;

  /// 折痕让位带的起止，沿折叠方向量（横向窗口是 x，竖向是 y）；为空时
  /// 取正中 ±[creaseMargin]。
  final double? creaseStart;
  final double? creaseEnd;

  bool get split => mode == PlayerStageMode.split;
  bool get tabletop => mode == PlayerStageMode.tabletop;

  double get _extent => tabletop ? window.height : window.width;
  double get _start => creaseStart ?? _extent / 2 - creaseMargin;
  double get _end => creaseEnd ?? _extent / 2 + creaseMargin;

  /// 折痕让位带的宽度。
  double get creaseWidth => _end - _start;

  /// 画面窗格左侧让出的宽度：竖栏在左时画面换到折痕右侧。
  double get stageLeft => split && stripOnLeft ? _end : 0;

  /// 画面窗格右侧让出的宽度。展平时同样按折痕对半分，这样折起与展平之间
  /// 没有任何元素移动（HIG：避免随折叠大幅改版）。
  double get stageRight => split && !stripOnLeft ? window.width - _start : 0;

  /// 画面窗格（含控制层与手势）的尺寸。
  Size get stage => Size(window.width - stageLeft - stageRight, window.height);

  /// 画面底部让出的高度：立放时画面只占折痕以上。
  double get videoBottom => tabletop ? window.height - _start : 0;

  /// 控件的起始高度：立放时整体落在折痕以下。
  double get controlsTop => tabletop ? _end : 0;

  /// 画面实际可用区域，弹幕按它定位。
  Size get videoArea => Size(stage.width, stage.height - videoBottom);
}
