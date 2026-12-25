import 'package:apexduanju/app_state/boss_key_prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await loadBossKeyPrefs();
  });

  test('无存档时默认开启老板键且隐藏时自动暂停', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    bossKeyEnabledNotifier.value = false;
    bossAutoStopNotifier.value = false;

    await loadBossKeyPrefs();

    expect(bossKeyEnabledNotifier.value, isTrue);
    expect(bossAutoStopNotifier.value, isTrue);
  });

  test('开关保存后重新加载沿用', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    await saveBossKeyEnabled(false);
    await saveBossAutoStop(false);
    bossKeyEnabledNotifier.value = true;
    bossAutoStopNotifier.value = true;
    await loadBossKeyPrefs();

    expect(bossKeyEnabledNotifier.value, isFalse);
    expect(bossAutoStopNotifier.value, isFalse);
  });

  test('已有存档时按存档加载', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'bossKey.enabled.v1': false,
      'bossKey.autoStop.v1': true,
    });

    await loadBossKeyPrefs();

    expect(bossKeyEnabledNotifier.value, isFalse);
    expect(bossAutoStopNotifier.value, isTrue);
  });
}
