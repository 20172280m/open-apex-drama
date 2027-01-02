import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../widgets/simple_markdown.dart';
import '../app_state/update_channel_prefs.dart';
import 'update_in_app.dart';
import 'update_integrity.dart';
import 'update_manifest.dart';
import 'update_notes.dart';
import 'update_service.dart';

/// 检查更新并按需弹窗。设置页 / 「我的」页共用（带反馈提示），启动时
/// 走 [silent]：失败、已是最新都静默，只有发现新版才弹窗。
///
/// 弹窗提供两种（iOS 三种）更新方式：
/// - 直连下载：应用内经国内中转链下载并通过完整性校验（见
///   [UpdateDownloader] / [UpdateInApp]），拿不到可信的包时回退网页下载；
/// - 网页下载：打开浏览器到下载页（原行为）。
/// - iOS 侧载直装：探测到 SideStore / AltStore 已安装时把 IPA 直链
///   递给它（`<scheme>://install?url=…`），由工具下载、签名、安装；
///   未安装或地址不是 IPA 直链时不展示该按钮。
class UpdatePrompt {
  const UpdatePrompt._();

  static Future<void> check(
    BuildContext context, {
    required String currentVersion,
    bool silent = false,
  }) async {
    if (!UpdateService.isSupported) {
      return;
    }
    UpdateInfo? update;
    String? error;
    try {
      update = await UpdateService.check(
        currentVersion,
        channel: updateChannelNotifier.value,
      );
    } on UpdateException catch (e) {
      error = e.message;
    } catch (_) {
      error = '网络异常，请稍后重试';
    }
    if (!context.mounted) {
      return;
    }
    void snack(String message) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }

