package com.apex.apexduanju

import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 仅用于应用内更新：查询「安装未知应用」授权状态并跳转授权页。
 * 实际安装仍交给系统安装器（open_filex 拉起）。
 * 另有设备环境通道：区分安卓手机 / 平板与电视 / 盒子（电视遥控模式默认值）。
 */
class MainActivity : FlutterActivity() {
    private companion object {
        const val CHANNEL = "apexduanju/install"
        const val DEVICE_CHANNEL = "apexduanju/device"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canRequestPackageInstalls" -> result.success(canRequestPackageInstalls())
                    "openInstallSettings" -> result.success(openInstallSettings())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTv" -> result.success(isTvEnvironment())
                    "showKeyboard" -> result.success(showKeyboard())
                    "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "isSurfaceCompatDevice" -> result.success(isSurfaceCompatDevice())
                    "setForceSurfaceTexture" -> {
                        setForceSurfaceProducerGlTextures(
                            call.argument<Boolean>("enabled") == true,
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * 电视类环境判定：Leanback 是 Android TV 认证设备的声明特性；杂牌盒子
     * 没过认证时，UiModeManager 报的 TELEVISION 兜底。两者取 OR。
     */
    private fun isTvEnvironment(): Boolean =
        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            (getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager)
                ?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION

    /**
     * 视频输出兼容名单（issue #150）：名单机型的 Amlogic HEVC 解码器向
     * Flutter 默认的 ImageReader Surface 分配输出缓冲失败（报 -1010），
     * 播放器回退软解；走 SurfaceTexture 分支后硬解正常。只放实测确认
     * 过的机型（DEVICE 与 MODEL 双条件，与报告者验证补丁同条件），
     * 新增机型在此追加。放在原生侧是让 Dart 侧探测保持无平台细节。
     */
    private fun isSurfaceCompatDevice(): Boolean =
        Build.DEVICE == "oneday" && Build.MODEL == "MIBOX4"

    /**
     * 置位 Flutter 引擎的 SurfaceProducer 全局开关：true 时此后创建的
     * SurfaceProducer 走 SurfaceTexture 分支（已创建的实例不受影响）。
     * 用反射设公开静态字段，避免编译期绑定引擎内部类——上游改名时
     * 只降级为默认路径，不让构建断裂；失败时按默认行为继续。
     */
    private fun setForceSurfaceProducerGlTextures(enabled: Boolean) {
        try {
            val rendererClass =
                Class.forName("io.flutter.embedding.engine.renderer.FlutterRenderer")
            rendererClass.getField("debugForceSurfaceProducerGlTextures")
                .setBoolean(null, enabled)
        } catch (_: Exception) {
            // 字段不存在 / 不可达时保持引擎默认输出，不影响其余功能。
        }
    }

    /**
     * 强制调起系统软键盘（电视端，issue #135）：电视上输入框只聚焦不弹键盘，
     * 必须对当前焦点视图用 SHOW_FORCED 强行显示。返回是否成功显示。
     * 注意：必须在主线程调用，MethodChannel 回调本来就在主线程。
     */
    private fun showKeyboard(): Boolean {
        val view = currentFocus ?: window?.decorView?.rootView ?: return false
        val imm = getSystemService(Context.INPUT_METHOD_SERVICE)
            as? InputMethodManager ?: return false
        return imm.showSoftInput(view, InputMethodManager.SHOW_FORCED)
    }

    /** Android 8.0 以下无按应用授权，一律视为已授权。 */
    private fun canRequestPackageInstalls(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()

    /** 打开本应用的「安装未知应用」设置页；无法打开返回 false。 */
    private fun openInstallSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false
        }
        return try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            true
        } catch (_: Exception) {
            false
        }
    }
}
