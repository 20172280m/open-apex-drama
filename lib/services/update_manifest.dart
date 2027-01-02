import 'dart:ffi' show Abi;
import 'dart:io' show Platform;

/// `updates.json` 国内兜底清单。
///
/// GitHub API 在国内可能不可达或触发限流，此时改读仓库里的
/// `updates.json`（经 xget / jsDelivr 镜像），再按 Release 资产命名
/// 规则拼出下载地址。清单结构示例：
///
/// ```json
/// {
///   "1.5.0": {
///     "date": "2026-11-18",
///     "notes": "## ...",
///     "downloads": {
///       "android-arm64": "https://github.com/...",
///       "windows-x64": "https://github.com/..."
///     }
///   }
/// }
/// ```
///
/// `downloads` 可选：有则优先使用，便于发布后修正资产地址；没有则按
/// [assetUrl] 的固定命名规则拼接。
class UpdateManifest {
  const UpdateManifest._();

  /// 当前 CI 发布的 Linux 架构标识；其余 Linux 架构无预编包，须回退 Release 页。
  static const String linuxX64Arch = 'x64';

  /// 版本号只接受数字与点，避免把描述性 key 当成版本。
  static final RegExp _versionPattern = RegExp(r'^\d+(?:\.\d+)*$');

  /// 当前进程的 Linux CPU 架构标识。
  ///
  /// 使用 `dart:ffi` 的 [Abi.current] 区分 x64 与非 x64（arm64 / armv7 /
  /// riscv64 / ia32 等）；非 Linux 宿主返回 null（仅测试通过 `targetOverride`
  /// 模拟 Linux 时会出现，由调用方按 x64 默认行为处理）。
  static String? currentLinuxArchToken({Abi? abi}) {
    final Abi current = abi ?? Abi.current();
    return switch (current) {
      Abi.linuxX64 => linuxX64Arch,
      Abi.linuxArm64 => 'arm64',
      Abi.linuxArm => 'armv7',
      Abi.linuxIA32 => 'ia32',
      Abi.linuxRiscv64 => 'riscv64',
      Abi.linuxRiscv32 => 'riscv32',
      _ => Platform.isLinux ? current.toString() : null,
    };
  }

  /// 当前 Linux 架构是否有对应的官方预编压缩包。
  static bool isSupportedLinuxArch(String linuxArch) =>
      linuxArch == linuxX64Arch;

