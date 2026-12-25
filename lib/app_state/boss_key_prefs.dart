import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 老板键偏好（issue #159）：仅桌面端播放页生效。
///
/// 老板键 = Ctrl+Alt+B（播放页内由 CallbackShortcuts 响应；Windows /
/// macOS 另注册系统级全局热键，窗口隐藏后仍可再按一次恢复）。
/// 模式与 playback_prefs.dart 一致——全局 ValueNotifier + 启动加载 +
/// 写入即通知。
final ValueNotifier<bool> bossKeyEnabledNotifier = ValueNotifier<bool>(true);

/// 隐藏时自动暂停：默认开；关掉则隐藏期间声音继续（恢复时也不动播放状态）。
final ValueNotifier<bool> bossAutoStopNotifier = ValueNotifier<bool>(true);

const String _kBossKeyEnabledKey = 'bossKey.enabled.v1';
const String _kBossAutoStopKey = 'bossKey.autoStop.v1';

/// 启动时恢复老板键偏好（在 runApp 前调用）。
///
/// SharedPreferences 不可用（widget 测试 / 插件未注册）时降级为默认值。
Future<void> loadBossKeyPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    bossKeyEnabledNotifier.value = prefs.getBool(_kBossKeyEnabledKey) ?? true;
    bossAutoStopNotifier.value = prefs.getBool(_kBossAutoStopKey) ?? true;
  } catch (_) {
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
  }
}

/// 记住老板键总开关（播放页在下次进入时读取；设置页不在播放路由上）。
Future<void> saveBossKeyEnabled(bool enabled) async {
  bossKeyEnabledNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBossKeyEnabledKey, enabled);
  } catch (_) {
    // 落盘失败时仍沿用本次选择。
  }
}

/// 记住「隐藏时自动暂停」开关。
Future<void> saveBossAutoStop(bool enabled) async {
  bossAutoStopNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBossAutoStopKey, enabled);
  } catch (_) {
    // 落盘失败时仍沿用本次选择。
  }
}
