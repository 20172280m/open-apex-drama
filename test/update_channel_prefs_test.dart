import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/app_state/update_channel_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    updateChannelNotifier.value = UpdateChannel.prerelease;
  });

  test('无落盘值时默认通道是 prerelease', () async {
    updateChannelNotifier.value = UpdateChannel.stable;
    await loadUpdateChannel();
    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
    expect(UpdateChannel.parse(null), UpdateChannel.prerelease);
  });

  test('saveUpdateChannel 更新 notifier 并落盘', () async {
    await saveUpdateChannel(UpdateChannel.prerelease);
    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('update.channel.v1'), 'prerelease');
  });

  test('重启后 loadUpdateChannel 读回持久化值', () async {
    await saveUpdateChannel(UpdateChannel.prerelease);
    // 模拟重启：重置内存态后再加载。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.v1': 'prerelease',
    });
    updateChannelNotifier.value = UpdateChannel.stable;
    await loadUpdateChannel();
    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
  });

  test('持久化了非法值时回落默认的 prerelease', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.v1': 'bogus',
    });
    await loadUpdateChannel();
    expect(updateChannelNotifier.value, UpdateChannel.prerelease);
  });

  test('显式选过 stable 后重启仍是 stable，不被新默认覆盖', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.channel.v1': 'stable',
    });
    await loadUpdateChannel();
    expect(updateChannelNotifier.value, UpdateChannel.stable);
  });
}
