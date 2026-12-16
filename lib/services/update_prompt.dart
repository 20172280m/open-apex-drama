import 'dart:io';

import 'package:flutter/material.dart';

import '../widgets/simple_markdown.dart';
import '../app_state/update_channel_prefs.dart';
import 'update_in_app.dart';
import 'update_notes.dart';
import 'update_service.dart';

/// 检查更新并按需弹窗。设置页 / 「我的」页共用（带反馈提示），启动时
/// 走 [silent]：失败、已是最新都静默，只有发现新版才弹窗。
///
/// 弹窗提供两种更新方式：
/// - 直连下载：应用内经国内中转链下载并通过完整性校验（见
///   [UpdateDownloader] / [UpdateInApp]），拿不到可信的包时回退网页下载；
/// - 网页下载：打开浏览器到下载页（原行为）。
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
    final bool inAppDownload = !Platform.isMacOS;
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
              UpdateInApp.openWeb(update!.downloadUrl);
            },
            child: const Text('网页下载'),
          ),
          if (inAppDownload)
            FilledButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                UpdateInApp.start(context, update!, snack);
              },
              child: const Text('直连下载'),
            ),
        ],
      ),
    );
  }
}
