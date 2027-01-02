import 'dart:io';

import 'package:apexduanju/services/update_downloader.dart';
import 'package:apexduanju/services/update_in_app.dart';
import 'package:apexduanju/services/update_prompt.dart';
import 'package:apexduanju/services/update_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Linux 应用内更新的路径约定、预检门禁、Release 页回退与残包清理测试。
void main() {
  const String linuxAssetUrl =
      'https://github.com/Sxuan-Coder/open-apex-drama/releases/download/'
      'v1.14.0/ApexDrama-1.14.0-linux-x64.tar.gz';
  const String releaseTagPage =
      'https://github.com/Sxuan-Coder/open-apex-drama/releases/tag/v1.14.0';

  group('路径与 Release 页回退约定', () {
    test('更新脚本固定在安装目录的 data/ 下', () {
      final String path = UpdateInApp.linuxUpdateScriptPath('/opt/apexduanju');
      expect(
        path.split(Platform.pathSeparator).join('/'),
        '/opt/apexduanju/data/update.sh',
      );
    });

    test('暂存包放在安装目录里，与 update.sh 同一文件系统', () {
      final String path = UpdateInApp.linuxStagedTarballPath('/opt/apexduanju');
      expect(
        path.split(Platform.pathSeparator).join('/'),
        '/opt/apexduanju/apexduanju.update.tar.gz',
      );
    });

    test('releasePageUrlFor 将资产直链转换为同版本 tag Release 页，发布页原样返回', () {
      expect(
        UpdateInApp.releasePageUrlFor(linuxAssetUrl, version: '1.14.0'),
        releaseTagPage,
      );
      expect(
        UpdateInApp.releasePageUrlFor(releaseTagPage, version: '1.14.0'),
        releaseTagPage,
      );
      const String latestPage =
          'https://github.com/Sxuan-Coder/open-apex-drama/releases/latest';
      expect(
        UpdateInApp.releasePageUrlFor(latestPage, version: '1.14.0'),
        latestPage,
      );
    });

    test('normalizeDirPath 在 Linux 保留末尾字面反斜杠，仅去除末尾 /', () {
      expect(
        UpdateInApp.normalizeDirPathForTest('/opt/bundle\\', isWindows: false),
        '/opt/bundle\\',
      );
      expect(
        UpdateInApp.normalizeDirPathForTest('/opt/bundle///', isWindows: false),
        '/opt/bundle',
      );
      expect(
        UpdateInApp.normalizeDirPathForTest(r'C:\opt\bundle\\', isWindows: true),
        r'C:\opt\bundle',
      );
      expect(
        UpdateInApp.normalizeDirPathForTest(r'C:\', isWindows: true),
        r'C:\',
      );
    });
  });

  group('Linux 预检 checkLinuxInAppUpdate', () {
    test('APPIMAGE / FLATPAK_ID / SNAP 环境变量非空时直接判定不支持', () async {
      for (final ({String key, String value, String label}) item in <({
        String key,
        String value,
        String label,
      })>[
        (key: 'APPIMAGE', value: '/tmp/ApexDrama.AppImage', label: 'AppImage'),
        (key: 'FLATPAK_ID', value: 'io.github.apexdrama', label: 'Flatpak'),
        (key: 'SNAP', value: '/snap/apexdrama/current', label: 'Snap'),
      ]) {
        bool probedScript = false;
        final String? reason = await UpdateInApp.checkLinuxInAppUpdate(
          appDir: '/opt/apexduanju',
          environment: <String, String>{item.key: item.value},
          scriptExists: (_) async {
            probedScript = true;
            return true;
          },
        );
        expect(reason, isNotNull, reason: item.key);
        expect(reason, contains(item.label), reason: item.key);
        expect(probedScript, isFalse, reason: '${item.key} 应早于脚本探查短路');
      }
    });

    test('缺少 data/update.sh 时预检失败', () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'apex-linux-preflight-',
      );
      addTearDown(() => root.delete(recursive: true));
      final Directory appDir = await Directory(
        '${root.path}${Platform.pathSeparator}bundle',
      ).create();

      final String? reason = await UpdateInApp.checkLinuxInAppUpdate(
        appDir: appDir.path,
        environment: const <String, String>{},
      );
      expect(reason, isNotNull);
      expect(reason, contains('更新脚本'));
    });

    test('安装目录不可写时预检失败', () async {
      final List<String> checked = <String>[];
      final String? reason = await UpdateInApp.checkLinuxInAppUpdate(
        appDir: '/opt/apexduanju/bundle',
        environment: const <String, String>{},
        scriptExists: (_) async => true,
        isDirectoryWritable: (Directory dir) async {
          checked.add(dir.path.split(Platform.pathSeparator).join('/'));
          return false;
        },
      );
      expect(reason, isNotNull);
      expect(reason, contains('安装目录不可写'));
      expect(checked, <String>['/opt/apexduanju/bundle']);
    });

    test('安装目录可写但上级目录不可写时预检失败', () async {
      final List<String> checked = <String>[];
      final String? reason = await UpdateInApp.checkLinuxInAppUpdate(
        appDir: '/opt/apexduanju/bundle',
        environment: const <String, String>{},
        scriptExists: (_) async => true,
        isDirectoryWritable: (Directory dir) async {
          final String norm = dir.path.split(Platform.pathSeparator).join('/');
          checked.add(norm);
          return norm == '/opt/apexduanju/bundle';
        },
      );
      expect(reason, isNotNull);
      expect(reason, contains('上级目录不可写'));
      expect(checked, <String>['/opt/apexduanju/bundle', '/opt/apexduanju']);
    });

    test('真实可写目录且存在 data/update.sh 时预检通过，且不残留探针文件', () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'apex-linux-preflight-ok-',
      );
      addTearDown(() => root.delete(recursive: true));
      final Directory appDir = await Directory(
        '${root.path}${Platform.pathSeparator}bundle',
      ).create();
      final File script = File(UpdateInApp.linuxUpdateScriptPath(appDir.path));
      await script.parent.create(recursive: true);
      await script.writeAsString('#!/usr/bin/env bash\n');

      final String? reason = await UpdateInApp.checkLinuxInAppUpdate(
        appDir: appDir.path,
        environment: const <String, String>{},
      );
      expect(reason, isNull);

      final List<FileSystemEntity> appEntries = appDir.listSync();
      final List<FileSystemEntity> rootEntries = root.listSync();
      expect(
        appEntries.where((FileSystemEntity e) => e.path.contains('write-probe')),
        isEmpty,
      );
      expect(
        rootEntries.where((FileSystemEntity e) => e.path.contains('write-probe')),
        isEmpty,
      );
    });

    test('真实文件系统探针遇到不可创建目录时返回失败', () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'apex-linux-preflight-missing-',
      );
      addTearDown(() => root.delete(recursive: true));
      final String missingAppDir =
          '${root.path}${Platform.pathSeparator}not-exists';

      final String? reason = await UpdateInApp.checkLinuxInAppUpdate(
        appDir: missingAppDir,
        environment: const <String, String>{},
        scriptExists: (_) async => true,
      );
      expect(reason, isNotNull);
      expect(reason, contains('安装目录不可写'));
    });
  });

  group('UpdatePrompt 非 x64 Linux 与 Release 页门禁', () {
    test('Linux x64 + 资产直链允许直连下载，非 x64 或 Release 页隐藏直连下载', () {
      expect(
        UpdatePrompt.canOfferInAppDownload(
          downloadUrl: linuxAssetUrl,
          isMacos: false,
          isIos: false,
          isLinux: true,
          linuxArch: 'x64',
        ),
        isTrue,
      );
      expect(
        UpdatePrompt.canOfferInAppDownload(
          downloadUrl: linuxAssetUrl,
          isMacos: false,
          isIos: false,
          isLinux: true,
          linuxArch: 'arm64',
        ),
        isFalse,
      );
      expect(
        UpdatePrompt.canOfferInAppDownload(
          downloadUrl: releaseTagPage,
          isMacos: false,
          isIos: false,
          isLinux: true,
          linuxArch: 'x64',
        ),
        isFalse,
      );
      expect(
        UpdatePrompt.canOfferInAppDownload(
          downloadUrl: releaseTagPage,
          isMacos: false,
          isIos: false,
          isLinux: false,
        ),
        isFalse,
      );
    });

    test('webDownloadUrl 在非 x64 Linux 下将资产直链改写为 Release 页', () {
      const UpdateInfo info = UpdateInfo(
        version: '1.14.0',
        notes: 'notes',
        downloadUrl: linuxAssetUrl,
      );
      expect(
        UpdatePrompt.webDownloadUrl(info, isLinux: true, linuxArch: 'arm64'),
        releaseTagPage,
      );
      expect(
        UpdatePrompt.webDownloadUrl(info, isLinux: true, linuxArch: 'x64'),
        linuxAssetUrl,
      );
    });
  });

  group('UpdateInApp.start 预检失败不下载、不弹进度框', () {
    testWidgets('AppImage 环境下不弹进度框、不触发下载，直接提示并打开 Release 页', (
      WidgetTester tester,
    ) async {
      final List<String> snacks = <String>[];
      final List<String> opened = <String>[];
      bool downloadCalled = false;
      const UpdateInfo update = UpdateInfo(
        version: '1.14.0',
        notes: 'linux update',
        downloadUrl: linuxAssetUrl,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => ElevatedButton(
                onPressed: () {
                  UpdateInApp.start(
                    context,
                    update,
                    snacks.add,
                    isLinuxOverride: true,
                    linuxPreflightOverride: () =>
                        UpdateInApp.checkLinuxInAppUpdate(
                          appDir: '/opt/apexduanju',
                          environment: const <String, String>{
                            'APPIMAGE': '/tmp/ApexDrama.AppImage',
                          },
                        ),
                    openWebOverride: opened.add,
                    downloadOverride:
                        (
                          String assetUrl, {
                          String? expectedSha256,
                          void Function(double progress)? onProgress,
                          void Function(UpdatePhase phase)? onPhase,
                        }) async {
                          downloadCalled = true;
                          return null;
                        },
                  );
                },
                child: const Text('触发更新'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('触发更新'));
      await tester.pumpAndSettle();

      expect(downloadCalled, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(snacks, hasLength(1));
      expect(snacks.single, contains('AppImage'));
      expect(opened, <String>[releaseTagPage]);
    });

    testWidgets('缺 data/update.sh 时不弹进度框、不触发下载，直接提示并打开 Release 页', (
      WidgetTester tester,
    ) async {
      final Directory root = Directory.systemTemp.createTempSync(
        'apex-linux-start-noscript-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final Directory appDir = Directory(
        '${root.path}${Platform.pathSeparator}bundle',
      )..createSync();

      final List<String> snacks = <String>[];
      final List<String> opened = <String>[];
      bool downloadCalled = false;
      bool done = false;
      const UpdateInfo update = UpdateInfo(
        version: '1.14.0',
        notes: 'linux update',
        downloadUrl: linuxAssetUrl,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => ElevatedButton(
                onPressed: () {
                  UpdateInApp.start(
                    context,
                    update,
                    snacks.add,
                    isLinuxOverride: true,
                    linuxPreflightOverride: () =>
                        UpdateInApp.checkLinuxInAppUpdate(
                          appDir: appDir.path,
                          environment: const <String, String>{},
                        ),
                    openWebOverride: opened.add,
                    downloadOverride:
                        (
                          String assetUrl, {
                          String? expectedSha256,
                          void Function(double progress)? onProgress,
                          void Function(UpdatePhase phase)? onPhase,
                        }) async {
                          downloadCalled = true;
                          return null;
                        },
                  ).whenComplete(() => done = true);
                },
                child: const Text('触发更新'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('触发更新'));
      for (int i = 0; i < 50 && !done; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(done, isTrue);
      await tester.pumpAndSettle();

      expect(downloadCalled, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(snacks, hasLength(1));
      expect(snacks.single, contains('更新脚本'));
      expect(opened, <String>[releaseTagPage]);
    });

    testWidgets('_installLinux 拉起脚本失败时立即清理暂存包并回退 Release 页', (
      WidgetTester tester,
    ) async {
      final Directory root = Directory.systemTemp.createTempSync(
        'apex-linux-install-cleanup-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final Directory appDir = Directory(
        '${root.path}${Platform.pathSeparator}bundle',
      )..createSync();
      final File script = File(UpdateInApp.linuxUpdateScriptPath(appDir.path));
      script.parent.createSync(recursive: true);
      script.writeAsStringSync('#!/usr/bin/env bash\n');
      final File tarball = File(
        '${root.path}${Platform.pathSeparator}downloaded.tar.gz',
      )..writeAsBytesSync(<int>[1, 2, 3, 4]);

      final List<String> snacks = <String>[];
      final List<String> opened = <String>[];
      bool stagedExistedAtLaunch = false;
      bool done = false;
      const UpdateInfo update = UpdateInfo(
        version: '1.14.0',
        notes: 'linux update',
        downloadUrl: linuxAssetUrl,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => ElevatedButton(
                onPressed: () {
                  UpdateInApp.installLinuxForTest(
                    context,
                    update,
                    tarball.path,
                    snacks.add,
                    appDir: appDir.path,
                    environment: const <String, String>{},
                    openWebOverride: opened.add,
                    startProcessOverride: (String exe, List<String> args) async {
                      stagedExistedAtLaunch = File(
                        UpdateInApp.linuxStagedTarballPath(appDir.path),
                      ).existsSync();
                      throw const ProcessException('bash', <String>[], 'boom');
                    },
                  ).whenComplete(() => done = true);
                },
                child: const Text('安装更新'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('安装更新'));
      // 真实文件预检在 FakeAsync 外完成，轮询泵帧直到确认框弹出。
      for (int i = 0; i < 50 && find.text('安装').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(find.text('重启并安装更新'), findsOneWidget);

      await tester.tap(find.text('安装'));
      for (int i = 0; i < 50 && !done; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(done, isTrue);
      await tester.pumpAndSettle();

      expect(stagedExistedAtLaunch, isTrue);
      expect(
        File(UpdateInApp.linuxStagedTarballPath(appDir.path)).existsSync(),
        isFalse,
      );
      expect(snacks, hasLength(1));
      expect(snacks.single, contains('无法启动更新程序'));
      expect(opened, <String>[releaseTagPage]);
    });
  });
}
