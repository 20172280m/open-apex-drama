import 'package:apexduanju/player/video_output.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('texture 在 Darwin 启用硬件加速，Windows/Linux 保持关闭', () {
    for (final TargetPlatform platform in <TargetPlatform>[
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        videoOutputConfiguration(
          VideoOutputMode.texture,
        ).enableHardwareAcceleration,
        true,
      );
    }
    for (final TargetPlatform platform in <TargetPlatform>[
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        videoOutputConfiguration(
          VideoOutputMode.texture,
        ).enableHardwareAcceleration,
        false,
      );
    }
  });
}
