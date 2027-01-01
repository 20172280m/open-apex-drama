# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 项目概览

ApexDrama 是一个 Flutter 第三方短剧客户端，支持 Android / iOS / Windows / macOS / Linux。
iOS 包未签名（自签安装），已由维护者在 Mac 模拟器验证播放与基本使用正常。
数据来自非官方 SDK `openhongguo`（git 依赖指向自维护 fork，`ref` 锁 commit），匿名设备、免登录。
本文件记录开发期命令、项目结构、架构与踩坑；其他规则的查阅时机：

- 协作门禁与通用红线（**动手前必读**）：`AGENTS.md`（贡献者细则见 `CONTRIBUTING.md`）。
- 构建环境、打包脚本、本地签名配置模板：`docs/build.md`。
- 发版与发布契约（`docs/release.md`，**仅以下场景阅读**，日常开发不必加载）：执行发版或预发布转正，
  或修改版本号规则与发布脚本（`tool/bump_version.ps1`、`promote_release.ps1`、`build_release_notes.py`）、
  `updates.json`、Release 资产命名、`release.yml` / `contributors.yml`，以及应用内更新的资产命名或完整性契约。

## 常用命令

```bash
flutter pub get                                   # 依赖（含 git 依赖的 SDK 与预编译原生库）
flutter run                                       # 调试运行（默认设备）
flutter run -d windows                            # 桌面调试
flutter run --dart-define=USE_MOCK=true           # 用 Mock 数据启动（桌面开发常用）
flutter analyze                                   # 静态检查，必须零 issue
flutter test                                      # 全部单元 / widget 测试
flutter test test/watch_store_test.dart           # 单个测试文件
flutter test test/watch_store_test.dart --plain-name "子串"   # 单个用例
flutter build apk --release --split-per-abi       # Android 分包
flutter build windows --release                   # Windows 产物
./tool/build_macos_sdk.sh                         # macOS：Go SDK → universal 静态库
./tool/package_macos.sh                           # macOS 打包（产物在 dist/）
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1   # zip + Inno Setup 安装器（dist/）
```

CI（`.github/workflows/ci.yml`）用 Flutter 3.47.9 跑 `flutter analyze` + `flutter test`；PR 必须全绿。
`analysis_options.yaml` 只分析 `lib/` 与 `test/`（平台目录被排除），规则为 `flutter_lints` 默认集。

## 分支与 PR 门禁

- 单次改动（`git diff --stat` 的新增 + 删除行数合计）**超过 400 行必须提 PR**，禁止直接推 `master`；
  CI 全绿后合并。
- **合并方式用 merge commit，不用 squash**（初期保留分支历史），即 `gh pr merge <n> --merge --delete-branch`。
- **大功能必须新开单一分支**（分支前缀规范见 `CONTRIBUTING.md`）完成，再合并回来；合并后先把本地
  `master` 对齐 `origin/master`，再开下一个分支。

## 架构

### 目录结构速览

```
lib/
  main.dart       # 入口：runApp 前同步加载偏好、平台初始化 gate
  app_state/      # ValueNotifier 全局偏好（主题、播放、弹幕、投屏、项目信息）
  models/         # App 业务模型（与 SDK 类型解耦）
  data/           # mappers 转换 + remote（SDK 封装）/ repository（契约与双实现）/ local（存储）
  providers/      # Riverpod 异步状态（数据请求、观看记录、同步、下载）
  services/       # 纯 Dart 业务能力：dlna/ 投屏、download/ 下载、更新检查、WebDAV 同步等
  screens/        # 页面（app_shell.dart 是主壳，player_screen.dart 是播放页）
  widgets/        # 共享组件与自适应布局（duo_layout / duo_fold 等）
  player/         # 播放器渲染决断（video_output.dart）与播放控制辅助
  theme/          # 主题与语义颜色令牌（app_colors.dart）
tool/             # 打包、安装、SDK 构建、发版辅助脚本（各自平台/发版说明见 docs/）
```

### 启动与两套状态体系

`lib/main.dart` 在 `runApp` 前完成全部同步初始化：`loadAppearance/loadProfile/loadPlaybackPrefs/loadDanmakuPrefs`，
随后用 `ProviderScope` 包裹 `ApexApp`。平台差异必须在 `runApp` 之前 gate：
`windowManager.ensureInitialized()` 只在 Windows 调用（Android 上调用其 channel 会
`MissingPluginException`，导致启动黑屏，这是 v1.1.0 线上事故的根因）；`MediaKit.ensureInitialized()`
用 try/catch 降级（Windows 壳缺 libmpv-2.dll 时仍要能起 UI）。

项目刻意并存两套状态：

- `lib/app_state/`：全局 `ValueNotifier` 单例 + SharedPreferences，保存用户偏好（主题、播放偏好、
  弹幕偏好、同步设置）。这些在 `runApp` 前加载，UI 用 `ValueListenableBuilder` 直接监听。
