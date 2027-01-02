# 构建指南

## 环境要求

| 平台 | 要求 |
|---|---|
| 通用 | Flutter stable。CI 统一钉 `3.47.9`（`FLUTTER_VERSION`），`pubspec.yaml` 的 Dart 约束为 `sdk: ^3.13.7`；本地建议对齐 3.47.9，减少模板与 lockfile 差异 |
| Android | Android SDK + 构建工具链、JDK 17（CI 用 temurin 17，AGP 9.1.0 / Kotlin 2.4.0），`flutter doctor` 全绿；运行需 Android 7.0+ |
| Windows | Visual Studio 2022「使用 C++ 的桌面开发」工作负载（需含 MSVC Redistributable，打包脚本要从中拷 app-local CRT），运行需 Win10/11 x64 |
| Windows 打包 | 可选 Inno Setup 6（脚本在 `..\.tooling\InnoSetup6\ISCC.exe` 与两个 `Program Files` 标准目录下查找 ISCC，找不到时只出 zip 不出 setup.exe） |
| iOS | macOS + 完整 Xcode，编译用 **iOS SDK ≥ 27.1**（CI 用 `xcode-27` runner 并校验 `DTSDKName`）；部署目标与运行版本为 iOS 15.0+ |
| macOS | 完整 Xcode（只有命令行工具不够，`flutter build macos` 会直接报 `Xcode not installed`）+ Go（脚本自检要求 1.22+，CI 用 1.27.x），运行需 macOS 13.0+（Intel x86_64 / Apple Silicon arm64） |
| Linux（实验性） | Flutter Linux 桌面工具链、GTK 3、libmpv 开发包，以及 Go 1.22 以上（CI 用 1.27.x，构建期编 SDK 原生桥）；官方 CI 包固定在 `ubuntu-24.04` 构建 |

Android 构建已配置国内镜像：Gradle wrapper 走腾讯源（`android/gradle/wrapper/gradle-wrapper.properties`），
Maven 依赖走阿里云源（`android/settings.gradle.kts` 与 `android/build.gradle.kts`）。

## 常用命令

```bash
flutter pub get                       # 拉取依赖
flutter run                           # 调试运行（--dart-define=USE_MOCK=true 启动纯演示数据）
flutter analyze                       # 静态检查（CI 要求零 issue）
flutter test                          # 单元 / widget 测试
flutter build apk --release --split-per-abi  # Android：按 ABI 分包
flutter build windows --release       # Windows 产物（build/windows/x64/runner/Release）
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1
                                      # Windows 打包：便携版 zip + Inno Setup 安装器（产物在 dist/）
flutter build ios --release --no-codesign   # iOS：未签名 Runner.app（需在 Mac 上构建）
./tool/build_macos_sdk.sh             # macOS：Go SDK → universal 静态库（macos/Frameworks/）
./tool/package_macos.sh               # macOS 打包：编 SDK + 构建 + ad-hoc 签名 + zip（产物在 dist/）
flutter build linux --release         # Linux：bundle（build/linux/<架构>/release/bundle/）
```

## Windows 打包说明

`tool/package_windows.ps1` 不只是压缩 `flutter build windows --release` 的目录：

1. 先跑 `flutter build windows --release`，从 `pubspec.yaml` 解析三位版本号（忽略 `+build`）。
2. 通过 `vswhere`（扫描 `-all` 的 VS / Build Tools）或 `VCToolsRedistDir` 找到**最新** MSVC Redist，
   把 `msvcp140.dll`、`vcruntime140.dll`、`vcruntime140_1.dll` 拷进 Release 目录（app-local CRT）。
   这样纯净 Windows 不会弹缺 DLL，也能避开旧系统运行库（< 14.40）在 `MSVCP140!mtx_do_lock` 上的崩溃。
   **构建机上找不到 VC++ Redist 时脚本直接报错**，不会产出缺运行库的 zip。
3. 把整个 Release 目录压成 `dist/ApexDrama-<版本>-windows-x64.zip`。
4. 找到 ISCC 时调用 `tool/windows_installer.iss` 出 `dist/ApexDrama-<版本>-windows-x64-setup.exe`；
   找不到只警告并跳过安装器。

