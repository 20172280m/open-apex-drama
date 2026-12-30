import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

const String _movieAudioUrl = 'https://cdn.example/movie-audio.mp4';
const String _movieVideoUrl = 'https://cdn.example/movie-1080.mp4';

/// 第 1 集模拟分段电影（带独立音轨），第 2 集模拟单文件短剧（无独立音轨）。
class _MoviePlaybackRepository extends MockPlaybackRepository {
  @override
  Future<PlaybackBundle> resolve(String episodeId) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return PlaybackBundle(
      episodeId: episodeId,
      streams: const <StreamInfo>[
        StreamInfo(
          definition: '1080p',
          url: _movieVideoUrl,
          backupUrl: '',
          height: 1080,
          dash: true,
        ),
      ],
      durationSeconds: 888,
      audioUrl: episodeId.endsWith('-ep1') ? _movieAudioUrl : '',
    );
  }
}

void main() {
  late List<FakePlatformPlayer> created;
  late FakeClock clock;

  setUp(() {
    created = <FakePlatformPlayer>[];
    clock = FakeClock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  PlayerEnvironment environment() => PlayerEnvironment(
    now: clock.now,
    platformPlayerFactory: () {
      final FakePlatformPlayer player = FakePlatformPlayer();
      created.add(player);
      return player;
    },
  );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpPlayer(
    WidgetTester tester, {
    PlaybackRepository? playback,
    Size size = const Size(1280, 720),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            playback ?? _MoviePlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(drama: mockHero, environment: environment()),
        ),
      ),
    );
    await settle(tester);
  }

  test('applyExternalAudioTrack 用 change-list 清空并追加完整 URL', () async {
    final FakePlatformPlayer fake = FakePlatformPlayer();
    final Player player = Player(platformPlayer: fake);

    await applyExternalAudioTrack(
      player,
      const PlaybackBundle(
        episodeId: 'movie-ep1',
        streams: <StreamInfo>[],
        audioUrl: _movieAudioUrl,
      ),
    );
    expect(fake.audioFiles, <String>[_movieAudioUrl]);

    // 同一播放器切到另一部电影：必须先清空，不能累积旧音轨。
    await applyExternalAudioTrack(
      player,
      const PlaybackBundle(
        episodeId: 'movie-ep2',
        streams: <StreamInfo>[],
        audioUrl: 'https://cdn.example/other-audio.mp4',
      ),
    );
    expect(fake.audioFiles, <String>['https://cdn.example/other-audio.mp4']);

    await applyExternalAudioTrack(
      player,
      const PlaybackBundle(episodeId: 'drama-ep1', streams: <StreamInfo>[]),
    );
    expect(fake.audioFiles, isEmpty);

    expect(
      fake.calls,
      contains('command:change-list audio-files append $_movieAudioUrl'),
    );
    expect(
      fake.calls,
      contains(
        'command:change-list audio-files append '
        'https://cdn.example/other-audio.mp4',
      ),
    );
    expect(
      fake.calls.where(
        (String call) => call.startsWith('command:change-list audio-files clr'),
      ),
      hasLength(3),
    );
    expect(
      fake.calls.any((String call) => call.startsWith('setProperty:audio-files')),
      isFalse,
    );

    await player.dispose();
  });

  testWidgets('播放电影时在 open 前挂载独立音轨', (WidgetTester tester) async {
    await pumpPlayer(tester);
    final FakePlatformPlayer player = created.single;

    expect(player.audioFiles, <String>[_movieAudioUrl]);
    final int clr = player.calls.indexWhere(
      (String call) => call.startsWith('command:change-list audio-files clr'),
    );
    final int append = player.calls.indexOf(
      'command:change-list audio-files append $_movieAudioUrl',
    );
    final int open = player.calls.indexOf('open:$_movieVideoUrl');
    expect(clr, isNonNegative);
    expect(append, greaterThan(clr));
    expect(open, greaterThan(append));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('电影切到无独立音轨的短剧时清空 audio-files', (WidgetTester tester) async {
    await pumpPlayer(tester, size: const Size(390, 844));
    final FakePlatformPlayer player = created.single;
    expect(player.audioFiles, <String>[_movieAudioUrl]);

    player.emitVideoSize(360, 640);
    await tester.pump();
    player.emitEpisodeEnd();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(created, hasLength(1));
    await settle(tester);

    expect(
      player.calls.where((String call) => call.startsWith('open:')),
      hasLength(2),
    );
    expect(player.audioFiles, isEmpty);
    expect(
      player.calls.where(
        (String call) =>
            call.startsWith('command:change-list audio-files append'),
      ),
      hasLength(1),
      reason: '无独立音轨的短剧不能追加任何音轨',
    );
    expect(
      player.calls.any(
        (String call) => call.startsWith('command:change-list audio-files clr'),
      ),
      isTrue,
    );
    expect(
      player.calls.any((String call) => call.startsWith('setProperty:audio-files')),
      isFalse,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('看剧流开流前挂载独立音轨', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final List<FakePlatformPlayer> players = <FakePlatformPlayer>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            _MoviePlaybackRepository(),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: WatchFeedScreen(
            environment: PlayerEnvironment(
              platformPlayerFactory: () {
                final FakePlatformPlayer player = FakePlatformPlayer();
                players.add(player);
                return player;
              },
            ),
          ),
        ),
      ),
    );
    for (int i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(players, isNotEmpty);
    expect(players.first.audioFiles, <String>[_movieAudioUrl]);
    final int append = players.first.calls.indexOf(
      'command:change-list audio-files append $_movieAudioUrl',
    );
    final int open = players.first.calls.indexOf('open:$_movieVideoUrl');
    expect(append, isNonNegative);
    expect(open, isNonNegative);
    expect(append, lessThan(open));
  });
}