- Riverpod：数据请求、观看记录、WebDAV 同步等异步状态，集中在 `lib/providers/`。

新增用户偏好默认沿用 `app_state` 的「文件内 load/save + 顶层 notifier」模式；新增业务数据用 Riverpod。

### 数据层：接口 → SDK / Mock 双实现

```
screens/widgets  ──依赖──▶  models/（App 域模型）
      │
      ▼
providers/data_providers.dart ──watch(dataModeProvider)──▶  data/repository/
                                                             ├─ sdk_repositories.dart
                                                             └─ mock_repositories.dart
```

- 契约在 `lib/data/repository/repositories.dart`（`CatalogRepository` / `RankRepository` /
  `PlaybackRepository`）。业务模型（`models/drama.dart`、`playback.dart`、`series_detail.dart` 等）
  与 SDK 类型解耦，转换集中在 `lib/data/mappers.dart`。
- **UI 不直接 import `package:openhongguo`**。SDK 只出现在 `data/remote/openhongguo_service.dart`
  与 `sdk_repositories.dart`。`OpenhongguoService` 是单例，首次访问注册匿名设备并复用。
- `dataModeProvider` 在运行时切换 SDK / Mock（SDK 调试页可手动切，`USE_MOCK` 只改初始值）。
- 错误统一翻译成 `ApiException`（带 `code` / `retryable` / `userMessage`），仓库层的 `_guard`
  负责包装。
- `homeFeedProvider` 有降级策略：SDK 频道失败或未接入时回退 Mock 数据并标记 `isFallback`。
- `SdkPlaybackRepository.resolve()` **按 episodeId 缓存解析结果**——匿名设备解析额度有限，
  绝不重复解析；服务端抖动有 1s/3s/6s 退避重试。改动播放链路时不要绕过该缓存。
- 多页接口（分集、弹幕、搜索）都按 cursor 翻页并有页数上限，别假设一次返回全量。

### 观看数据与 WebDAV 同步

- `data/local/watch_store.dart`：历史 / 收藏共用的一份 SharedPreferences JSON。`WatchSnapshot`
  **刻意不持久化完整 `Drama`**：真实封面 URL 带签名会过期，只存 `coverColorsSeed`，展示时用
  `mappers.paletteFor` 重建三色渐变；rating / viewers 等易变字段不存。SharedPreferences 不可用时
  自动降级为内存实现（测试环境），此时 `watch_providers.dart` 会播种 demo 数据。
- Windows 偏好在 `main.dart` 最前面把 `SharedPreferencesStorePlatform` 替换为
  `data/local/atomic_preferences_store.dart` 的 `AtomicPreferencesStore`：`.tmp` + rename 原子写、
  `.bak` 快照与损坏自愈，防官方插件原地截断在磁盘满时把 JSON 变 0 字节清空。新增偏好仍照常走
  `SharedPreferences.getInstance()`，不要绕过这层直接写文件。
- `providers/watch_providers.dart`：`historyProvider` / `favoritesProvider` /
  `continueWatchingProvider`，三者由同一 store 派生，收藏态天然联动。
- `services/watch_sync_service.dart` + `providers/sync_providers.dart`：WebDAV 同步。
  `WebDavSyncController` 由 `AppShell` 常驻 `watch`（启动即挂监听与每日检查），
  自动同步有 15s debounce、最小间隔、失败 15 分钟冷却——播放中每 5 秒写进度，
  去掉这些限流会打满 WebDAV 请求额度。

### macOS 的平台差异

SDK fork 的 Flutter 包没有 macos 平台，所以 **macOS 不走插件**：
`macos/Runner/OpenhongguoPlugin.swift` 在 Runner 里实现同名 MethodChannel
`dev.openhongguo/flutter`，转调 Go c-archive 静态库的 C ABI。细节与分发方式
（ad-hoc 签名、清隔离标记）见 `docs/build.md` 的「macOS 分发」一节。

- `windowManager.ensureInitialized()` 对 macOS 同样要调（播放页窗口全屏、置顶用）；
  小窗通道 `apexduanju/mini_player` 两端都有原生实现：Windows 的
  `MiniPlayerWindow`（windows/runner/flutter_window.cpp）与 macOS 的
  `macos/Runner/MiniPlayerWindow.swift`，同一架构——把唯一的 Flutter 视图
  搬进独立悬浮窗，引擎与播放状态天然共享。macOS 差异：原生全屏是独立
  Space，进小窗时原生先退全屏再搬视图，退小窗后 Dart 按 `_miniWasFullscreen`
  经 window_manager 补回全屏（`_isFullscreen` 全程不变）；
  `_isWindowFullscreenPlatform` 是「窗口全屏」的判据。
