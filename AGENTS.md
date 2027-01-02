# AGENTS.md

本文件是仓库的**协作门禁与通用工程红线**，任何自动化 Agent 动手前必须遵守。
这里只放所有贡献者都要知道的规则；**发版细则已移到 [docs/release.md](docs/release.md)**，
不要把发版步骤回填到根目录规则文件。

## 文档分工（按需查阅，单一来源）

- `CONTRIBUTING.md`：贡献者开发环境、分支/提交规范、PR 描述格式与代码约定（贡献细则唯一来源）。
- `CLAUDE.md`：项目目录结构、架构分层与各模块踩坑（播放、数据、投屏、状态、主题、Duo 适配等）。
- `docs/build.md`：各平台构建环境、打包脚本、Android 签名配置与 SDK 原生库构建说明。
- `docs/release.md`：**仅以下场景阅读**——执行发版或预发布转正，或修改版本号规则与发布脚本
  （`tool/bump_version.ps1`、`promote_release.ps1`、`build_release_notes.py`）、`updates.json`、
  Release 资产命名、`release.yml` / `contributors.yml`，以及应用内更新的资产命名或完整性契约。

## 仓库定位

`Sxuan-Coder/open-apex-drama` 是**唯一主仓**：代码、PR、tag 与 Release 都在这里完成。
历史私有仓已归档，不要往历史私有仓提交代码或发 Release。

## 分支与 PR 门禁

- **改动超过 400 行必须走 PR**：单次改动（`git diff --stat` 的新增 + 删除行数合计）超过
  400 行时，禁止直接推 `master`，必须新建分支 → 提 PR → CI 全绿后合并。
- **大功能与分支同步**：跨模块、涉及多个文件或多次提交的功能改动收在单一独立分支完成
  （分支前缀按 `CONTRIBUTING.md`）；
  合并后先把本地 `master` 对齐 `origin/master` 再开下一个分支，不要长期并行多条分支改同一批文件。
- **合并方式用 merge commit，不用 squash**（保留分支历史），即
  `gh pr merge <n> --merge --delete-branch`。
- PR 标题用 `<type>(scope): <summary>`；描述写清 Why / How / How to test（含实际跑过的命令与未验证部分）与风险点。要随合并自动关闭 Issue，在描述里写 `Closes #编号`。

## 通用工程红线

- **提交前验证**：`flutter analyze` 零 issue、`flutter test` 通过；没跑或没验到的部分
  如实写进 PR 描述，不虚报「已验证」。
- **敏感信息不入库**：keystore / `key.properties` / 密码 / Token / 本机绝对路径一律不提交；
  正式签名 keystore 存仓库外（配置方法见 `docs/build.md`「Android 签名」）。
- **不拿 Mock 包给真实用户验收**：`--dart-define=USE_MOCK=true` 只用于本地开发调试。
- **SDK 依赖边界**：`openhongguo` 走自维护 fork 的 git 依赖，`ref` 锁 commit 且写成带引号的
  字符串。贡献者不在 PR 里改 `ref`，需要 SDK 新能力时在 PR 说明，由维护者同步 fork 后更新；
  原生库重建与升级约定见 `docs/build.md`「SDK 说明」。
- **Git 安全**：不运行破坏性命令（如 `git reset --hard`、强推 `master`、移动已推送 tag），
  不用非 Git 工具改 `.git`。并行会话共用主工作区时先确认当前分支，独立改动优先用 worktree 隔离。