    if (error != null) {
      if (!silent) {
        snack('检查失败：$error');
      }
      return;
    }
    if (update == null) {
      if (!silent) {
        snack('当前已是最新版本');
      }
      return;
    }
    // macOS 不提供应用内「直连下载」：包是 zip，下载完只能用系统默认程序
    // 打开（资源管理器定位），而替换正在运行的 .app 需要先杀掉自己再起辅助
    // 进程——分发场景下不划算。macOS 直接给网页下载，用户自己拖进「应用
    // 程序」。同时这也绕开了 open_filex 没有 macOS 实现的问题。
    // iOS 同理不给「直连下载」（应用内下载完也装不上）：包是未签名 IPA，
    // 只能用 AltStore / SideStore 等工具侧载。检测到工具已安装时改递
    // 直装 scheme，由工具自己下载、签名、安装；没装则只给网页下载。
    // 非 x64 Linux 或下载地址已回退到 Release 页时同样不展示「直连下载」，
    // 直接引导打开 Release 页。
    final String webUrl = webDownloadUrl(update);
    final bool inAppDownload = canOfferInAppDownload(downloadUrl: webUrl);
    final String? sideloadScheme = Platform.isIOS
        ? await _detectSideloadScheme()
        : null;
    final String? sideloadUrl = buildSideloadInstallUrl(
      scheme: sideloadScheme,
      downloadUrl: update.downloadUrl,
    );
    if (!context.mounted) {
      return;
    }
    // 正文里的下载徽章、链接与图片在弹窗里是噪音（弹窗自带下载按钮），
    // 统一整理成纯文字；整段被摘空时用兜底文案。
    final String notes = UpdateNotes.sanitize(update.notes);
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(
          update!.isPrerelease
              ? '发现新版本 v${update.version}（预发布）'
              : '发现新版本 v${update.version}',
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: SingleChildScrollView(
            child: SimpleMarkdown(
              notes.isEmpty ? '性能优化与问题修复。' : notes,
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('稍后'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              UpdateInApp.openWeb(webUrl);
            },
            child: Text(
              UpdateIntegrity.isReleaseAsset(webUrl) ? '网页下载' : '打开 Release 页',
            ),
          ),
          if (inAppDownload)
            FilledButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                UpdateInApp.start(context, update!, snack);
              },
              child: const Text('直连下载'),
            ),
          if (sideloadUrl != null)
            FilledButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                _openSideloadInstall(
                  context,
                  sideloadUrl,
                  update!.downloadUrl,
                  snack,
                );
              },
              child: Text(
                sideloadScheme == 'sidestore'
                    ? '用 SideStore 安装'
                    : '用 AltStore 安装',
              ),
            ),
        ],
      ),
    );
  }

  /// 计算「网页下载 / 打开 Release 页」按钮打开的地址：非 x64 Linux 即使
  /// 拿到资产直链也回退到 Release 页面，避免在浏览器里误下 x64 压缩包。
  @visibleForTesting
  static String webDownloadUrl(
    UpdateInfo update, {
    bool? isLinux,
    String? linuxArch,
  }) {
    final bool linux = isLinux ?? Platform.isLinux;
    if (linux) {
      final String effectiveArch =
          linuxArch ??
          UpdateManifest.currentLinuxArchToken() ??
          UpdateManifest.linuxX64Arch;
      if (!UpdateManifest.isSupportedLinuxArch(effectiveArch)) {
        return UpdateInApp.releasePageUrlFor(
          update.downloadUrl,
          version: update.version,
        );
      }
    }
    return update.downloadUrl;
  }

  /// 是否展示应用内「直连下载」按钮：
  /// - macOS / iOS 不走应用内包替换；
  /// - Linux 仅 x64 支持应用内 tar.gz 更新，非 x64 直接引导打开 Release 页；
  /// - [downloadUrl] 已是 Release 页（非资产直链）时同样不展示。
  @visibleForTesting
  static bool canOfferInAppDownload({
    required String downloadUrl,
    bool? isMacos,
    bool? isIos,
    bool? isLinux,
    String? linuxArch,
  }) {
    final bool macos = isMacos ?? Platform.isMacOS;
    final bool ios = isIos ?? Platform.isIOS;
    if (macos || ios) {
      return false;
    }
    final bool linux = isLinux ?? Platform.isLinux;
    if (linux) {
      final String effectiveArch =
          linuxArch ??
          UpdateManifest.currentLinuxArchToken() ??
          UpdateManifest.linuxX64Arch;
      if (!UpdateManifest.isSupportedLinuxArch(effectiveArch)) {
        return false;
      }
    }
    return UpdateIntegrity.isReleaseAsset(downloadUrl);
  }

  /// 探测 iOS 上已安装的侧载工具（SideStore 优先，其次 AltStore）。
  /// 探测需 Info.plist 的 `LSApplicationQueriesSchemes` 声明这两个
  /// scheme（见 ios/Runner/Info.plist），未声明时 `canLaunchUrl` 恒假。
  /// 探测异常（无通道的测试环境等）按未安装处理，不阻断弹窗。
  static Future<String?> _detectSideloadScheme() async {
    bool sideStoreInstalled = false;
    bool altStoreInstalled = false;
    try {
      sideStoreInstalled = await canLaunchUrl(Uri.parse('sidestore://'));
    } on Object {
      sideStoreInstalled = false;
    }
    try {
      altStoreInstalled = await canLaunchUrl(Uri.parse('altstore://'));
    } on Object {
      altStoreInstalled = false;
    }
    return pickSideloadScheme(
      sideStoreInstalled: sideStoreInstalled,
      altStoreInstalled: altStoreInstalled,
    );
  }

  /// 两个工具都装了时优先 SideStore：设备端运行，不需要电脑常驻
  /// AltServer；其次 AltStore；都没装返回 null。
  static String? pickSideloadScheme({
    required bool sideStoreInstalled,
    required bool altStoreInstalled,
  }) {
    if (sideStoreInstalled) {
      return 'sidestore';
    }
    if (altStoreInstalled) {
      return 'altstore';
    }
    return null;
  }

  /// 仅测试用：暴露 [pickSideloadScheme]（探测走平台通道，宿主机测不到）。
  @visibleForTesting
  static String? pickSideloadSchemeForTest({
    required bool sideStoreInstalled,
    required bool altStoreInstalled,
  }) => pickSideloadScheme(
    sideStoreInstalled: sideStoreInstalled,
    altStoreInstalled: altStoreInstalled,
  );

  /// 拼侧载工具的直装链接 `<scheme>://install?url=<IPA 直链>`。
  /// scheme 为空（未探测到工具）或下载地址不是 IPA 直链（如回落到
  /// Release 页面）时返回 null，由调用方隐藏直装按钮。
  static String? buildSideloadInstallUrl({
    required String? scheme,
    required String downloadUrl,
  }) {
    if (scheme == null || scheme.isEmpty) {
      return null;
    }
    final Uri? uri = Uri.tryParse(downloadUrl);
    if (uri == null || !uri.path.toLowerCase().endsWith('.ipa')) {
      return null;
    }
    return '$scheme://install?url=${Uri.encodeComponent(downloadUrl)}';
  }

  /// 仅测试用：暴露 [buildSideloadInstallUrl]。
  @visibleForTesting
  static String? buildSideloadInstallUrlForTest({
    required String? scheme,
    required String downloadUrl,
  }) => buildSideloadInstallUrl(scheme: scheme, downloadUrl: downloadUrl);

  /// 唤起侧载工具直装：工具自己下载 IPA 并用用户 Apple ID 签名安装，
  /// 本应用拿不到安装结果。唤起失败回退网页下载。
  static Future<void> _openSideloadInstall(
    BuildContext context,
    String installUrl,
    String downloadUrl,
    void Function(String message) snack,
  ) async {
    bool opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(installUrl),
        mode: LaunchMode.externalApplication,
      );
    } on Object {
      opened = false;
    }
    if (!context.mounted || opened) {
      return;
    }
    snack('打开侧载工具失败，已为你打开网页下载');
    UpdateInApp.openWeb(downloadUrl);
  }
}
