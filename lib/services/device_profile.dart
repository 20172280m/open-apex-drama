import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 设备环境探测：目前只服务于「电视遥控模式」的默认值（issue #88）——
/// 区分安卓手机 / 平板（触屏）与安卓电视 / 盒子（遥控器）。
///
/// 判定用官方声明：Leanback 是 Android TV 认证设备的系统特性，杂牌盒子
/// 即使没过认证，`UiModeManager` 报的 TELEVISION 一般也兜得住；两者取 OR。
/// 三星 DeX 报 DESKTOP 不报 TELEVISION，手机接大屏不会误判。
const MethodChannel _deviceChannel = MethodChannel('apexduanju/device');

/// 设备支持的 ABI 列表（首个为首选 ABI）；非 Android 或通道不可用返回空。
Future<List<String>> deviceSupportedAbis() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return const <String>[];
  }
  try {
    final Object? abis = await _deviceChannel.invokeMethod<Object>(
      'supportedAbis',
    );
    if (abis is List) {
      return abis.whereType<String>().toList();
    }
    return const <String>[];
  } on MissingPluginException {
    return const <String>[];
  } on PlatformException {
    return const <String>[];
  }
}

/// 从设备 ABI 列表里挑更新包用的架构 token：64 位优先 `arm64-v8a`，
/// 只有 32 位时选 `armeabi-v7a`；都没有（如 x86 模拟器、非 Android）
/// 返回 null，由调用方走历史默认（arm64 包）。
String? preferredAndroidAbiToken(List<String> supportedAbis) {
  if (supportedAbis.contains('arm64-v8a')) {
    return 'arm64-v8a';
  }
  if (supportedAbis.contains('armeabi-v7a')) {
    return 'armeabi-v7a';
  }
  return null;
}

/// 便捷组合：查询设备 ABI 并直接给出更新包架构 token。
Future<String?> deviceAndroidAbiToken() async =>
    preferredAndroidAbiToken(await deviceSupportedAbis());

/// 当前是否安卓电视 / 盒子。桌面与 iOS 没有注册这个通道，一律 false。
Future<bool> detectTvEnvironment() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  try {
    final Object? isTv = await _deviceChannel.invokeMethod<Object>('isTv');
    return isTv == true;
  } on MissingPluginException {
    return false; // 通道没注册（老安装包 / 非电视壳）。
  } on PlatformException {
    return false; // 原生侧异常时不赌：按非电视处理。
  }
}
