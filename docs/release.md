# 发版手册（维护者专用）

本文是仓库**发版流程与发布规则的唯一详细来源**，只面向维护者与改发布 / 应用内更新契约的人。
普通克隆、开发与提 PR 不需要读本文；贡献规范见根目录 `CONTRIBUTING.md`，
协作门禁见根目录 `AGENTS.md`；本地构建环境、打包脚本与签名配置模板见 [build.md](build.md)。

## 仓库定位（关键）

`Sxuan-Coder/open-apex-drama` 是**唯一主仓**：代码、文档、tag、CI 与 Release 全部在这里完成。

- 应用内更新读取 `api.github.com/repos/Sxuan-Coder/open-apex-drama/releases/latest`
  （见 `lib/services/update_service.dart`），**发版必须发在本仓 Release**。
- 历史私有仓已归档，不再接收代码，也不要再往它发 Release——发错仓库用户收不到更新。

## 版本号规则

```
pubspec.yaml: version: <major>.<minor>.<patch>+<buildNumber>
buildNumber = major*100 + minor*10 + patch      # 1.1.2 -> 112
```

- patch 固定一位数（0–9），满 9 自动进位到 minor：`1.1.9 -> 1.2.0`
- 用 `tool/bump_version.ps1` 自增，不要手改：
  ```
  powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1        # patch+1
  powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1 -Version 1.2.0
  ```
- 单数字约束只对 `-Version` 参数强制；无参自增按现有 patch +1、大于 9 进位（若 pubspec 被手改成
  两位 patch 会静默进位而不报错），脚本只改写 `pubspec.yaml`，不 commit / 打 tag。
- **版本号只认 tag**：CI 从 tag 解析版本并覆写 `pubspec.yaml`，本地手改不会改变 Release 版本。
  注意 **CI 的 tag 正则只校验三段数字（`^[0-9]+\.[0-9]+\.[0-9]+$`），并不拦截两位 patch**：
  `v1.2.10` 与 `v1.3.0` 会算出同一个 buildNumber（都是 130）造成撞号！所以 tag 仍必须保持单数字
  patch（`vx.y.z`）。tag 推送后**不要移动/重打**，需要修正就发新版本。

### 分 ABI 打包会加偏移

`flutter build apk --split-per-abi` 会让 APK 的实际 versionCode 变成
`1000*ABI + 基础码`（arm64 → +2000，如 2112）。这是历史约定，正常现象。

**不要**为了"码值正好等于版本数字"改发通用 APK：通用包码值 112 低于已安装分 ABI 包的
2000+/4000+，会被判定降级装不上；而且通用包约 117MB（打进了全 ABI 的 libmpv）。

## 发布标题与更新说明

- Release 标题固定格式：`ApexDrama vx.y.z`（x.y.z 取自 tag，不带 `+构建号`）
- 更新说明统一维护在根目录 **`updates.json`**，按版本号索引，`notes` 字段是
  **Markdown 字符串**（含标题/列表/加粗等全部原样渲染到 Release 正文）：

```json
{
  "1.1.2": {
    "date": "2026-11-10",
    "notes": "## 本次更新\n\n**手机端控制栏修复**\n\n- 倍速/选集/收藏移到右侧"
  }
}
```

**正式版 vs 预发布（CI 按 `updates.json` 分流，缺条目不会失败）**：

- 顶层有 `<ver>` 且 `notes` 非空 → **正式版（stable）**：正文取 `notes`，不标 prerelease，标 latest。
- 顶层没有条目 → **预发布（prerelease）**，不会报错中断，两种子模式：
  - `prerelease.<ver>.notes` 非空（`pre-manual`）：正文**原样**用这段手写摘要，**不自动追加**
    `What's Changed`、下载徽标和平台说明（想要就手写进 `notes`）。`prerelease` 下的 key
    不会被应用内更新当成稳定版，**禁止**把预发布版本号直写进 `updates.json` 顶层。
  - 两者都没有（`pre-generated`）：自动 `--generate-notes` 生成 `What's Changed` / `Full Changelog`
    （只统计经 PR 合入的条目，直推 master 的 commit 不进 What's Changed），再由
    `tool/build_release_notes.py` 插入「预发布版本」说明和「多平台下载」徽标。
  - 发正式版后核对发布日志里的「发布模式：stable」与 Release 的 `isPrerelease=false`。
