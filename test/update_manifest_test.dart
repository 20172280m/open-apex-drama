import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:apexduanju/services/update_manifest.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UpdateManifest.latest', () {
    test('选出版本号最大的合法条目', () {
      final UpdateManifestEntry? entry = UpdateManifest.latest(
        <String, dynamic>{
          '1.4.0': <String, dynamic>{'date': '2026-11-17', 'notes': 'old'},
          '1.10.0': <String, dynamic>{'date': '2026-12-01', 'notes': 'new'},
          '1.9.9': <String, dynamic>{'date': '2026-11-20', 'notes': 'mid'},
          'bad': <String, dynamic>{'notes': 'ignored'},
        },
      );
      expect(entry?.version, '1.10.0');
      expect(entry?.notes, 'new');
      expect(entry?.publishedAt, DateTime(2026, 12, 1));
    });

    test('忽略缺 notes 或结构错误的条目', () {
      final UpdateManifestEntry? entry = UpdateManifest.latest(
        <String, dynamic>{
          '1.5.0': <String, dynamic>{'notes': 'ok'},
          '1.6.0': <String, dynamic>{'notes': '  '},
          '1.7.0': 'not-a-map',
        },
      );
      expect(entry?.version, '1.5.0');
    });

    test('没有合法条目返回 null', () {
      expect(UpdateManifest.latest(<String, dynamic>{}), isNull);
      expect(
        UpdateManifest.latest(<String, dynamic>{'bad': <String, dynamic>{}}),
        isNull,
      );
    });

    test('prerelease 子对象不参与稳定清单挑选', () {
      final UpdateManifestEntry? entry = UpdateManifest.latest(
        <String, dynamic>{
          '1.7.0': <String, dynamic>{'notes': 'stable'},
          'prerelease': <String, dynamic>{
            '1.8.1': <String, dynamic>{'notes': 'pre'},
          },
        },
      );
      expect(entry?.version, '1.7.0');
    });

    test('只有 prerelease 子对象的清单返回 null', () {
      expect(
        UpdateManifest.latest(<String, dynamic>{
          'prerelease': <String, dynamic>{
            '1.8.1': <String, dynamic>{'notes': 'pre'},
          },
        }),
        isNull,
      );
    });

    test('downloads 映射按平台读取', () {
      final UpdateManifestEntry? entry = UpdateManifest.latest(
        <String, dynamic>{
          '1.5.0': <String, dynamic>{
            'notes': 'x',
            'downloads': <String, dynamic>{
              'windows-x64': 'https://example.com/setup.exe',
              'linux-x64': 'https://example.com/linux.tar.gz',
            },
          },
        },
      );
      expect(
        entry?.downloadFor(target: UpdateTarget.windows),
        'https://example.com/setup.exe',
      );
      expect(
        entry?.downloadFor(target: UpdateTarget.linux),
        'https://example.com/linux.tar.gz',
      );
      expect(
        entry?.downloadFor(target: UpdateTarget.linux, linuxArch: 'arm64'),
        isNull,
      );
      expect(
        entry?.downloadFor(target: UpdateTarget.linux, linuxArch: 'armv7'),
        isNull,
      );
      expect(
        entry?.downloadFor(target: UpdateTarget.linux, linuxArch: 'riscv64'),
        isNull,
      );
      expect(entry?.downloadFor(target: UpdateTarget.android), isNull);
      expect(entry?.downloadFor(target: UpdateTarget.macos), isNull);
      expect(entry?.downloadFor(target: UpdateTarget.ios), isNull);
    });
  });

  group('UpdateManifest.isNewerVersion', () {
    test('逐段数字比较，段数不足补 0', () {
      expect(UpdateManifest.isNewerVersion('1.10.0', '1.9.9'), isTrue);
      expect(UpdateManifest.isNewerVersion('1.0.1', '1.0'), isTrue);
      expect(UpdateManifest.isNewerVersion('1.0', '1.0.0'), isFalse);
      expect(UpdateManifest.isNewerVersion('1.0.0', '1.0.0'), isFalse);
      expect(UpdateManifest.isNewerVersion('0.9.9', '1.0.0'), isFalse);
    });
  });

  group('UpdateManifest.assetUrl', () {
    String urlFor(UpdateTarget target) => UpdateManifest.assetUrl(
      owner: 'o',
      repo: 'r',
      version: '1.5.1',
      target: target,
    );

    test('Windows 用 setup.exe，Android 用 arm64 APK', () {
      expect(
        urlFor(UpdateTarget.windows),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-1.5.1-windows-x64-setup.exe',
      );
      expect(
        urlFor(UpdateTarget.android),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-v1.5.1-arm64-v8a.apk',
      );
    });

    test('macOS 用 universal zip，不带 v 前缀', () {
      expect(
        urlFor(UpdateTarget.macos),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-1.5.1-macos-universal.zip',
      );
    });

    test('Linux 用 linux-x64.tar.gz，不带 v 前缀', () {
      expect(
        urlFor(UpdateTarget.linux),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-1.5.1-linux-x64.tar.gz',
      );
      expect(
        UpdateManifest.assetNameOrNull(
          version: '1.5.1',
          target: UpdateTarget.linux,
          linuxArch: 'x64',
        ),
        'ApexDrama-1.5.1-linux-x64.tar.gz',
      );
    });

    test('Linux 非 x64 架构不拼 linux-x64 包地址，直接回退 Release 页', () {
      for (final String arch in <String>['arm64', 'armv7', 'riscv64', 'ia32']) {
        expect(
          UpdateManifest.assetNameOrNull(
            version: '1.5.1',
            target: UpdateTarget.linux,
            linuxArch: arch,
          ),
          isNull,
          reason: arch,
        );
        expect(
          UpdateManifest.assetUrl(
            owner: 'o',
            repo: 'r',
            version: '1.5.1',
            target: UpdateTarget.linux,
            linuxArch: arch,
          ),
          'https://github.com/o/r/releases/tag/v1.5.1',
          reason: arch,
        );
      }
    });

    test('iOS 用未签名 IPA，下划线连版本号、不带 v 前缀', () {
      expect(
        urlFor(UpdateTarget.ios),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-1.5.1_ios_unsigned.ipa',
      );
    });

    test('Android 指定 ABI 时拼对应架构的 APK', () {
      expect(
        UpdateManifest.assetUrl(
          owner: 'o',
          repo: 'r',
          version: '1.5.1',
          target: UpdateTarget.android,
          androidAbi: 'armeabi-v7a',
        ),
        'https://github.com/o/r/releases/download/v1.5.1/'
        'ApexDrama-v1.5.1-armeabi-v7a.apk',
      );
    });
  });

  group('Linux 架构探测与 Release 页', () {
    test('currentLinuxArchToken 按 Abi 区分 x64 与非 x64', () {
      expect(
        UpdateManifest.currentLinuxArchToken(abi: Abi.linuxX64),
        UpdateManifest.linuxX64Arch,
      );
      expect(UpdateManifest.currentLinuxArchToken(abi: Abi.linuxArm64), 'arm64');
      expect(UpdateManifest.currentLinuxArchToken(abi: Abi.linuxArm), 'armv7');
      expect(
        UpdateManifest.currentLinuxArchToken(abi: Abi.linuxRiscv64),
        'riscv64',
      );
      expect(UpdateManifest.currentLinuxArchToken(abi: Abi.linuxIA32), 'ia32');
      expect(
        UpdateManifest.currentLinuxArchToken(abi: Abi.linuxRiscv32),
        'riscv32',
      );
    });

    test('isSupportedLinuxArch 仅接受 x64', () {
      expect(UpdateManifest.isSupportedLinuxArch('x64'), isTrue);
      expect(UpdateManifest.isSupportedLinuxArch('arm64'), isFalse);
      expect(UpdateManifest.isSupportedLinuxArch('armv7'), isFalse);
      expect(UpdateManifest.isSupportedLinuxArch('riscv64'), isFalse);
      expect(UpdateManifest.isSupportedLinuxArch(''), isFalse);
    });

    test('releasePageUrl 支持 latest 与指定版本 tag 页', () {
      expect(
        UpdateManifest.releasePageUrl(owner: 'o', repo: 'r'),
        'https://github.com/o/r/releases/latest',
      );
      expect(
        UpdateManifest.releasePageUrl(owner: 'o', repo: 'r', version: '1.14.0'),
        'https://github.com/o/r/releases/tag/v1.14.0',
      );
    });
  });

  group('UpdateTarget.current', () {
    test('按平台取目标，非桌面、非移动回落 Android', () {
      expect(
        UpdateTarget.current(
          isWindows: true,
          isMacos: false,
          isLinux: false,
          isIos: false,
        ),
        UpdateTarget.windows,
      );
      expect(
        UpdateTarget.current(
          isWindows: false,
          isMacos: true,
          isLinux: false,
          isIos: false,
        ),
        UpdateTarget.macos,
      );
      expect(
        UpdateTarget.current(
          isWindows: false,
          isMacos: false,
          isLinux: true,
          isIos: false,
        ),
        UpdateTarget.linux,
      );
      expect(
        UpdateTarget.current(
          isWindows: false,
          isMacos: false,
          isLinux: false,
          isIos: true,
        ),
        UpdateTarget.ios,
      );
      expect(
        UpdateTarget.current(
          isWindows: false,
          isMacos: false,
          isLinux: false,
          isIos: false,
        ),
        UpdateTarget.android,
      );
    });
  });

  test('镜像列表包含 xget 与 jsDelivr 双节点', () {
    final List<String> urls = UpdateManifest.urls(owner: 'o', repo: 'r');
    expect(urls.first, 'https://xget.xi-xu.me/gh/o/r/raw/master/updates.json');
    expect(
      urls,
      contains('https://cdn.jsdelivr.net/gh/o/r@master/updates.json'),
    );
    expect(
      urls,
      contains('https://fastly.jsdelivr.net/gh/o/r@master/updates.json'),
    );
    expect(
      urls,
      contains('https://raw.githubusercontent.com/o/r/master/updates.json'),
    );
  });

  test('仓库 updates.json 可被解析出最新版本', () {
    final Map<String, dynamic> json = jsonDecode(
      File('updates.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final UpdateManifestEntry? entry = UpdateManifest.latest(json);
    expect(entry, isNotNull);
    expect(entry!.notes, isNotEmpty);
  });
}