  /// Release 页面地址：提供 [version] 时指向对应版本页，否则指向 latest 页。
  static String releasePageUrl({
    required String owner,
    required String repo,
    String? version,
  }) {
    final String? trimmed = version?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      return 'https://github.com/$owner/$repo/releases/tag/v$trimmed';
    }
    return 'https://github.com/$owner/$repo/releases/latest';
  }

  /// 清单候选地址：xget 优先（国内直连最快），jsDelivr 双节点兜底，
  /// 最后才是 GitHub raw 官方地址。
  static List<String> urls({required String owner, required String repo}) {
    return <String>[
      'https://xget.xi-xu.me/gh/$owner/$repo/raw/master/updates.json',
      'https://cdn.jsdelivr.net/gh/$owner/$repo@master/updates.json',
      'https://fastly.jsdelivr.net/gh/$owner/$repo@master/updates.json',
      'https://raw.githubusercontent.com/$owner/$repo/master/updates.json',
    ];
  }

  /// 取清单中版本号最大的合法条目；没有合法条目返回 null。
  ///
  /// 条目必须带非空 `notes`，与发布脚本「updates.json 缺条目就失败」的
  /// 约束保持一致。
  static UpdateManifestEntry? latest(Map<String, dynamic> json) {
    UpdateManifestEntry? best;
    for (final MapEntry<String, dynamic> item in json.entries) {
      if (!_versionPattern.hasMatch(item.key)) {
        continue;
      }
      final Object? raw = item.value;
      if (raw is! Map) {
        continue;
      }
      final Object? notes = raw['notes'];
      if (notes is! String || notes.trim().isEmpty) {
        continue;
      }
      final Object? date = raw['date'];
      final UpdateManifestEntry entry = UpdateManifestEntry(
        version: item.key,
        notes: notes.trim(),
        publishedAt: date is String ? DateTime.tryParse(date) : null,
        downloads: _stringMap(raw['downloads']),
      );
      if (best == null || isNewerVersion(entry.version, best.version)) {
        best = entry;
      }
    }
    return best;
  }

  /// 按发布约定拼 Release 资产地址。
  ///
  /// Android 前缀带 `v`（`ApexDrama-v1.5.1-arm64-v8a.apk`），Windows
  /// 不带 `v`（`ApexDrama-1.5.1-windows-x64-setup.exe`），macOS 同样
  /// 不带 `v`（`ApexDrama-1.5.1-macos-universal.zip`），Linux 也是
  /// （`ApexDrama-1.5.1-linux-x64.tar.gz`），iOS 是下划线连版本号的
  /// 未签名 IPA（`ApexDrama-1.5.1_ios_unsigned.ipa`），与 release.yml 的
  /// 产物命名一致。Android 的架构由 [androidAbi] 给出，默认 arm64；
  /// Linux 仅 x64 提供预编包，非 x64（如 arm64 / armv7 / riscv64）直接
  /// 回退到该版本的 Release 页面，避免误拉 x64 包。
  static String assetUrl({
    required String owner,
    required String repo,
    required String version,
    required UpdateTarget target,
    String androidAbi = 'arm64-v8a',
    String linuxArch = linuxX64Arch,
  }) {
    final String? file = assetNameOrNull(
      version: version,
      target: target,
      androidAbi: androidAbi,
      linuxArch: linuxArch,
    );
    if (file == null) {
      return releasePageUrl(owner: owner, repo: repo, version: version);
    }
    return 'https://github.com/$owner/$repo/releases/download/v$version/$file';
  }

  /// 当前平台是否存在可直连下载的约定资产文件名；非 x64 Linux 无预编包，
  /// 返回 null，由调用方引导打开 Release 页。
  static String? assetNameOrNull({
    required String version,
    required UpdateTarget target,
    String androidAbi = 'arm64-v8a',
    String linuxArch = linuxX64Arch,
  }) {
    if (target == UpdateTarget.linux && !isSupportedLinuxArch(linuxArch)) {
      return null;
    }
    return assetName(
      version: version,
      target: target,
      androidAbi: androidAbi,
      linuxArch: linuxArch,
    );
  }

  /// 资产文件名（不含路径）。命名规则只在这里写一份：下载地址、Release
  /// 资产筛选、镜像测速的探针地址都按它拼，避免三处各写一遍后走样。
  static String assetName({
    required String version,
    required UpdateTarget target,
    String androidAbi = 'arm64-v8a',
    String linuxArch = linuxX64Arch,
  }) {
    return switch (target) {
      UpdateTarget.windows => 'ApexDrama-$version-windows-x64-setup.exe',
      UpdateTarget.macos => 'ApexDrama-$version-macos-universal.zip',
      UpdateTarget.linux => 'ApexDrama-$version-linux-$linuxArch.tar.gz',
      UpdateTarget.ios => 'ApexDrama-${version}_ios_unsigned.ipa',
      UpdateTarget.android => 'ApexDrama-v$version-$androidAbi.apk',
    };
  }

  /// 语义化版本比较：逐段数字比较，段数不足补 0。
  /// 1.10 > 1.9；1.0.1 > 1.0；非法字符按 0 处理。
  static bool isNewerVersion(String candidate, String current) {
    final List<int> a = _versionSegments(candidate);
    final List<int> b = _versionSegments(current);
    final int len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final int x = i < a.length ? a[i] : 0;
      final int y = i < b.length ? b[i] : 0;
      if (x != y) {
        return x > y;
      }
    }
    return false;
  }

  static List<int> _versionSegments(String version) {
    return version
        .split('.')
        .map((String part) => int.tryParse(part.trim()) ?? 0)
        .toList();
  }

  static Map<String, String> _stringMap(Object? raw) {
    final Map<String, String> result = <String, String>{};
    if (raw is Map) {
      for (final MapEntry<dynamic, dynamic> item in raw.entries) {
        final Object? key = item.key;
        final Object? value = item.value;
        if (key is String && value is String && value.trim().isNotEmpty) {
          result[key] = value.trim();
        }
      }
    }
    return result;
  }
}

/// 清单里的单条版本信息。
class UpdateManifestEntry {
  const UpdateManifestEntry({
    required this.version,
    required this.notes,
    required this.publishedAt,
    required this.downloads,
  });

  final String version;
  final String notes;
  final DateTime? publishedAt;

  /// 可选的显式下载地址，key 为 `android-arm64` / `windows-x64` /
  /// `macos-universal` / `linux-x64`。
  final Map<String, String> downloads;

  /// 当前平台的显式下载地址；没有配置或当前架构不支持（如非 x64 Linux
  /// 不能复用 `linux-x64` 条目）时返回 null，由调用方按命名规则拼接或回退。
  String? downloadFor({
    required UpdateTarget target,
    String linuxArch = UpdateManifest.linuxX64Arch,
  }) {
    if (target == UpdateTarget.linux &&
        !UpdateManifest.isSupportedLinuxArch(linuxArch)) {
      return null;
    }
    return downloads[target.manifestKey];
  }
}

/// 更新目标的五个平台。发布资产命名与 `updates.json` 的 `downloads` key
/// 都按它分支；Android 是缺省值，保持与历史行为一致。
enum UpdateTarget {
  android('android-arm64'),
  windows('windows-x64'),
  macos('macos-universal'),
  linux('linux-x64'),
  ios('ios');

  const UpdateTarget(this.manifestKey);

  /// `updates.json` 的 `downloads` 里该平台的 key。
  final String manifestKey;

  /// 按 dart:io 的平台分支判断；其余回落 Android。
  /// iOS 必须单独分支：回落 Android 会拼出 APK 地址，而 Release 里
  /// 只有未签名 IPA，递给用户或侧载工具都装不上。
  static UpdateTarget current({
    required bool isWindows,
    required bool isMacos,
    required bool isLinux,
    required bool isIos,
  }) {
    if (isWindows) {
      return UpdateTarget.windows;
    }
    if (isMacos) {
      return UpdateTarget.macos;
    }
    if (isLinux) {
      return UpdateTarget.linux;
    }
    if (isIos) {
      return UpdateTarget.ios;
    }
    return UpdateTarget.android;
  }
}