- **`notes` 必须写非空字符串**：CI 用 `str(entry.get('notes', '')).strip()` 判真，若填 JSON 的
  `null`（转成 `'None'`）或数字/布尔值也会被误判成 stable 发出正式版，而应用内清单兜底
  （`lib/services/update_manifest.dart`）只认非空 `String`——这会导致发出的正式版进不了清单兜底。
- 预发布转正：先在 `updates.json` 顶层补好 `<ver>` 非空 `notes`，再跑
  `powershell -ExecutionPolicy Bypass -File tool\promote_release.ps1 -Version <ver>`
  （不换包、不动 tag：去掉 prerelease、标 latest；正文经 `build_release_notes.py` 处理——有
  `## What's Changed` 节时把 `notes` 插到它前面，没有时如 `pre-manual` 则追加到末尾，并补下载徽标）。

**贡献者致谢（必须）**：`notes` 里每个功能块，把贡献者 @ 在**该功能标题行的末尾**，
紧跟功能名，而不是另起一句「感谢……」：

```markdown
## 本次更新

**封面加载更快了** @ELDment

- 看过的封面会存在手机或电脑里，一周内再打开直接本地读取，不用重新下载
```

- 只 @ 本版本在这个功能上真正有代码合入的外部贡献者；维护者自己的提交不计入，
  没有外部贡献的功能不加 @。
- @ 后面必须填 **GitHub 登录名**，不是 git commit 的作者名（填错不会报错，但不会触发提醒）。
- 致谢写在 Release 正文（即 `notes`）里，这是**手写项**；README 的「代码贡献」头像块
  由 `contributors.yml` 自动刷新（见下文），两者互不替代。

## 产物命名约定

| 平台 | 文件名 | 应用内更新方式 |
|---|---|---|
| Android arm64 | `ApexDrama-v<ver>-arm64-v8a.apk` | 下载安装（按设备 ABI 选包，32 位只给 armeabi） |
| Android armv7 | `ApexDrama-v<ver>-armeabi-v7a.apk` | 下载安装 |
| Windows 安装器 | `ApexDrama-<ver>-windows-x64-setup.exe` | 下载安装（优先挑它） |
| Windows 便携版 | `ApexDrama-<ver>-windows-x64.zip` | 手动解压运行（无 exe 时的回退） |
| iOS（未签名） | `ApexDrama-<ver>_ios_unsigned.ipa` | 只给网页下载；满足条件时多出侧载直装按钮（见下） |
| macOS 通用包 | `ApexDrama-<ver>-macos-universal.zip` | 只给网页下载（`UpdatePrompt` 隐藏「直连下载」） |
| Linux x64 桌面包 | `ApexDrama-<ver>-linux-x64.tar.gz` | 下载后由 `data/update.sh` 原地替换并重启 |

命名与包体红线：

- CI 每次发版固定产出并上传**上面这 7 个资产**（5 个构建 job：Android 出 2 个 APK，其余各 1 个）。
  应用内更新按 `arm64-v8a` / `windows-x64` / `linux-x64` / `macos-universal` 等特征筛选，
  Android APK 带 `v` 前缀，Windows / macOS / Linux 不带，iOS 用 `_` 连接版本号且无 `v`；
  命名不符或挑不到特征时回退到 Release 页面。改命名必须同步 `lib/services/` 更新筛选逻辑。
- iOS 包**未签名**，需 AltStore / SideStore / Sideloadly 自签安装。2026-12-01 已由维护者在
  Mac 上的 iOS 模拟器验证播放与基本使用正常：后续发版只追加自签安装指引，不再固定添加
  「iOS 未测试 / 未验证 / 可能无法播放」提示；模拟器验证不表述为真机验证。
  iOS 侧载直装按钮在探测到 SideStore / AltStore 时显示（都装优先 SideStore，只装 AltStore 时文案为
  「用 AltStore 安装」），且要求 `downloadUrl` 是 `.ipa` 结尾的直链（回落到 Release 网页时不显示）。
- macOS 使用 Universal 通用包（Intel x86_64 + Apple Silicon arm64），最低 macOS 13.0。
- Linux 包解压得到 `bundle/`，应用内更新由随包的 `data/update.sh`
  （`linux/runner/update.sh` 经 CMake 装入 bundle）等本进程退出、替换安装目录再重开。
