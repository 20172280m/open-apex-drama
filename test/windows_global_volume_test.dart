import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Windows 全局统一音量：
/// - 在播放页调音量/静音后，退出该剧换新剧、重启应用、切到「看剧」流全部沿用；
/// - 非 Windows 平台（如 macOS / Android）不读写该偏好，保持原行为。
void main() {
  final Drama firstDrama = mockFeatured[0];
  final Drama secondDrama = mockFeatured[1];

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    windowsAudioNotifier.value = const WindowsAudioState();
  });

  tearDown(() {
    windowsAudioNotifier.value = const WindowsAudioState();
  });

  Future<void> withPlatform(
    TargetPlatform platform,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  /// 底部控制栏里有两个 Slider：进度条（第一个）与音量条（第二个，宽度 90）。
  Finder volumeSliderFinder() => find.byType(Slider).last;

  Future<void> settlePlayer(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tester.pumpAndSettle();
  }

  Future<void> drainTimers(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  Future<void> openDramaPlayer(
    WidgetTester tester, {
    required Drama drama,
    required List<FakePlatformPlayer> created,
    required FakeClock clock,
  }) async {
    tester.view.physicalSize = const Size(1280, 720);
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
            key: ValueKey<String>('player-${drama.id}-${created.length}'),
            drama: drama,
            environment: PlayerEnvironment(
              now: clock.now,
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
    await settlePlayer(tester);
  }

  List<double> volumeCallsOf(FakePlatformPlayer player) {
    return player.calls
        .where((String c) => c.startsWith('volume:'))
        .map((String c) => double.parse(c.substring('volume:'.length)))
        .toList();
  }

  group('Windows 全局音量偏好持久化', () {
    test('Windows 写入后可被启动加载恢复，高频更新尾合并落盘最终值', () async {
      await withPlatform(TargetPlatform.windows, () async {
        // 连续高频调用（模拟拖动音量滑杆），最终结果必须落在最后一次值。
        final List<Future<void>> writes = <Future<void>>[
          saveWindowsAudioState(volume: 0.8, muted: false),
          saveWindowsAudioState(volume: 0.55, muted: false),
          saveWindowsAudioState(volume: 0.35, muted: false),
        ];
        expect(windowsAudioNotifier.value.volume, closeTo(0.35, 0.0001));
        expect(windowsAudioNotifier.value.muted, isFalse);
        await Future.wait<void>(writes);

        final SharedPreferences prefs = await SharedPreferences.getInstance();
        expect(prefs.getDouble('playback.windowsVolume.v1'), closeTo(0.35, 0.0001));
        expect(prefs.getBool('playback.windowsMuted.v1'), isFalse);

        // 模拟重启：清空内存态后调用 loadPlaybackPrefs() 恢复。
        windowsAudioNotifier.value = const WindowsAudioState();
        await loadPlaybackPrefs();
        expect(windowsAudioNotifier.value.volume, closeTo(0.35, 0.0001));
        expect(windowsAudioNotifier.value.muted, isFalse);
      });
    });

    test('Windows 静音态与脏值处理：脏值安全回落且不影响其他偏好', () async {
      await withPlatform(TargetPlatform.windows, () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback.rate.v1': 1.5,
          'playback.windowsVolume.v1': 'invalid-type',
          'playback.windowsMuted.v1': 'not-a-bool',
        });
        await loadPlaybackPrefs();
        expect(playbackRateNotifier.value, 1.5);
        expect(windowsAudioNotifier.value.volume, kDefaultWindowsVolume);
        expect(windowsAudioNotifier.value.muted, isFalse);

        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback.windowsVolume.v1': 2.5,
          'playback.windowsMuted.v1': true,
        });
        await loadPlaybackPrefs();
        expect(windowsAudioNotifier.value.volume, kDefaultWindowsVolume);
        expect(windowsAudioNotifier.value.muted, isTrue);

        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback.windowsVolume.v1': 0.0,
          'playback.windowsMuted.v1': false,
        });
        await loadPlaybackPrefs();
        expect(windowsAudioNotifier.value.volume, 0.0);
        expect(windowsAudioNotifier.value.muted, isTrue);

        playbackRateNotifier.value = kDefaultPlaybackRate;
      });
    });

    test('非 Windows 平台不读写 Windows 全局音量', () async {
      await withPlatform(TargetPlatform.macOS, () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback.windowsVolume.v1': 0.25,
          'playback.windowsMuted.v1': true,
        });
        await loadPlaybackPrefs();
        expect(windowsAudioNotifier.value.volume, kDefaultWindowsVolume);
        expect(windowsAudioNotifier.value.muted, isFalse);

        await saveWindowsAudioState(volume: 0.4, muted: true);
        expect(windowsAudioNotifier.value.volume, kDefaultWindowsVolume);
        expect(windowsAudioNotifier.value.muted, isFalse);
      });
    });
  });

  group('Windows 播放页跨剧与静音边界', () {
    testWidgets('调音量后退出该剧再开新剧，保持同一音量而非重置 100%', (
      WidgetTester tester,
    ) async {
      await withPlatform(TargetPlatform.windows, () async {
        final List<FakePlatformPlayer> created = <FakePlatformPlayer>[];
        final FakeClock clock = FakeClock();

        await openDramaPlayer(
          tester,
          drama: firstDrama,
          created: created,
          clock: clock,
        );
        expect(created, hasLength(1));
        expect(created.first.state.volume, closeTo(100, 0.01));

        // 模拟用户在底部音量条将音量调到 35%。
        final Slider firstSlider = tester.widget<Slider>(volumeSliderFinder());
        firstSlider.onChanged!(0.35);
        await tester.pumpAndSettle();

        expect(created.first.state.volume, closeTo(35, 0.01));
        expect(windowsAudioNotifier.value.volume, closeTo(0.35, 0.0001));
        expect(windowsAudioNotifier.value.muted, isFalse);

        // 退出该剧（彻底销毁当前 PlayerScreen）。
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        // 打开另一部新剧：应直接使用 35%，滑块也停在 35%。
        await openDramaPlayer(
          tester,
          drama: secondDrama,
          created: created,
          clock: clock,
        );
        expect(created, hasLength(2));
        expect(created.last.state.volume, closeTo(35, 0.01));
        expect(
          volumeCallsOf(created.last).first,
          closeTo(35, 0.01),
          reason: '新剧开流后首次下发音量就应是全局值，不能先设 100 再改',
        );
        final Slider secondSlider = tester.widget<Slider>(volumeSliderFinder());
        expect(secondSlider.value, closeTo(0.35, 0.001));

        await drainTimers(tester);
      });
    });

    testWidgets('静音换剧保持静音，取消静音恢复原音量，静音时拖滑块不先闪响旧音量', (
      WidgetTester tester,
    ) async {
      await withPlatform(TargetPlatform.windows, () async {
        final List<FakePlatformPlayer> created = <FakePlatformPlayer>[];
        final FakeClock clock = FakeClock();

        await openDramaPlayer(
          tester,
          drama: firstDrama,
          created: created,
          clock: clock,
        );
        tester.widget<Slider>(volumeSliderFinder()).onChanged!(0.42);
        await tester.pump();
        await tester.tap(find.byTooltip('静音'));
        await tester.pumpAndSettle();

        expect(created.first.state.volume, 0);
        expect(windowsAudioNotifier.value.muted, isTrue);
        expect(windowsAudioNotifier.value.volume, closeTo(0.42, 0.0001));

        // 退出并换新剧：依然保持静音。
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await openDramaPlayer(
          tester,
          drama: secondDrama,
          created: created,
          clock: clock,
        );
        final FakePlatformPlayer secondPlayer = created.last;
        expect(secondPlayer.state.volume, 0);
        expect(find.byTooltip('取消静音'), findsOneWidget);
        expect(tester.widget<Slider>(volumeSliderFinder()).value, 0);

        // 点击取消静音：应恢复到静音前的 42%，而非 100%。
        await tester.tap(find.byTooltip('取消静音'));
        await tester.pump();
        expect(secondPlayer.state.volume, closeTo(42, 0.01));
        expect(
          tester.widget<Slider>(volumeSliderFinder()).value,
          closeTo(0.42, 0.001),
        );

        // 再次静音，然后直接拖动滑块到 25%：不能中间闪响 42%。
        await tester.tap(find.byTooltip('静音'));
        await tester.pump();
        secondPlayer.calls.clear();
        tester.widget<Slider>(volumeSliderFinder()).onChanged!(0.25);
        await tester.pump();
        expect(volumeCallsOf(secondPlayer), <double>[25.0]);
        expect(windowsAudioNotifier.value.muted, isFalse);

        // 拖动滑块到 0 归零静音，再点「取消静音」：回落到 50% 兜底音量。
        tester.widget<Slider>(volumeSliderFinder()).onChanged!(0.0);
        await tester.pump();
        expect(secondPlayer.state.volume, 0);
        expect(find.byTooltip('取消静音'), findsOneWidget);

        await tester.tap(find.byTooltip('取消静音'));
        await tester.pump();
        expect(
          secondPlayer.state.volume,
          closeTo(kWindowsUnmuteFallbackVolume * 100, 0.01),
        );
        expect(windowsAudioNotifier.value.muted, isFalse);

        await drainTimers(tester);
      });
    });

    testWidgets('非 Windows（macOS）不共用 Windows 全局音量，换剧维持原重置行为', (
      WidgetTester tester,
    ) async {
      await withPlatform(TargetPlatform.macOS, () async {
        final List<FakePlatformPlayer> created = <FakePlatformPlayer>[];
        final FakeClock clock = FakeClock();

        await openDramaPlayer(
          tester,
          drama: firstDrama,
          created: created,
          clock: clock,
        );
        tester.widget<Slider>(volumeSliderFinder()).onChanged!(0.3);
        await tester.pump();
        expect(created.first.state.volume, closeTo(30, 0.01));
        expect(windowsAudioNotifier.value.volume, kDefaultWindowsVolume);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await openDramaPlayer(
          tester,
          drama: secondDrama,
          created: created,
          clock: clock,
        );
        expect(created.last.state.volume, closeTo(100, 0.01));

        await drainTimers(tester);
      });
    });
  });

  group('Windows 看剧信息流与播放页音量统一', () {
    testWidgets('看剧流沿用全局音量，且静音与外部调音实时同步', (WidgetTester tester) async {
      await withPlatform(TargetPlatform.windows, () async {
        await saveWindowsAudioState(volume: 0.3, muted: false);
        final List<FakePlatformPlayer> players = <FakePlatformPlayer>[];
        final FakeClock clock = FakeClock();

        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              catalogRepositoryProvider.overrideWithValue(
                MockCatalogRepository(),
              ),
              playbackRepositoryProvider.overrideWithValue(
                MockPlaybackRepository(),
              ),
              rankRepositoryProvider.overrideWithValue(MockRankRepository()),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              home: WatchFeedScreen(
                environment: PlayerEnvironment(
                  now: clock.now,
                  platformPlayerFactory: () {
                    final FakePlatformPlayer p = FakePlatformPlayer();
                    players.add(p);
                    return p;
                  },
                ),
              ),
            ),
          ),
        );
        for (int i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        await tester.pumpAndSettle();

        expect(players, isNotEmpty);
        expect(players.first.state.volume, closeTo(30, 0.01));

        // 在看剧流点击静音，应写入 Windows 全局状态。
        await tester.tap(find.byTooltip('静音'));
        await tester.pumpAndSettle();
        expect(windowsAudioNotifier.value.muted, isTrue);
        expect(players.first.state.volume, 0);
        expect(find.byTooltip('取消静音'), findsOneWidget);

        // 全局音量变化（如播放页调整）时，看剧流图标与音量同步更新。
        await saveWindowsAudioState(volume: 0.65, muted: false);
        await tester.pumpAndSettle();
        expect(find.byTooltip('静音'), findsOneWidget);
        expect(players.first.state.volume, closeTo(65, 0.01));

        await drainTimers(tester);
      });
    });
  });
}