可选的本地退出冒烟测试（默认重复 3 次启动、关窗并校验进程退出码）：

```powershell
powershell -ExecutionPolicy Bypass -File tool\test_windows_exit.ps1
```

## iOS 构建（未签名 IPA）

iOS 包**未签名**，需用 AltStore / SideStore / Sideloadly 自签安装；不能走应用内直连下载覆盖安装
（应用内更新给网页下载，检测到已装 SideStore / AltStore 时也可用 SideStore 链接拉起）。

在 Mac 本地构建：

```bash
flutter pub get
flutter build ios --release --no-codesign
# 产物：build/ios/iphoneos/Runner.app
```

要打出与 Release 命名一致的 IPA（`Payload/` 结构，CI 同款打包法）：

```bash
cd build/ios/iphoneos
rm -rf Payload && mkdir -p Payload
cp -r Runner.app Payload/
ditto -c -k --sequesterRsrc --keepParent Payload ApexDrama-<版本>_ios_unsigned.ipa
```

注意两点：

- **Xcode / SDK 版本门禁**：iPhone Duo 内屏铺满要求编译 SDK ≥ 27.1（`IPHONEOS_DEPLOYMENT_TARGET`
  仍保持 15.0）。用低于 27.1 的 SDK 打出的包能装，但在 Duo 上内屏只居中留白。CI 会读
  `Runner.app/Info.plist` 的 `DTSDKName` 拦截过旧 SDK。
- `ios/Podfile` 已入库，CocoaPods 由 `flutter build ios` 自动触发（首次构建需联网拉 pods）。

没有 Mac 时走手动工作流 `.github/workflows/ios.yml`：Actions → **Build iOS IPA (unsigned)** →
Run workflow（`xcode-27` runner），产物上传为 artifact `ios-ipa`，不创建 Release。若 job 排队约
15 分钟后被取消且 steps 为空，是 `xcode-27` runner 池容量紧张未分到机器，重跑该 job 即可。

## Linux 桌面开发

在 Ubuntu 24.04 或 Debian 12/13 上安装构建依赖和播放运行库（Go 在 PATH 里，或用 `GO=/path/to/go` 指定）：

```bash
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev libstdc++-12-dev libmpv-dev libepoxy-dev
flutter pub get
flutter run -d linux
flutter build linux --release
```

可执行文件和运行资源位于 `build/linux/<架构>/release/bundle/`。Linux 与其余平台一样走 SDK
直连：`openhongguo` 插件的 `linux/` 实现在构建期用 Go 把 SDK 核心编成
`libopenhongguo.so`，再随插件拷进 bundle（源码目录只读，编译产物落在 CMake binary dir）。
首次构建会多花一两分钟编 Go 核心；`--dart-define=USE_MOCK=true` 仍可启动纯演示数据版，
`--dart-define=LINUX_SDK_BRIDGE=false` 则用于不含原生桥的裁剪构建。

### 发布包、运行库与 glibc

发版由 CI 在 `ubuntu-24.04` 上构建，把 `build/linux/x64/release/bundle/` 打成
`ApexDrama-<版本>-linux-x64.tar.gz`（解压得到 `bundle/`）。CI 钉死 24.04 而不用滚动的
`ubuntu-latest`（后者 glibc 更高，编出的包会无法在 24.04 运行）。

包内**不含 libmpv**，运行需系统安装：Ubuntu 24.04 / Debian 13 装 `libmpv2`（提供 `libmpv.so.2`），
Ubuntu 20.04 / 22.04 包名是 `libmpv1`。官方 CI 产物链的是 `libmpv.so.2`，且二进制依赖到
`GLIBC_2.38`——因此在 Ubuntu 20.04（glibc 2.31）/ 22.04（glibc 2.35）上**官方 tar.gz 跑不起来**。
要在 20.04 / 22.04 使用，需在对应系统上用上面的命令源码构建。

Linux 观看历史与收藏保存在本机；`WebDavSyncController.isSupported` 目前排除了 Linux，
云同步入口不挂载。

### 安装与应用内更新