- CI **不上传** `ApexDrama-install.sh`，`tool/install.sh` 头注释里的
  `releases/latest/download/ApexDrama-install.sh` 链接是 **404**——不要往 Release 正文
  或 README 放这个链接；Linux 应用内更新不依赖它。

## 发版流程

推荐直接走 CI：推送 `v*.*.*` tag 即自动构建全部 5 个平台并发布到本仓 Release。
`release.yml` 虽声明了 `workflow_dispatch`，但各构建 job 解析版本号与 `publish` 守卫都会校验
ref 是否为 `v*.*.*` tag，在分支上手动 Run workflow 必失败（在 tag ref 上手动 dispatch 也能触发）；
日常发版**只认推 tag**。

```bash
# 0. 确保在干净的 master 且已对齐 origin/master（并行会话下先用 worktree 隔离）
# 1. 自增版本号
powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1

# 2. 编辑 updates.json：正式版写顶层 "<ver>" 条目（含非空 notes）；预发布可省略

# 3. 提交并打 tag（提交前核对 pubspec 与 tag 一致）
git add pubspec.yaml updates.json && git commit -m "chore: 发版 v<ver>（<摘要>）"
git tag -a v<ver> -m "ApexDrama v<ver>"
git push origin HEAD:master && git push origin v<ver>
```

本地兜底构建（正常发版不需要；工作区有未提交改动时必须用 worktree 隔离）：

```bash
git worktree add ../_release_v<ver> v<ver>
cd ../_release_v<ver> && flutter pub get
flutter build apk --release --split-per-abi
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1
# macOS 在 Mac 上另跑：./tool/build_macos_sdk.sh && SKIP_SDK=1 ./tool/package_macos.sh
```

手动发布（仅 CI 不可用时；正式包签名密钥在仓库外，本地打 Android 前确认 `key.properties`）：

```bash
# 7 个资产缺一不可（正式版正文用 updates.json 的 notes 生成 NOTES.md）
gh release create v<ver> -R Sxuan-Coder/open-apex-drama \
  --title "ApexDrama v<ver>" --notes-file <说明.md> --target master \
  "dist/ApexDrama-v<ver>-arm64-v8a.apk" \
  "dist/ApexDrama-v<ver>-armeabi-v7a.apk" \
  "dist/ApexDrama-<ver>-windows-x64-setup.exe" \
  "dist/ApexDrama-<ver>-windows-x64.zip" \
  "dist/ApexDrama-<ver>-macos-universal.zip" \
  "dist/ApexDrama-<ver>-linux-x64.tar.gz" \
  "dist/ApexDrama-<ver>_ios_unsigned.ipa"

# 若 Release 已存在：不要重复 create 或删除，改用 edit + upload --clobber
gh release edit v<ver> --notes-file <说明.md>
gh release upload v<ver> dist/ApexDrama-* --clobber

# 校验（正式版应为 tag 本身；预发布会指向上一正式版）
gh api repos/Sxuan-Coder/open-apex-drama/releases/latest --jq '.tag_name, .name'
```

## 自动发版（GitHub Actions）

`.github/workflows/release.yml`：推送 `v*.*.*` tag 触发（版本统一从 tag 解析并回填
`pubspec.yaml`），5 个构建 job 并行，`publish` 汇总：

1. `android`（ubuntu-latest）：正式 keystore 签名 → `flutter build apk --release --split-per-abi`。
2. `windows`（windows-latest）：`choco install innosetup` → `tool/package_windows.ps1`。
3. `macos`（macos-15）：Go 1.27 编 universal 静态库 → `SKIP_SDK=1 ./tool/package_macos.sh` →
   `tool/verify_darwin_video_plugin.py` 校验含真实视频插件符号（防空 stub 黑屏）。
4. `ios`（`xcode-27` runner 镜像，CI 会校验 SDK）：`flutter build ios --release --no-codesign` →
   校验 `DTSDKName >= 27.1` → 打未签名 IPA → 校验视频插件。
5. `linux`（ubuntu-24.04，钉死 24.04 防 glibc 过高）：Go 1.27 编 `libopenhongguo.so` →
   `flutter build linux --release` → 打 `bundle/` 为 tar.gz。
6. `publish`（ubuntu-latest）：下载全部 5 个 artifact → 按 `updates.json` 判 `stable` /
   `pre-manual` / `pre-generated` 三种模式 → 建/改 Release（`ApexDrama vx.y.z`）并上传 7 个资产。
   已存在同名 Release 时走 `gh release edit` + `gh release upload --clobber`，不重复 create。

