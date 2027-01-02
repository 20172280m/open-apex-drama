import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import 'apk_installer.dart';
import 'external_link.dart';
import 'update_downloader.dart';
import 'update_integrity.dart';
import 'update_manifest.dart' show UpdateTarget;
import 'update_service.dart';

/// 应用内直连下载的整条流程：进度对话框 → 落盘并通过完整性校验 →
/// 交给平台安装 / 打开；拿不到可信的包时回退网页下载。
class UpdateInApp {
  const UpdateInApp._();

  static int _probeNonce = 0;

  static Future<void> start(
    BuildContext context,
    UpdateInfo update,
    void Function(String message) snack, {
    @visibleForTesting bool? isLinuxOverride,
    @visibleForTesting Future<String?> Function()? linuxPreflightOverride,
    @visibleForTesting void Function(String url)? openWebOverride,
    @visibleForTesting
    Future<String?> Function(
      String assetUrl, {
      String? expectedSha256,
      void Function(double progress)? onProgress,
      void Function(UpdatePhase phase)? onPhase,
    })?
    downloadOverride,
  }) async {
    final void Function(String url) openFallback = openWebOverride ?? openWeb;
    // 资产没匹配上时 downloadUrl 是发布页：下回来的是 HTML，直接走网页。
    if (!UpdateIntegrity.isReleaseAsset(update.downloadUrl)) {
      snack('这个版本没有可直连的安装包，已为你打开网页下载');
      openFallback(update.downloadUrl);
      return;
    }
    // Linux 在弹窗下载前先做预检：打包沙箱（AppImage/Flatpak/Snap）、
    // 缺更新脚本、安装目录或其父目录不可写时直接打开 Release 页，避免白下几十 MB。
    final bool isLinux = isLinuxOverride ?? Platform.isLinux;
    if (isLinux) {
      final String? preflightError = linuxPreflightOverride != null
          ? await linuxPreflightOverride()
          : await checkLinuxInAppUpdate();
      if (!context.mounted) {
        return;
      }
      if (preflightError != null) {
        snack(preflightError);
        openFallback(
          releasePageUrlFor(update.downloadUrl, version: update.version),
        );
        return;
      }
    }
    final ValueNotifier<double> progress = ValueNotifier<double>(0);
    final ValueNotifier<UpdatePhase> phase = ValueNotifier<UpdatePhase>(
      UpdatePhase.downloading,
    );
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _progressDialog(update, progress, phase),
      ),
    );

    final String? path = downloadOverride != null
        ? await downloadOverride(
            update.downloadUrl,
            expectedSha256: update.sha256,
            onProgress: (double value) => progress.value = value,
            onPhase: (UpdatePhase value) => phase.value = value,
          )
        : await UpdateDownloader.download(
            update.downloadUrl,
            // GitHub 给了摘要就按它验；没有则由下载器要求两家独立来源一致。
            expectedSha256: update.sha256,
            onProgress: (double value) => progress.value = value,
            onPhase: (UpdatePhase value) => phase.value = value,
          );
    if (!context.mounted) {
      return;
    }
    Navigator.of(context, rootNavigator: true).pop(); // 关进度框
    await _installDownloaded(
      context,
      update,
      path,
      snack,
      openFallback: openFallback,
    );
  }

  static AlertDialog _progressDialog(
    UpdateInfo update,
    ValueNotifier<double> progress,
    ValueNotifier<UpdatePhase> phase,
  ) {
    return AlertDialog(
      title: ValueListenableBuilder<UpdatePhase>(
        valueListenable: phase,
        builder: (BuildContext context, UpdatePhase value, _) => Text(
          value == UpdatePhase.verifying
              ? '正在校验 v${update.version}'
              : '正在下载 v${update.version}',
        ),
      ),
      content: ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (BuildContext context, double value, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            LinearProgressIndicator(value: value < 0 ? null : value),
            const SizedBox(height: 12),
            Text(
              value < 0 ? '连接中…（服务端未返回大小）' : '${(value * 100).toStringAsFixed(0)}%',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  /// 下载结果的处理：没拿到包（下载失败或没通过校验）回退网页下载；拿到了
  /// 还要确认文件名是本平台该版本的约定命名，再交给平台安装流程。
  static Future<void> _installDownloaded(
    BuildContext context,
    UpdateInfo update,
    String? path,
    void Function(String message) snack, {
    void Function(String url) openFallback = openWeb,
  }) async {
    if (path == null) {
      snack('直连下载失败或未通过完整性校验，已为你打开网页下载');
      openFallback(update.downloadUrl);
      return;
    }
    final bool openable = UpdateDownloader.isOpenablePackage(
      path,
      version: update.version,
      target: UpdateTarget.current(
        isWindows: Platform.isWindows,
        isMacos: Platform.isMacOS,
        isLinux: Platform.isLinux,
        isIos: Platform.isIOS,
      ),
    );
    if (!openable) {
      snack('安装包不符合发布约定，已取消安装并为你打开网页下载');
      openFallback(update.downloadUrl);
      return;
    }
    if (Platform.isLinux) {
      // Linux 没有「系统安装器」可交合：tar.gz 既不能像 APK 那样唤起
      // 安装界面，open_filex 也只会交给归档管理器。改由随包的
      // `data/update.sh` 替换安装目录，本进程退出后由它接着做完。
      await _installLinux(
        context,
        update,
        path,
        snack,
        openFallback: openFallback,
      );
      return;
    }
    // Android 未授予「安装未知应用」时，系统会静默拦下安装器
    // （open_filex 仍返回 done），所以必须先查授权并引导去设置。
    if (Platform.isAndroid && !await ApkInstaller.canInstall()) {
      final bool opened = await ApkInstaller.openSettings();
      snack(
        opened
            ? '请先允许「安装未知应用」，返回后再次点击更新即可安装已下载的包'
            : '请到系统设置中允许本应用安装未知应用后重试',
      );
      return;
    }
    snack('下载完成，正在打开…');
    // Android：APK 拉起系统安装器；Windows：用系统默认方式打开
    // （zip 资源管理器可定位，后续发安装器 exe 后即为直接运行安装）。
    final OpenResult result = await OpenFilex.open(path);
    if (result.type != ResultType.done) {
      snack('无法自动打开安装包：${result.message}');
    }
  }

  /// 用系统浏览器打开更新相关的外部地址。地址在 [UpdateService] 已过
  /// 白名单，这里再挡一次 scheme：只有 http / https 才交给系统。
  static void openWeb(String url) {
    final Uri? uri = externalUri(url);
    if (uri == null) {
      return;
    }
    unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
  }

  /// 将 `/releases/download/v<ver>/<资产>` 转为同版本的 Release 页面地址
  /// （`/releases/tag/v<ver>`）；若本身已不是资产直链则原样返回。
  /// Linux 应用内更新受阻时回退 Release 页，避免浏览器触发无用的直接下载。
  static String releasePageUrlFor(String downloadUrl, {String? version}) {
    final Uri? uri = Uri.tryParse(downloadUrl);
    if (uri == null || !UpdateIntegrity.isReleaseAsset(downloadUrl)) {
      return downloadUrl;
    }
    final List<String> segments = uri.pathSegments;
    final int releaseIdx = segments.length - 4;
    final String rawTag = segments[releaseIdx + 2];
    final String? trimmedVersion = version?.trim();
    final String tag = rawTag.isNotEmpty
        ? rawTag
        : (trimmedVersion != null && trimmedVersion.isNotEmpty
              ? 'v$trimmedVersion'
              : '');
    if (tag.isEmpty) {
      return downloadUrl;
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      pathSegments: <String>[
        ...segments.sublist(0, releaseIdx),
        'releases',
        'tag',
        tag,
      ],
    ).toString();
  }

  /// Linux 应用内更新预检：检查打包沙箱环境变量、`data/update.sh` 存在性，
  /// 以及安装目录与上级目录的可写性。
  ///
  /// 返回 null 表示满足应用内更新前提；返回非空中文提示表示不能就地替换，
  /// 调用方应直接提示并打开 Release 页，不触发下载。
  static Future<String?> checkLinuxInAppUpdate({
    String? appDir,
    Map<String, String>? environment,
    Future<bool> Function(Directory dir)? isDirectoryWritable,
    Future<bool> Function(String scriptPath)? scriptExists,
  }) async {
    final Map<String, String> env = environment ?? Platform.environment;
    final String? packagedEnv = _detectLinuxPackagedEnv(env);
    if (packagedEnv != null) {
      return '当前为 $packagedEnv 环境，不支持应用内直接更新，已为你打开 Release 页';
    }

    final String resolvedAppDir = _normalizeDirPath(
      appDir ?? File(Platform.resolvedExecutable).parent.path,
    );
    final String scriptPath = linuxUpdateScriptPath(resolvedAppDir);
    final bool hasScript = scriptExists != null
        ? await scriptExists(scriptPath)
        : await File(scriptPath).exists();
    if (!hasScript) {
      return '未找到更新脚本，不支持应用内直接更新，已为你打开 Release 页';
    }

    final Future<bool> Function(Directory) checkWritable =
        isDirectoryWritable ?? _probeDirectoryWritable;
    final Directory installDir = Directory(resolvedAppDir);
    if (!await checkWritable(installDir)) {
      return '安装目录不可写，不支持应用内直接更新，已为你打开 Release 页';
    }
    final Directory parentDir = installDir.parent;
    if (parentDir.path != installDir.path && !await checkWritable(parentDir)) {
      return '安装目录的上级目录不可写，不支持应用内直接更新，已为你打开 Release 页';
    }
    return null;
  }

  static String? _detectLinuxPackagedEnv(Map<String, String> env) {
    bool isSet(String key) => (env[key] ?? '').trim().isNotEmpty;
    if (isSet('APPIMAGE')) {
      return 'AppImage';
    }
    if (isSet('FLATPAK_ID')) {
      return 'Flatpak';
    }
    if (isSet('SNAP')) {
      return 'Snap';
    }
    return null;
  }

  static String _normalizeDirPath(String path, {bool? isWindows}) {
    final bool windows = isWindows ?? Platform.isWindows;
    String normalized = path;
    while (normalized.length > 1) {
      final bool trailingSep =
          normalized.endsWith('/') || (windows && normalized.endsWith('\\'));
      if (!trailingSep) {
        break;
      }
      if (windows && normalized.length == 3 && normalized[1] == ':') {
        break;
      }
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  /// 仅测试用：验证不同平台下目录末尾分隔符规范化（Linux 保留字面 `\`）。
  @visibleForTesting
  static String normalizeDirPathForTest(String path, {bool? isWindows}) =>
      _normalizeDirPath(path, isWindows: isWindows);

  /// 用真实探针文件创建并立即删除的方式检测目录是否可写，避免只读挂载、
  /// ACL 等场景下权限位误判。探针文件名带 pid/时间戳/序号，finally 清理。
  static Future<bool> _probeDirectoryWritable(Directory dir) async {
    final int nonce = ++_probeNonce;
    final int stamp = DateTime.now().microsecondsSinceEpoch;
    final File probe = File(
      '${dir.path}${Platform.pathSeparator}'
      '.apexduanju-write-probe-$pid-$stamp-$nonce.tmp',
    );
    try {
      await probe.create(exclusive: true);
      return true;
    } on FileSystemException {
      return false;
    } catch (_) {
      return false;
    } finally {
      await _deleteQuietly(probe);
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // 清理失败不再抛出，避免覆盖上层真实错误。
    }
  }

  /// 更新脚本的位置：`<安装目录>/data/update.sh`，由
  /// `linux/CMakeLists.txt` 装进 bundle 的 `data/`。手动解压运行与装到
  /// `~/.local/opt` 两种装法下，它都在可执行文件的兄弟目录里。
  static String linuxUpdateScriptPath(String appDir) =>
      '$appDir${Platform.pathSeparator}data'
      '${Platform.pathSeparator}update.sh';

  /// 下载好的 tar.gz 先拷到安装目录里：update.sh 只做同文件系统的
  /// rename，替换才是原子的（跨文件系统的 mv 是「先复制再删」，中途
  /// 崩溃会留下半个目录）。
  static String linuxStagedTarballPath(String appDir) =>
      '$appDir${Platform.pathSeparator}apexduanju.update.tar.gz';

  /// 仅测试用：暴露 Linux 安装落盘与脚本拉起兜底逻辑。
  @visibleForTesting
  static Future<void> installLinuxForTest(
    BuildContext context,
    UpdateInfo update,
    String tarballPath,
    void Function(String message) snack, {
    required String appDir,
    Map<String, String>? environment,
    void Function(String url)? openWebOverride,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcessOverride,
    Future<void> Function()? exitOverride,
  }) => _installLinux(
    context,
    update,
    tarballPath,
    snack,
    appDirOverride: appDir,
    environmentOverride: environment,
    openFallback: openWebOverride ?? openWeb,
    startProcessOverride: startProcessOverride,
    exitOverride: exitOverride,
  );

  /// Linux 应用内更新：确认 → 拷包 → 起 `update.sh`（detached）→ 自己退出。
  ///
  /// 关键顺序：脚本先校验、解压到暂存目录，再等本进程退出，最后才做
  /// 两次 rename。所以「包坏了 / 磁盘满了 / 目录没权限」都发生在旧版本
  /// 还完好的时候，用户重开应用仍是原来的版本。
  static Future<void> _installLinux(
    BuildContext context,
    UpdateInfo update,
    String tarballPath,
    void Function(String message) snack, {
    String? appDirOverride,
    Map<String, String>? environmentOverride,
    void Function(String url) openFallback = openWeb,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcessOverride,
    Future<void> Function()? exitOverride,
  }) async {
    final String appDir = _normalizeDirPath(
      appDirOverride ?? File(Platform.resolvedExecutable).parent.path,
    );
    final String scriptPath = linuxUpdateScriptPath(appDir);
    final String releasePage = releasePageUrlFor(
      update.downloadUrl,
      version: update.version,
    );

    void webFallback(String message) {
      if (context.mounted) {
        snack(message);
      }
      openFallback(releasePage);
    }

    final String? preflightError = await checkLinuxInAppUpdate(
      appDir: appDir,
      environment: environmentOverride,
    );
    if (preflightError != null) {
      webFallback(preflightError);
      return;
    }
    if (!context.mounted) {
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('重启并安装更新'),
        content: const Text('应用将关闭，安装完成后会自动重新打开。收藏与观看记录不受影响。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('安装'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    final String staged = linuxStagedTarballPath(appDir);
    try {
      await File(tarballPath).copy(staged);
    } catch (_) {
      await _deleteQuietly(File(staged));
      // 装到 /opt 之类需要提权的位置时会走到这里。
      webFallback('安装目录不可写，不支持应用内直接更新，已为你打开 Release 页');
      return;
    }
    try {
      if (startProcessOverride != null) {
        await startProcessOverride(
          'bash',
          <String>[scriptPath, staged, appDir, '$pid'],
        );
      } else {
        // detached：本进程马上要退出，脚本必须活下来接管后续步骤。
        await Process.start(
          'bash',
          <String>[scriptPath, staged, appDir, '$pid'],
          mode: ProcessStartMode.detached,
        );
      }
    } catch (_) {
      // 拉起更新脚本失败时立即清理已拷贝的暂存包，避免目录残留垃圾。
      await _deleteQuietly(File(staged));
      webFallback('无法启动更新程序，已为你打开 Release 页');
      return;
    }
    if (context.mounted) {
      snack('正在安装更新，应用即将重启…');
    }
    if (exitOverride != null) {
      await exitOverride();
      return;
    }
    // 先关窗让引擎正常收尾；万一这版 embedder 不理会关窗、或关窗后进程
    // 还挂着，1.5 秒后强制退出兜底——脚本要等本进程 pid 消失才动手。
    SystemNavigator.pop();
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    exit(0);
  }
}