应用内更新已接入 Linux：`update_service` 挑 `ApexDrama-<版本>-linux-x64.tar.gz`，下载完成后由
随包的 `data/update.sh`（`linux/runner/update.sh`，CMake 装进 `bundle/data/`）先解压校验、等旧
进程退出，再两次 rename 替换安装目录并重新拉起（失败自动回滚旧目录，日志在
`<安装目录父级>/<目录名>-update.log`）。手动解压运行和 `tool/install.sh` 装的目录都适用
（安装目录与其父目录需在**同一文件系统**且当前用户可写）。

本地一键安装 / 升级（默认装到 `~/.local/opt/apexduanju`，并写菜单项、图标和 `~/.local/bin` 软链）：

```bash
bash tool/install.sh
# 可选环境变量：APEX_VERSION=x.y.z（指定版本）、APEX_TARBALL=/path/to.tar.gz（离线包）、
# APEX_PREFIX=/custom/dir（改安装目录）
```

注意：`tool/install.sh` 头注释里写的
`curl .../releases/latest/download/ApexDrama-install.sh | bash` 链接当前是 **404**——CI 只上传
7 个安装包资产，不上传该脚本。不要往 Release 正文或 README 放这个链接，直接用本地脚本或手动解压。

封面是 HEIC 时 Linux 引擎解不了（`Invalid image data`），与 Windows 一样由随包的
`linux/heic_so/`（libheif + libde265 + shim）在应用内解码兜底；构建命令与产物核对见
`tool/build_heic_dlls.md`（预编译 `.so` 已入库，平时构建直接拷贝）。三个 `.so` 由
`linux/CMakeLists.txt` 装进 `bundle/lib/`，Dart 侧按 `Platform.resolvedExecutable` 的 `lib/`
兄弟目录加载。

在 VNC 等软件 OpenGL 会话中，显式设置 `LIBGL_ALWAYS_SOFTWARE=1` 会让启动器使用 Skia 渲染。Debian 12 + TigerVNC 已验证此配置下视频帧可以正常刷新。

```bash
LIBGL_ALWAYS_SOFTWARE=1 flutter run -d linux

# 从构建出的 bundle 启动（以 x64 为例）
cd build/linux/x64/release/bundle
LIBGL_ALWAYS_SOFTWARE=1 ./apexduanju
```

## 版本号