> **转正后别再单独重跑旧预发布 run 的 `publish`**：重跑 checkout 的是 tag 当时的 `updates.json`
> （里面仍没有转正后补的顶层条目，模式还是 `pre-manual` / `pre-generated`）。非 `stable` 分支不会
> 动 `isPrerelease` 标记，但 `gh release edit --notes-file` 会把已转正的精美正文**重新覆盖回预发布文案**
> （`pre-generated` 还会插回「预发布版本」段）。转正后若要重发资产或改正文，用 `gh release edit` /
> `gh release upload --clobber` 手动处理（`promote_release.ps1` 只接受预发布版，对已转正版本会直接报错退出）。

**权限要求**：`publish` job 使用仓库默认 `GITHUB_TOKEN`，需 `contents: write`
（已在 workflow 中声明）。不再需要跨仓 PAT。

### 贡献者头像（随发版刷新）

`.github/workflows/contributors.yml`：由 `v*.*.*` tag 触发（也可手动触发），按 GitHub
贡献者接口重写 README「代码贡献」一段（`<!-- contributors:start/end -->` 之间）的头像列表；
名单没变则不改动；变了则强推 bot 分支 `chore/update-contributors` 并开 PR（直推 `master` 会被分支
规则拒绝；commit 信息带 `[skip ci]`，PR 标题不带；`GITHUB_TOKEN` 建的 PR 不触发 CI，需维护者用
`gh pr merge <n> --admin --merge` 合并）。已有同名 bot PR 时只更新分支不重开。
**不要手改这两个标记之间的内容**，下次刷新会覆盖；要调整样式改工作流里的模板。

### 常见失败与重跑

| 现象 | 原因 | 处理 |
|---|---|---|
| 403 `Resource not accessible by integration` | job 缺少 `contents: write` | 检查 `publish.permissions` |
| Android job 报缺少签名 Secrets | 4 个 `ANDROID_*` 未配置 | 在仓库 Settings → Secrets 补齐 4 项 |
| iOS job 排队约 15 分钟后被取消（steps 为空） | `xcode-27` 跑机池容量紧张，未分到 runner 被 GitHub 超时取消 | `gh run rerun <run-id> --job <ios的databaseId>` 重跑该 job（偶发，重跑常能过） |
| iOS job 报 `iOS SDK ... 过旧` | runner 默认 Xcode 被镜像回退到 27.1 以下 | 不要硬发，查镜像默认版本或指定含 27.1+ 的 Xcode |

**单个任务失败/被取消时的重跑**：优先只重跑该 job，不要重推 tag 或删 Release：

```bash
# 先查 databaseId（注意：网页 URL 里的数字不是 --job 要的 ID）
gh run view <run-id> --repo Sxuan-Coder/open-apex-drama --json jobs --jq '.jobs[] | {name, databaseId}'
gh run rerun <run-id> --repo Sxuan-Coder/open-apex-drama --job <databaseId>
```

- `publish` 是构建 job 的下游依赖，目标 job 重跑成功后 `publish` 会接着跑；其他已成功平台的
  产物跨 attempt 保留，`publish` 对已存在 Release 幂等覆盖（单独指定 `publish` 自身的
  `databaseId` 也可只补发 Release）。多个任务失败时可加 `--failed` 批量重跑。
- 用自动发版时**不要**再手工执行 `gh release create`；重跑一律走 `gh run rerun`。
- **不要为了重跑删掉已发布的 Release 或移动/重推 tag**：删 Release 会作废所有已分发的下载链接。

CI 完全不可用时的本地兜底（确认 5 个 artifact 都下载齐、7 个文件都在目录里）：

```bash
RUN=<run-id>
for a in android windows macos ios linux; do
  gh run download $RUN --repo Sxuan-Coder/open-apex-drama -n $a -D /tmp/rel
done
ls /tmp/rel   # 应为 7 个文件（见「产物命名约定」表）
```

Android 构建需联网下载 media_kit 的 4 个 libmpv 依赖包，GitHub runner 可直连；
若日后网络受限，需改用 Actions cache 预置。

## 签名与安装升级

正式包使用固定 release keystore，**绝不能再用 debug 签名**——GitHub Actions runner 每次
生成的 debug.keystore 都不同，会导致 APK 之间无法覆盖升级。
keystore 的 `keytool` 生成步骤与 `android/key.properties` 模板见 [build.md](build.md)。