- macOS 置顶是原生标题栏图钉（`macos/Runner/MainFlutterWindow.swift` 的
  `WindowPinManager`，与 Windows 的 `caption_pin.cpp` 同构，Dart 不掌握其状态）：
  窗口被遮挡时 AppKit 会节流渲染导致画面定格、声音停，置顶即可持续播放。
  原生端自己监听 `didExitFullScreenNotification` 补回 floating level（原生全屏
  是独立 Space 会丢它）；退出播放页时 Dart 经 `apexduanju/window_pin` 通道发
  `unpin` 复位，避免窗口永久悬浮。不做持久化，与 Windows 一致。
- `MACOSX_DEPLOYMENT_TARGET = 13.0` 由 Go 1.27 的运行时最低版本决定，不要调低。

### 播放器

`lib/screens/player_screen.dart`（约 2.7k 行）承载 UI；平台相关的渲染决断集中在
`lib/player/video_output.dart`，改动前务必读该文件的注释：

- Android 用 `vo=mediacodec_embed` + `hwdec=mediacodec`（模拟器上 gpu 无法创建 GL 上下文会全黑）；
- 桌面必须用 `texture`（media_kit 默认 `vo=libmpv` 纹理管线）——桌面上显式 `vo=gpu` 会弹出
  mpv 独立原生窗口，视频不进 Flutter widget；
- 拉流必须带 `kCdnUserAgent`（官方客户端 UA），否则 CDN 会拒绝 / 掐断。

### 投屏（DLNA）

Android / Windows / macOS 默认展示入口（`player_screen` 顶栏 cast 按钮）；iOS 由设置页
「投屏到电视（实验性）」开关控制（`app_state/cast_prefs.dart`）。协议为 DLNA AVTransport，
纯 Dart 实现、未引入第三方依赖，代码在 `lib/services/dlna/`：

- 发现 `dlna_discovery.dart`（SSDP M-SEARCH，逐网卡发包、四种搜索目标）；描述解析
  `dlna_description.dart`；SOAP 控制 `dlna_control.dart`（抽象成 `CastTransport`，便于用假对象测试）；
  会话 `cast_controller.dart`（轮询、自动连播、起播后等 `PLAYING` 再 Seek）；播放页接入在
  `screens/player_cast_part.dart`（`player_screen.dart` 的 part）。
- **电视不能直连播放地址**：CDN 只认官方 UA，且剧集是 `cenc-aes-ctr` 加密的 MP4。投屏时本机起
  `CastProxyServer`（`cast_proxy.dart` + `cast_proxy_cenc.dart`），电视从
  `http://<局域网IP>:<端口>/cast/<token>.mp4` 拉流，本机按 Range 回源、边解密边转发。
- **解密不依赖 FFmpeg，也不改 Go SDK**：`cenc/` 目录自己解析 `moov`（`cenc_layout.dart`），
  把 `encv`/`enca` 换回原始编码标签、`sinf`/`senc`/`saiz`/`saio` 就地改成等长的 `free`，
  再对每个样本做 AES-128-CTR（`aes_ctr.dart`，纯 Dart）。文件长度与偏移不变，电视按普通 MP4 读。
  改播放链路时不要绕过 `SdkPlaybackRepository` 的解析缓存——投屏换集同样走
  `resolveForPlayback`，当前集直接复用 `_bundle`。
- 只支持单文件 MP4：`bytevc2`、分段 DASH（独立音轨）、HLS（明文与加密）都会被
  `pickCastStream` 排除——本机代理只转发一路字节流，不改写播放列表也不代理分片。
  明文优先于加密、同档位 H.264 优先于其他编码（老电视常只硬解 H.264）。
- `CastController.stop()` 一进来就作废在途的起播与轮询，并且只要给设备下发过地址就发 Stop
  （包括还在连接的那几秒）；重试必须 `fresh: true` 重新取址。改这几处前先看
  `cast_controller.dart` 里 `stop` / `playEpisode` 的注释。
- 轮询与起播的每个 `await` 之后都要校验「会话还是我的」（`_current` / `_stale`）：取消计时器
  拦不住已经在等设备回话的那一轮。`CastProxyServer.start` 的资源先放局部变量、每步校验
  `_session`，旧会话只能关自己开的东西。
- 投屏期间本地播放器只是被暂停：`_togglePlay` / `_playNext` / `_playPrevious` / `_seekBy` /
  `_seekToFraction` 都要把投屏会话放在第一位（否则本地与电视同时出声，或下一集的预加载
  快路径绕过停投屏）。新增本地播放入口时照此处理。
- Windows 首次投屏会弹系统防火墙授权框（本机要监听局域网端口），用户点「取消」的表现是
  电视一直加载。Android 只需要 `INTERNET` 权限：SSDP 回包是单播，不用组播锁。