本地打包脚本（如 `package_windows.ps1`）从 `pubspec.yaml` 解析 `<major>.<minor>.<patch>+<buildNumber>`
的三位版本号（忽略 `+build`），`buildNumber = major*100 + minor*10 + patch`。
版本自增脚本用法、单数字 patch 约束、CI 以 tag 为准与分 ABI versionCode 偏移规则统一见
[release.md](release.md#版本号规则)，本节不再重复维护。

## Android 签名

本地 release 构建在缺少 `android/key.properties` 时回退 debug 签名，**仅限本地开发测试**。
正式包必须用固定 release keystore：CI 的 runner 每次生成的 debug.keystore 都不同，用 debug
签名发版会让所有用户无法覆盖升级；CI 缺签名 Secrets 会直接报错退出，不会回退临时签名。

1. 生成 keystore（**不要提交到仓库**，`.gitignore` 已拦截 `*.jks` / `*.keystore` / `key.properties`），
   文件放在仓库外保存并离线备份密码与证书指纹：

   ```bash
   keytool -genkey -v -keystore <你的签名>.jks -keyalg RSA -keysize 2048 -validity 36500 -alias <别名>
   ```

2. 在 `android/` 下创建 `key.properties`（脚本按 UTF-8 读取，keystore 路径可含中文）：

   ```properties
   storeFile=<keystore 绝对路径>
   storePassword=<store 密码>
   keyAlias=<别名>
   keyPassword=<key 密码>
   ```

   存在该文件时 release 构建自动切换正式签名；删除即回退 debug。CI 使用 Secrets
   `ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` /
   `ANDROID_KEY_PASSWORD` 还原 `key.properties`。

3. 校验签名（正式包应为 `CN=ApexDrama`，出现 `CN=Android Debug` 说明配置没生效）：

   ```bash
   apksigner verify --print-certs build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
   ```

## 产物命名约定

应用内更新按 Release 资产文件名筛选，命名不符会回退到 Release 页面。完整的 7 个资产命名表、
前缀细节与各平台更新方式统一维护在 [release.md](release.md#产物命名约定)。

## macOS 分发

走免费分发：`tool/package_macos.sh` 只做 **ad-hoc 签名**（`codesign -s -`），
没有 Developer ID 证书，也不做 Apple 公证。

脚本产物 `dist/ApexDrama-<版本>-macos-universal.zip` 内有三个顶层条目：`ApexDrama.app`、
`首次打开.command` 和 `使用说明.txt`。用户侧首次打开会被 Gatekeeper 拦下（「无法验证开发者」
或「已损坏」），两种解法：

- 把 `ApexDrama.app` 与「首次打开.command」放在同一目录，双击 `.command` 自动清隔离标记并打开
  （若 `.command` 被拦，右键 → 打开；拖到「应用程序」里的 App 也会一并处理）；
- 或在终端手动执行（macOS 15 起 Finder 右键「打开」不再能绕过，也可去「系统设置 → 隐私与安全性 → 仍要打开」）：

  ```bash
  xattr -dr com.apple.quarantine /Applications/ApexDrama.app
  ```

应用内更新在 macOS 上只给「网页下载」：包是 zip，替换正在运行的 `.app` 需要先杀掉自己再起辅助
进程，不划算。`UpdatePrompt` 按 `Platform.isMacOS` 隐藏「直连下载」按钮，`update_service` 按
资产名里的 `macos` 挑选 zip。

## macOS 的 SDK 接入方式

SDK fork 的 Flutter 包的 `flutter.plugin.platforms` 只有 android / ios /
windows，没有 macos，所以 **macOS 不走插件**，改由 Runner 自己实现同名
MethodChannel：

```
Dart (package:openhongguo)
  └─ MethodChannel 'dev.openhongguo/flutter'
       └─ macos/Runner/OpenhongguoPlugin.swift   ← Runner 内实现
            └─ libopenhongguo.a（Go c-archive，universal）
```

- `tool/build_macos_sdk.sh` 用 SDK 的 `bindings/windowspoc/main.go`（纯 Go +
  标准库 cgo，导出 5 个 `OHG*` 函数）编 `darwin/amd64` 与 `darwin/arm64`，
  `lipo` 合成 `macos/Frameworks/libopenhongguo.a` 并校验 5 个导出符号。与 Windows 的
  `openhongguo.dll` 是同一份源码，不改 SDK。
- Swift 侧用 `macos/Runner/OpenhongguoBridge.h` 作桥接头，
  `OHGCall` 丢到并发队列（同步调用最长可阻塞 5 分钟），结果回主线程。
- **Go 1.27 的最小 macOS 版本是 13.0**（`cmd/link` 里写死），所以
  `MACOSX_DEPLOYMENT_TARGET` 提到 13.0；`media_kit_libs_macos_video`
  要求 12.0，两者取高。
- 沙盒关闭（`Release.entitlements` 里 `app-sandbox = false`）：沙盒下写
  `~/Downloads`、用 `Process` 拉起系统程序都会被拦，而本项目不上架
  Mac App Store。同时补了 `com.apple.security.network.client`——Flutter
  macOS 模板的 Release 配置默认没有这条，漏了会让 release 包的每个请求
  都失败。

静态库约 18 MB，`.gitignore` 已排除 `macos/Frameworks/`，构建时现编。

## macOS 本地构建（开发 / 测试包）

在 Mac 上拉下任意分支后打一个可直接跑的 `.app`，完整流程：

```bash
git fetch origin && git checkout <分支>
./tool/build_macos_sdk.sh     # 产物 macos/Frameworks/libopenhongguo.a，不入库
flutter pub get
flutter build macos --release
# 产物：build/macos/Build/Products/Release/apexduanju.app
```

要出分发 zip 走 `./tool/package_macos.sh`（默认先重编 SDK 静态库；已编过可用
`SKIP_SDK=1 ./tool/package_macos.sh` 复用现有 `.a`，CI 即这样调用）。打包脚本还会用
`lipo -archs` 强制校验 Runner 同时包含 `x86_64` 和 `arm64`，非 universal 直接失败。

### 坑点清单（按踩过的顺序）

1. **静态库必须现编，且 ref 不能漂移**。`libopenhongguo.a` 不入库，
   跳过 `build_macos_sdk.sh` 直接 `flutter build macos` 会在 Xcode 链接
   阶段失败。SDK 的核心版本由 `pubspec.yaml` 里 openhongguo 依赖的
   `ref` 决定，脚本启动时自动从 `pubspec.yaml` 读取 ref，无需手动传；
   需要覆盖时用 `OHG_REF=<commit> ./tool/build_macos_sdk.sh` 指定 commit，
   或用 `OHG_SDK_DIR=/path/to/sdk ./tool/build_macos_sdk.sh` 复用本地 SDK 检出（离线时有用）。

2. **全局 git override 会让 macOS 编出空 stub 插件**。如果本机
   `git config --global` 里配过 `url.<...>.insteadOf` 把 openhongguo
   重定向到别处，`flutter pub get` 会按 override 拉依赖，Flutter 走
   SPM 构建，Runner 内的 `OpenhongguoPlugin.swift` 被空 stub 顶替，
   表现是**启动黑屏 / 播放毫无反应**（v1.9.0 线上事故的根因）。
   构建前检查并清理：

   ```bash
   git config --global --get-regexp 'url\..*\.insteadof'
   ```

3. **`MACOSX_DEPLOYMENT_TARGET` 不要低于 13.0**：Go 1.27 的运行时
   在 `cmd/link` 里写死了最低 13.0，调低会在链接阶段报错（见上文）。

4. **构建机要有 Go 和 Xcode 命令行工具**（clang、lipo），缺了
   `build_macos_sdk.sh` 第一步就会退出并提示。

5. **Darwin 视频插件空 stub 门禁**：`media_kit_video` 在 git path 依赖布局下若走错 SPM
   分支会编成只有空 `register` 的 stub，症状是视频全黑但有声音和弹幕。CI 在 macOS 和 iOS
   出包后都会跑 `tool/verify_darwin_video_plugin.py` 检查产物里是否有真实 framework 与
   `VideoOutputManager.Create` 符号，本地手动打包后也可自行执行：

   ```bash
   python3 tool/verify_darwin_video_plugin.py macos dist/*-macos-universal.zip
   python3 tool/verify_darwin_video_plugin.py ios out/*.ipa
   ```

### 快速自检

构建完先确认两件事，避免「包能开但播放没反应」的无效测试：

```bash
# 静态库真的链进去了（空 stub 时这里没有 OHG 符号）
nm build/macos/Build/Products/Release/apexduanju.app/Contents/MacOS/apexduanju | grep OHGCall
# 跑起来不闪退、日志无 MissingPluginException
open build/macos/Build/Products/Release/apexduanju.app
```

## CI 工作流与自动发版

| 工作流 | 触发方式 | 做什么 |
|---|---|---|
| `.github/workflows/ci.yml` | PR、`master` push | Flutter 3.47.9 跑 `flutter analyze` + `flutter test`；另有 `build-linux` job 在 `ubuntu-24.04` 上 `flutter build linux --release` 并断言 `lib/libopenhongguo.so` 进了 bundle |
| `.github/workflows/release.yml` | 推送 `v*.*.*` tag | 5 个平台 job 并行构建，汇总 7 个资产发布到本仓 Release |
| `.github/workflows/ios.yml` | 仅手动（`workflow_dispatch`） | `xcode-27` runner 出未签名 IPA 并校验 SDK ≥ 27.1，上传 artifact `ios-ipa`（不发 Release） |
| `.github/workflows/sdk-ios-core.yml` | 仅手动 | 在 `macos-15` 用 Go 1.27.x + 指定版本 gomobile 重编 iOS `OpenhongguoCore.xcframework`（见下节） |
| `.github/workflows/contributors.yml` | 推送 `v*.*.*` tag（可手动） | 刷新 README `<!-- contributors:start/end -->` 之间的头像块，强推 bot 分支并开 PR（勿手改该区；合并细则见 [release.md](release.md)） |

### `release.yml` 流水线

推送 `v*.*.*` tag 触发 5 个平台并行构建与 `publish` 汇总。版本号回填、三模式判定（`stable` /
`pre-manual` / `pre-generated`）、7 个资产上传、预发布转正、常见失败与单 job 重跑方式全部维护在
[release.md](release.md#自动发版github-actions)，本地打包注意事项见本文其余各节。

## SDK 说明

项目通过 **git 依赖**引用水果平台短剧的非官方 SDK（Apache-2.0），指向自维护的 fork
[Sxuan-Coder/openhongguo](https://github.com/Sxuan-Coder/openhongguo)（`pubspec.yaml` 的
`ref` 锁定 commit），上游项目见 README 致谢：

- Android：预编译原生库（`core.jar` / `libgojni.so`）随 git 依赖分发，`pub get` 后即可构建。
  **重建 Android 原生库必须用 Go 1.26.3 及以上**：Go 1.26.0/1.26.1 在 32 位 Android 8.0–10
  （API 26–29）上调用被 seccomp 拦截的 `futex_time64`，进程收到 SIGSYS 直接闪退
  （[golang/go#77621](https://github.com/golang/go/issues/77621)）。上游 v0.4.0 的 `natives.tgz`
  仍是 Go 1.26.0 构建，直接取用会复现（见 [issue #15](https://github.com/Sxuan-Coder/open-apex-drama/issues/15)）。
- iOS：使用 fork 内**已提交的二进制** `bindings/flutter/ios/OpenhongguoCore.xcframework`，
  构建 App 时不会从 Go 源码现编（重编方式见下节）。
- Windows：fork 内含 cgo DLL 桥接与预编译 `openhongguo.dll`，源码构建完整可用；
  桥接的构建说明见 fork 仓库 `bindings/flutter/windows/BUILD_DLL.md`。
- Linux：fork 内含 `bindings/flutter/linux` 插件实现（C++ MethodChannel 桥），构建期用
  Go 把 SDK 核心编成 `libopenhongguo.so`，只支持 x86_64（构建时校验）。
- macOS：不走插件，由 Runner 链接现编的 universal 静态库（见上文「macOS 的 SDK 接入方式」）。
- 升级 SDK：在 fork 同步上游（或合入所需 PR）后，改 `pubspec.yaml` 中 `ref` 指向新 commit 并跑
  `flutter pub get`（同时更新 `pubspec.lock` 的 `resolved-ref`）。`ref` 必须写成带引号的字符串
  （纯数字 hash 不加引号会被 YAML 解析成数字，`pub get` 报 `ref must be a string`）。
  上游 release 不及时但上游 `main` 已含所需修复时，由维护者在 fork 从源码重建原生库、升插件版本
  并更新 `pubspec.yaml` 的 `ref`，不等上游 release（重建步骤见 fork 内 `bindings/flutter/windows/BUILD_DLL.md`）。

### iOS 原生核（xcframework）重编

iOS 的 Go 核是二进制入库的，SDK 改了签名 / 协议代码而漏重编 xcframework 时，App 照样能编能装，
只有 iOS 播放报错（例如缺新请求头导致 `ANONYMOUS_LIMITED`），而浏览、搜索、详情全部正常。

重编流程（本机 Windows 编不了 gomobile iOS 产物，走 CI）：

1. 手动运行 `.github/workflows/sdk-ios-core.yml`，输入 `ref`（fork 的 commit 或分支）和
   `flutter_layout=true`（默认 true：拷入 flutter 绑定目录并去掉 macOS 切片、改好 `Info.plist`）。
   脚本会 `go install` 与 `core/go.mod` 对齐的 `x/mobile` 版本并执行 `bindings/mobile/build.sh ios`。
2. 下载产物 artifact `OpenhongguoCore.xcframework`，覆盖 fork 的
   `bindings/flutter/ios/OpenhongguoCore.xcframework` 并提交到 fork（产物原始路径在
   `bindings/mobile/ios/`，不在 `bindings/ios/`）。
3. 把 App 的 `pubspec.yaml` 中 `ref` 更新为新 commit，`flutter pub get` 后重新构建 IPA。