- keystore 存放在**仓库外**的本地密钥目录，例如 `<本地密钥目录>/apex-release.jks`
  （alias `apex`，密码与证书指纹离线备份；丢失后所有已安装用户都无法再覆盖升级）。
- 本地：`android/key.properties`（已 gitignore）指向该文件；存在即用正式签名，不存在会
  回退 debug（**仅限开发测试，不要拿来回退包发版**）。
- CI：Secrets `ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` /
  `ANDROID_KEY_PASSWORD`，`release.yml` 构建前还原；缺 secret 时 Android job 直接报错退出，
  **不允许**回退临时签名。
- `android/key.properties` 的 keystore 路径若含非 ASCII 字符：Gradle 必须用
  `InputStreamReader(FileInputStream(file), Charsets.UTF_8)` 读取。
  Java `Properties.load(InputStream)` 默认按 ISO-8859-1 解码，会读出乱码。
- 校验签名（必须是 `CN=ApexDrama`，出现 `CN=Android Debug` 说明签名配置没生效）：
  ```bash
  apksigner verify --print-certs build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
  ```
- 升级报 `INSTALL_FAILED_UPDATE_INCOMPATIBLE` 几乎都是签名证书不一致（用 `apksigner`
  对比两个 APK 的证书 SHA-256），**先查签名再看 versionCode**（分 ABI 后 +2000/1000 偏移易误判）。
- 历史签名包袱：v1.2.0 及更早版本全部是 CI 临时 debug 签名，彼此不能覆盖安装；v1.2.1 起才统一
  固定 keystore。v1.2.0 及更早用户升级到 v1.2.1+ 需卸载重装一次（旧私钥随 runner 销毁），
  重装后可通过 WebDAV 同步恢复收藏与观看记录。不要把旧版的"能升级"当作先例。
- Windows Inno Setup：`tool/package_windows.ps1` 在常见安装路径与本机工具目录查找 ISCC，
  缺失时只出 zip 不出 setup.exe；CI 用 `choco install innosetup` 安装。
- 产物归档：本地 `dist/` 已入 gitignore，发版构建产物另存一份留档。
- 不要给真实用户装 `--dart-define=USE_MOCK=true` 的包验收：全站是假数据，会被误认为同步故障。

## 应用内更新与完整性契约（改 services/update_* 前必读）

- 更新检查先读 `api.github.com/repos/Sxuan-Coder/open-apex-drama/releases/latest`；失败
  （403 / 网络）时按序尝试 4 个 `updates.json` 清单地址（xget → cdn.jsdelivr → fastly.jsdelivr →
  GitHub raw），再按发布命名拼资产地址（`services/update_manifest.dart`）。仓库标识硬编码在
  `app_state/project_info.dart` 与 `services/update_service.dart`（`_owner` / `_repo`）两处，
  **改仓库需两处同步**。
- 下载镜像：启动后后台测速（512KB 探针，结果缓存 6 小时），下载按实测顺序从快到慢尝试；
  默认 gh-proxy → xget → ghfast.top → 官方直链。
- 平台分支统一走 `UpdateTarget`（android / windows / macos / linux / ios），各平台直连或网页
  下载行为见上表。
- **中转镜像只负责传字节，不被信任**（`services/update_integrity.dart`）：`downloadUrl` 与清单
  `downloads` 覆盖值都只放行 `github.com` / `www.github.com` 下本仓 `/releases/…` 地址（安装包限
  `/releases/download/v<ver>/<文件名>`，另放行 `/releases/latest` 与 `/releases/tag/v<ver>` 页面）；
  候选下完先算 SHA-256，有 GitHub API 资产的 `digest` 就按它验，没有就要求两家独立运营的来源
  字节一致，通过才改名落盘（`update_download_race.dart`）；交给系统打开前文件名还必须是本平台的
  约定命名。改更新链路时不要绕过 `IntegrityGate`。网页跳转的 `launchUrl`（`external_link.dart` 与
  `update_in_app.dart`）先经 `externalUri` 守卫只放行 http/https；唯一传非 http/https scheme 的调用
  是 iOS 侧载直装（`update_prompt.dart` 拉起 `buildSideloadInstallUrl` 拼好的 `sidestore://` / `altstore://` 链接）。
