import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// iOS 上播放页的音量就是系统音量（走 apexduanju/volume 通道）：与实体
/// 音量键、控制中心是同一个值，播放器自身保持满音量。其他平台、以及通道
/// 不可用时，仍调播放器自身的音量（player_landscape_adjust_test.dart）。
void main() {
  const MethodChannel volumeChannel = MethodChannel('apexduanju/volume');
  const MethodChannel screenChannel = MethodChannel('apexduanju/screen');
  late List<FakePlatformPlayer> created;
  late List<double> systemSets;
  late double systemVolume;

  void mockVolumeChannel() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(volumeChannel, (MethodCall call) async {
          switch (call.method) {
            case 'getVolume':
              return systemVolume;
            case 'setVolume':
              final Map<dynamic, dynamic> args =
                  call.arguments as Map<dynamic, dynamic>;
              systemVolume = (args['value'] as num).toDouble();
              systemSets.add(systemVolume);
              return null;
            default:
              return null;
          }
        });
  }

  setUp(() {
    created = <FakePlatformPlayer>[];
    systemSets = <double>[];
    systemVolume = 0.6;
    landscapeVerticalGestureNotifier.value = kDefaultLandscapeVerticalGesture;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(screenChannel, (MethodCall call) async {
          return call.method == 'getBrightness' ? 0.5 : null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(volumeChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(screenChannel, null);
    });
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpPlayer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(
            drama: mockHero,
            environment: PlayerEnvironment(
              now: FakeClock().now,
              platformPlayerFactory: () {
                final FakePlatformPlayer player = FakePlatformPlayer();
                created.add(player);
                return player;
              },
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// 分步竖滑（单次大跳会被识别器当作越界抖动）。
  Future<void> verticalDrag(
    WidgetTester tester,
    Offset start,
    double dy,
  ) async {
    final TestGesture gesture = await tester.startGesture(start);
    const int steps = 10;
    for (int i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(0, dy / steps));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump();
  }

  List<double> playerVolumes() => created.single.calls
      .where((String c) => c.startsWith('volume:'))
      .map((String c) => double.parse(c.substring('volume:'.length)))
      .toList();

  /// 在 iOS 下跑 [body]；平台覆盖必须在测试体内复位。
  Future<void> onIos(Future<void> Function() body) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets('iOS：右半屏竖滑调的是系统音量，播放器自身保持满音量', (WidgetTester tester) async {
    await onIos(() async {
      mockVolumeChannel();
      await pumpPlayer(tester);

      // 系统音量 0.6，下滑约半个屏高（首步被手势阈值吃掉一截）。
      await verticalDrag(tester, const Offset(600, 200), 200);
      await tester.pump(const Duration(milliseconds: 100));

      expect(systemSets, isNotEmpty);
      expect(systemSets.last, closeTo(0.15, 0.06));
      expect(find.text('音量'), findsWidgets);
      expect(
        playerVolumes().where((double v) => v != 100),
        isEmpty,
        reason: '系统音量已经降了，播放器再降一次就是双重衰减',
      );
      await settle(tester);
    });
  });

  testWidgets('iOS：每次拖动都从当前系统音量起步（实体音量键随时会改它）', (WidgetTester tester) async {
    await onIos(() async {
      mockVolumeChannel();
      await pumpPlayer(tester);
      await verticalDrag(tester, const Offset(600, 200), 40);
      await settle(tester);
      expect(systemSets.last, lessThan(0.6));

      // 用户按实体键把音量调到了 0.9。
      systemSets.clear();
      systemVolume = 0.9;
      await verticalDrag(tester, const Offset(600, 200), 40);
      await tester.pump(const Duration(milliseconds: 100));
      expect(systemSets, isNotEmpty);
      expect(systemSets.first, greaterThan(0.75));
      await settle(tester);
    });
  });

  testWidgets('iOS：通道不可用时退回调播放器自身的音量', (WidgetTester tester) async {
    await onIos(() async {
      await pumpPlayer(tester);
      await verticalDrag(tester, const Offset(600, 200), 200);
      await tester.pump(const Duration(milliseconds: 100));

      expect(systemSets, isEmpty);
      expect(playerVolumes().last, closeTo(55, 5));
      await settle(tester);
    });
  });

  testWidgets('Android：仍调播放器自身的音量，不碰系统音量通道', (WidgetTester tester) async {
    mockVolumeChannel();
    await pumpPlayer(tester);
    await verticalDrag(tester, const Offset(600, 200), 200);
    await tester.pump(const Duration(milliseconds: 100));

    expect(systemSets, isEmpty);
    expect(playerVolumes().last, closeTo(55, 5));
    await settle(tester);
  });
}
