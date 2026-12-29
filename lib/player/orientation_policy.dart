import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:foldable/foldable.dart';

/// 全应用唯一的方向锁入口。
///
/// iPhone Duo 内屏与 iPad 不遵守方向请求：锁了只会让系统把应用缩放成
/// 小窗。因此这些窗口上一律不下发锁，只记住请求；回到能锁的窗口（合回
/// 外屏）再补发，外屏的表现与没展开过一样。
final OrientationPolicy orientationPolicy = OrientationPolicy();

class OrientationPolicy {
  /// 最近一次请求（空 = 不锁）。不能锁的窗口上也照记。
  List<DeviceOrientation> _wanted = const <DeviceOrientation>[];

  /// 系统里当前是否真有一把锁。
  bool _applied = false;

  /// 最近一次得知的铰链状态，由 [sync] 更新。
  HingeStatus _hinge = HingeStatus.unknown;

  /// 该窗口是否禁止锁方向。只管 iOS：安卓大屏沿用系统横屏路径。
  ///
  /// 铰链打开即内屏。内屏上的窗口不一定大：Split View 半屏宽 475pt，被
  /// 别的应用的画中画压矮后也会低于 600，所以不能只看尺寸。铰链数据比
  /// 窗口尺寸晚到，尺寸规则留作兜底，也覆盖 iPad。
  static bool neverLocks(
    Size window, {
    HingeStatus hinge = HingeStatus.unknown,
  }) =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS &&
      (window.shortestSide >= 600 ||
          hinge == HingeStatus.partiallyOpen ||
          hinge == HingeStatus.fullyOpen);

  /// [context] 所在窗口是否禁止锁方向（建立尺寸与铰链两项依赖）。
  static bool neverLocksOf(BuildContext context) => neverLocks(
    MediaQuery.sizeOf(context),
    hinge: DuoMediaQuery.statusOf(context),
  );

  /// 直接读视图而不是 MediaQuery：播放页 dispose 里也要用，彼时 context
  /// 已不能查依赖。
  static Size get _window {
    final FlutterView? view =
        WidgetsBinding.instance.platformDispatcher.implicitView;
    return view == null
        ? Size.zero
        : view.physicalSize / view.devicePixelRatio;
  }

  /// 按当前窗口与最近一次铰链状态，此刻是否禁止锁方向。
  bool get neverLocksNow => neverLocks(_window, hinge: _hinge);

  /// 请求方向；空列表表示放开。不能锁的窗口上只记不发。
  void request(List<DeviceOrientation> orientations) {
    _wanted = orientations;
    if (neverLocksNow) {
      _release();
      return;
    }
    _applied = orientations.isNotEmpty;
    SystemChrome.setPreferredOrientations(orientations);
  }

  /// 窗口或铰链变化后对齐系统状态：展开内屏放开遗留的锁，合回外屏把记住的
  /// 请求补发回去。状态没变时不产生通道调用。
  void sync({HingeStatus? hinge}) {
    _hinge = hinge ?? _hinge;
    if (neverLocksNow) {
      _release();
    } else if (!_applied && _wanted.isNotEmpty) {
      _applied = true;
      SystemChrome.setPreferredOrientations(_wanted);
    }
  }

  void _release() {
    if (_applied) {
      _applied = false;
      SystemChrome.setPreferredOrientations(const <DeviceOrientation>[]);
    }
  }

  /// 全局实例跨测试存活：上一个用例留下的锁与铰链状态要清掉。
  @visibleForTesting
  void debugReset() {
    _wanted = const <DeviceOrientation>[];
    _applied = false;
    _hinge = HingeStatus.unknown;
  }
}

/// 盯住窗口尺寸与铰链状态：挂在 MaterialApp.builder 内、折痕桥接之下，
/// 播放页关掉后仍然有效。
class OrientationPolicyScope extends StatefulWidget {
  const OrientationPolicyScope({super.key, required this.child, this.policy});

  final Widget child;

  /// 仅测试注入，默认用全局的 [orientationPolicy]。
  final OrientationPolicy? policy;

  @override
  State<OrientationPolicyScope> createState() => _OrientationPolicyScopeState();
}

class _OrientationPolicyScopeState extends State<OrientationPolicyScope> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 尺寸只为建立依赖，策略自己读视图；铰链状态只有这里拿得到。
    MediaQuery.sizeOf(context);
    (widget.policy ?? orientationPolicy).sync(
      hinge: DuoMediaQuery.statusOf(context),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