- 本机出口地址用「往电视方向发 UDP 包」问路由表（`resolveLanHost`），不要按网卡名猜：
  多网卡（VPN / VMware / 有线 + 无线）时会选错网段。
- 局域网 HTTP（描述文档、SOAP）必须走 `lan_http.dart` 的直连客户端（`findProxy` 固定
  `DIRECT`）：机器开着代理软件时默认客户端会把请求交给代理，得到 502 / 超时，看起来像
  「电视连不上」。回源 CDN 的客户端不受此限。
- iOS 14+ 发 SSDP 组播需要 Apple 审批的组播授权，自签包带不了：iOS 不自动搜索，只能
  「手动添加电视」（`dlna_manual.dart` 逐个试各品牌公开的描述文档路径），手动添加的设备
  存 SharedPreferences。投屏期间 App 就是解密代理，切后台 / 锁屏会断流。
- 退出播放页、本地切集 / 切档都会先停投屏；结束投屏会把电视停住的集号与进度接回本地播放。
- `player.open()` 不等流加载完，紧接着的 `seek` 会被丢掉：需要「开流后跳到某处」时先等
  `_durationWhenLoaded`（切清晰度、软解重建、投屏接回都走这里），不要直接 `open` 完就 `seek`。
- 电脑联调（无电视）：`dart run tool/dlna_receiver.dart` 会以 MediaRenderer 身份应答
  SSDP 与 SOAP，并在 Play 时拉取视频头 256KB 检查「已无加密标记」；本机多网卡时它逐网卡
  joinMulticast，否则收不到手机发出的 M-SEARCH。

### UI 与主题

- 颜色一律走 `lib/theme/app_colors.dart` 的语义令牌（`ThemeExtension`），用
  `context.colors` / `context.isDark` 取值，**不要写死颜色**。
- `screens/app_shell.dart` 是壳，三种导航形态：宽 ≥ 720 用左侧导航栏，否则底部导航；iPhone Duo 的
  竖栏姿态（外屏、内屏横向）不看宽度，标签栏竖排进状态栏那一侧（`widgets/duo_tab_bar.dart`）。
  `IndexedStack` 保活各主 Tab，三种形态互相切换不丢状态。
- iPhone Duo 适配的公共层在 `widgets/duo_layout.dart`（姿态判定、竖栏让位、内容区扣安全区）与
  `widgets/duo_fold.dart`（半折时双栏对齐折痕），依据 Apple HIG「Designing for iPhone Duo」。新页面
  按内容区宽度排版、用 `AdaptivePage` 包页面主体，**不要按机型或方向分支，也不要写死屏幕尺寸**；
  同一功能在外屏、内屏、半折各姿态下都要能用。iOS 包必须用 iOS 27.1+ SDK 构建，CI 会校验。
- 文案中文，标识符英文；平台在文字与注释中统称「水果」，不直接点名。
- 下载（`services/download/`、`providers/download_providers.dart`）已接入真实能力，会员页仍是 UI 壳 /
  Mock 展示。成品落在 `<root>/ApexDrama/downloads/<seriesId>/<episodeId>.mp4`，两个 ID 都来自
  远端接口，落盘前必须过 `DownloadIds.isSafeId`（只认字母数字与 `_` `-`），改写盘路径不要绕过。

## 应用内更新（开发者安全红线）

改 `lib/services/update_*` 或更新弹窗前阅读 `docs/release.md` 的「应用内更新与完整性契约」
（含资产命名表、镜像与 `UpdateTarget` 平台差异），日常开发遵守：

- **中转镜像只传字节，不被信任**：不要绕过 `IntegrityGate`（`services/update_integrity.dart`）——
  `downloadUrl` 与清单 `downloads` 覆盖值都须过本仓 Release 路径白名单；SHA-256 按 API `digest`
  验，无 `digest` 时要求两家独立来源字节一致才改名落盘（`update_download_race.dart`）。
- 交给系统打开 / 执行前，文件名必须是本平台的约定命名；网页跳转只放行 http/https
  （`external_link.dart`），iOS 侧载直装仅允许代码内按约定拼装的 `sidestore://` / `altstore://` scheme。
- 仓库标识硬编码在 `app_state/project_info.dart` 与 `update_service` 中，改仓库需两处同步。

## 测试

测试全在 `test/`，无 mock 框架，靠自建 stub / 内存实现：

- Widget 测试用 `ProviderScope(overrides: [...])` 注入 Mock 仓库（`mock_repositories.dart`），
  并 `SharedPreferences.setMockInitialValues({})`。
- `test/ui_layout_check_test.dart` 是大范围布局回归测试，会逐个 pump 所有主界面；
  改共享 widget 或主题后应跑它。
- 涉及播放 / 平台的测试需要注意 `defaultTargetPlatform` 在 widget 测试中默认是 Android。
