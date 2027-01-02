#!/usr/bin/env bash
#
# ApexDrama Linux（x64）安装 / 升级脚本。
#
# 一行安装：
#   curl -fsSL https://raw.githubusercontent.com/Sxuan-Coder/open-apex-drama/master/tool/install.sh | bash
# 国内 raw 镜像（xget）：
#   curl -fsSL https://xget.xi-xu.me/gh/Sxuan-Coder/open-apex-drama/raw/master/tool/install.sh | bash
#
# 流程：解析最新版本 → 获取可信 SHA-256 摘要（或要求双独立镜像一致）
# → 按国内镜像链下载 `ApexDrama-<版本>-linux-x64.tar.gz` 并校验 SHA-256
# → 装到 ~/.local/opt/apexduanju（先在旁边的暂存目录解压校验，再用两次
# rename 替换，老版本在失败时保持原样）→ 写应用菜单项与图标 → 链到
# ~/.local/bin。重复执行即升级：收藏 / 观看记录在 XDG 数据目录里，本脚本
# 不碰。
#
# 环境变量：
#   APEX_VERSION  指定版本，跳过版本解析
#   APEX_TARBALL  本地 tar.gz，跳过下载（离线 / 内网 / 自测）
#   APEX_SHA256   期望的 64 位 SHA-256 摘要（在线与 APEX_TARBALL 离线包均生效）
#   APEX_PREFIX   安装目录，默认 ~/.local/opt/apexduanju
#
# 需要：curl、tar、sha256sum（或 shasum）；运行期还需要系统的 libmpv（随包不带，缺了只提示）。

set -eu
set -o pipefail

OWNER="Sxuan-Coder"
REPO="open-apex-drama"

say() { printf '%s\n' "$*"; }
warn() { printf '警告：%s\n' "$*" >&2; }
die() {
  printf '错误：%s\n' "$*" >&2
  exit 1
}

WORK_DIR=""
STAGING=""
cleanup() {
  if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then rm -rf "$WORK_DIR" 2>/dev/null || true; fi
  if [ -n "$STAGING" ] && [ -d "$STAGING" ]; then rm -rf "$STAGING" 2>/dev/null || true; fi
}

# 规范化 SHA-256 摘要：去掉空白与可选的 sha256: 前缀，转为小写 64 位十六进制。
normalize_sha256() {
  local raw
  raw="$(printf '%s' "$1" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
  raw="${raw#sha256:}"
  if printf '%s' "$raw" | grep -Eq '^[0-9a-f]{64}$'; then
    printf '%s\n' "$raw"
    return 0
  fi
  return 1
}

# 计算文件 SHA-256（兼容 sha256sum 与 shasum -a 256）。
compute_sha256() {
  local file="$1"
  local raw
  if command -v sha256sum >/dev/null 2>&1; then
    raw="$(sha256sum "$file" | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    raw="$(shasum -a 256 "$file" | awk '{print $1}')"
  else
    die "缺少 sha256sum 或 shasum，无法校验安装包完整性"
  fi
  normalize_sha256 "$raw" || die "无法计算文件 SHA-256：$file"
}

# 从 updates.json 解析最新的顶层稳定版本号（Python3 精确路径）。
# 与 lib/services/update_manifest.dart 保持一致：
#   - 只认 JSON 顶层（depth == 1）纯数字版本号键（如 1.13.0），排除 prerelease 等嵌套对象；
#   - 条目值必须是对象，且包含非空字符串 notes；
#   - 按逐段数字比较取最大版本号。
parse_latest_version_from_manifest_python() {
  python3 -c '
import json, re, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
if not isinstance(data, dict):
    sys.exit(1)
pat = re.compile(r"^\d+(?:\.\d+)*$")
best_key = None
best_ver = None
for k, v in data.items():
    if not isinstance(k, str) or not pat.match(k):
        continue
    if not isinstance(v, dict):
        continue
    notes = v.get("notes")
    if not isinstance(notes, str) or not notes.strip():
        continue
    segs = tuple(int(p) for p in k.split("."))
    if best_ver is None:
        best_ver, best_key = segs, k
    else:
        n = max(len(segs), len(best_ver))
        a = segs + (0,) * (n - len(segs))
        b = best_ver + (0,) * (n - len(best_ver))
        if a > b:
            best_ver, best_key = segs, k
if best_key is None:
    sys.exit(1)
print(best_key)
'
}

# 从 updates.json 解析最新的顶层稳定版本号（无 python3 时的纯 POSIX awk 回退路径）。
# 通过词法状态机追踪字符串、转义、花括号深度与数组深度，不依赖缩进格式。
parse_latest_version_from_manifest_awk() {
  awk '
function ver_newer(a, b,    na, nb, sa, sb, i, n, xa, xb) {
  na = split(a, sa, ".")
  nb = split(b, sb, ".")
  n = (na > nb) ? na : nb
  for (i = 1; i <= n; i++) {
    xa = (i <= na) ? (sa[i] + 0) : 0
    xb = (i <= nb) ? (sb[i] + 0) : 0
    if (xa != xb) return (xa > xb)
  }
  return 0
}
BEGIN {
  depth = 0
  arr_depth = 0
  in_str = 0
  esc = 0
  need_buf = 0
  need_non_ws = 0
  str_buf = ""
  str_non_ws = 0
  expect_key_d1 = 0
  seen_colon_d1 = 0
  cur_top_key = ""
  in_ver_obj = 0
  ver_has_notes = 0
  expect_key_d2 = 0
  seen_colon_d2 = 0
  cur_d2_key = ""
  best = ""
}
{
  line = $0
  len = length(line)
  for (i = 1; i <= len; i++) {
    c = substr(line, i, 1)
    if (in_str) {
      if (esc) {
        if (need_non_ws && c != "n" && c != "r" && c != "t") {
          str_non_ws = 1
        }
        if (need_buf) {
          str_buf = str_buf c
        }
        esc = 0
      } else if (c == "\\") {
        esc = 1
      } else if (c == "\"") {
        in_str = 0
        if (depth == 1 && arr_depth == 0) {
          if (expect_key_d1) {
            cur_top_key = str_buf
            expect_key_d1 = 0
            seen_colon_d1 = 0
          }
        } else if (depth == 2 && arr_depth == 0 && in_ver_obj) {
          if (expect_key_d2) {
            cur_d2_key = str_buf
            expect_key_d2 = 0
            seen_colon_d2 = 0
          } else if (seen_colon_d2 && cur_d2_key == "notes") {
            if (str_non_ws) {
              ver_has_notes = 1
            }
            seen_colon_d2 = 0
          }
        }
        str_buf = ""
        need_buf = 0
        need_non_ws = 0
      } else {
        if (need_buf) {
          str_buf = str_buf c
        }
        if (need_non_ws && c != " " && c != "\t" && c != "\r" && c != "\n") {
          str_non_ws = 1
        }
      }
      continue
    }
    if (c == "\"") {
      in_str = 1
      esc = 0
      str_buf = ""
      str_non_ws = 0
      need_buf = ((depth == 1 && arr_depth == 0 && expect_key_d1) || \
                  (depth == 2 && arr_depth == 0 && in_ver_obj && expect_key_d2)) ? 1 : 0
      need_non_ws = (depth == 2 && arr_depth == 0 && in_ver_obj && \
                     seen_colon_d2 && cur_d2_key == "notes") ? 1 : 0
    } else if (c == "{") {
      if (depth == 0 && arr_depth == 0) {
        depth = 1
        expect_key_d1 = 1
        seen_colon_d1 = 0
        cur_top_key = ""
      } else if (depth == 1 && arr_depth == 0 && seen_colon_d1) {
        depth = 2
        if (cur_top_key ~ /^[0-9]+(\.[0-9]+)*$/) {
          in_ver_obj = 1
          ver_has_notes = 0
          expect_key_d2 = 1
          seen_colon_d2 = 0
          cur_d2_key = ""
        } else {
          in_ver_obj = 0
        }
      } else {
        depth++
      }
    } else if (c == "}") {
      if (depth == 2 && arr_depth == 0) {
        if (in_ver_obj && ver_has_notes) {
          if (best == "" || ver_newer(cur_top_key, best)) {
            best = cur_top_key
          }
        }
        in_ver_obj = 0
        ver_has_notes = 0
        cur_top_key = ""
        seen_colon_d1 = 0
        depth = 1
      } else if (depth > 0) {
        depth--
      }
    } else if (c == "[") {
      arr_depth++
    } else if (c == "]") {
      if (arr_depth > 0) arr_depth--
    } else if (c == ":") {
      if (depth == 1 && arr_depth == 0) {
        seen_colon_d1 = 1
      } else if (depth == 2 && arr_depth == 0 && in_ver_obj) {
        seen_colon_d2 = 1
      }
    } else if (c == ",") {
      if (depth == 1 && arr_depth == 0) {
        expect_key_d1 = 1
        seen_colon_d1 = 0
        cur_top_key = ""
      } else if (depth == 2 && arr_depth == 0 && in_ver_obj) {
        expect_key_d2 = 1
        seen_colon_d2 = 0
        cur_d2_key = ""
      }
    }
  }
}
END {
  if (best != "" && depth == 0 && arr_depth == 0 && !in_str) {
    print best
    exit 0
  }
  exit 1
}
'
}

parse_latest_version_from_manifest() {
  if command -v python3 >/dev/null 2>&1; then
    parse_latest_version_from_manifest_python
  else
    parse_latest_version_from_manifest_awk
  fi
}

# 从 GitHub Release API JSON 中提取顶层 tag_name。
parse_tag_from_release_python() {
  python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
if not isinstance(data, dict):
    sys.exit(1)
tag = data.get("tag_name")
if isinstance(tag, str) and tag.strip():
    print(tag.strip())
    sys.exit(0)
sys.exit(1)
'
}

parse_tag_from_release_awk() {
  awk '
BEGIN {
  depth = 0; arr_depth = 0; in_str = 0; esc = 0
  expect_key = 0; seen_colon = 0; cur_key = ""; need_buf = 0; str_buf = ""
  found = ""
}
{
  line = $0; len = length(line)
  for (i = 1; i <= len; i++) {
    c = substr(line, i, 1)
    if (in_str) {
      if (esc) {
        if (need_buf) str_buf = str_buf c
        esc = 0
      } else if (c == "\\") {
        esc = 1
      } else if (c == "\"") {
        in_str = 0
        if (depth == 1 && arr_depth == 0) {
          if (expect_key) {
            cur_key = str_buf; expect_key = 0; seen_colon = 0
          } else if (seen_colon && cur_key == "tag_name") {
            found = str_buf; seen_colon = 0
          }
        }
        str_buf = ""; need_buf = 0
      } else if (need_buf) {
        str_buf = str_buf c
      }
      continue
    }
    if (c == "\"") {
      in_str = 1; esc = 0; str_buf = ""
      need_buf = (depth == 1 && arr_depth == 0 && \
                  (expect_key || (seen_colon && cur_key == "tag_name"))) ? 1 : 0
    } else if (c == "{") {
      if (depth == 0 && arr_depth == 0) { depth = 1; expect_key = 1; seen_colon = 0; cur_key = "" }
      else depth++
    } else if (c == "}") {
      if (depth > 0) depth--
    } else if (c == "[") {
      arr_depth++
    } else if (c == "]") {
      if (arr_depth > 0) arr_depth--
    } else if (c == ":") {
      if (depth == 1 && arr_depth == 0) seen_colon = 1
    } else if (c == ",") {
      if (depth == 1 && arr_depth == 0) { expect_key = 1; seen_colon = 0; cur_key = "" }
    }
  }
}
END {
  if (found != "" && depth == 0 && arr_depth == 0 && !in_str) {
    print found
    exit 0
  }
  exit 1
}
'
}

parse_tag_from_release() {
  if command -v python3 >/dev/null 2>&1; then
    parse_tag_from_release_python
  else
    parse_tag_from_release_awk
  fi
}

# 从 GitHub Release API JSON 中提取指定资产的 digest（sha256:<64hex> → 小写 64hex）。
parse_asset_digest_from_release_python() {
  local asset_name="$1"
  python3 -c '
import json, re, sys
target = sys.argv[1]
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
if not isinstance(data, dict):
    sys.exit(1)
assets = data.get("assets")
if not isinstance(assets, list):
    sys.exit(1)
pat = re.compile(r"^sha256:([0-9a-fA-F]{64})$")
for item in assets:
    if not isinstance(item, dict):
        continue
    if item.get("name") == target:
        digest = item.get("digest")
        if isinstance(digest, str):
            m = pat.match(digest.strip())
            if m:
                print(m.group(1).lower())
                sys.exit(0)
sys.exit(1)
' "$asset_name"
}

parse_asset_digest_from_release_awk() {
  local asset_name="$1"
  awk -v target="$asset_name" '
BEGIN {
  depth = 0; arr_depth = 0; in_str = 0; esc = 0
  expect_key_d1 = 0; seen_colon_d1 = 0; cur_d1_key = ""
  in_assets = 0; in_asset_obj = 0
  expect_key_a = 0; seen_colon_a = 0; cur_a_key = ""
  cur_name = ""; cur_digest = ""
  need_buf = 0; str_buf = ""; result = ""
}
{
  line = $0; len = length(line)
  for (i = 1; i <= len; i++) {
    c = substr(line, i, 1)
    if (in_str) {
      if (esc) {
        if (need_buf) str_buf = str_buf c
        esc = 0
      } else if (c == "\\") {
        esc = 1
      } else if (c == "\"") {
        in_str = 0
        if (depth == 1 && arr_depth == 0) {
          if (expect_key_d1) {
            cur_d1_key = str_buf; expect_key_d1 = 0; seen_colon_d1 = 0
          }
        } else if (in_asset_obj && depth == 2 && arr_depth == 1) {
          if (expect_key_a) {
            cur_a_key = str_buf; expect_key_a = 0; seen_colon_a = 0
          } else if (seen_colon_a) {
            if (cur_a_key == "name") cur_name = str_buf
            else if (cur_a_key == "digest") cur_digest = str_buf
            seen_colon_a = 0
          }
        }
        str_buf = ""; need_buf = 0
      } else if (need_buf) {
        str_buf = str_buf c
      }
      continue
    }
    if (c == "\"") {
      in_str = 1; esc = 0; str_buf = ""
      need_buf = ((depth == 1 && arr_depth == 0 && expect_key_d1) || \
                  (in_asset_obj && depth == 2 && arr_depth == 1 && \
                   (expect_key_a || (seen_colon_a && (cur_a_key == "name" || cur_a_key == "digest"))))) ? 1 : 0
    } else if (c == "{") {
      if (depth == 0 && arr_depth == 0) {
        depth = 1; expect_key_d1 = 1; seen_colon_d1 = 0; cur_d1_key = ""
      } else if (in_assets && depth == 1 && arr_depth == 1) {
        depth = 2; in_asset_obj = 1
        expect_key_a = 1; seen_colon_a = 0; cur_a_key = ""
        cur_name = ""; cur_digest = ""
      } else {
        depth++
      }
    } else if (c == "}") {
      if (in_asset_obj && depth == 2 && arr_depth == 1) {
        if (result == "" && cur_name == target &&
            length(cur_digest) == 71 && cur_digest ~ /^sha256:[0-9A-Fa-f]+$/) {
          result = tolower(substr(cur_digest, 8))
        }
        in_asset_obj = 0; depth = 1
      } else if (depth > 0) {
        depth--
      }
    } else if (c == "[") {
      if (depth == 1 && arr_depth == 0 && seen_colon_d1 && cur_d1_key == "assets") {
        in_assets = 1
      }
      arr_depth++
    } else if (c == "]") {
      if (in_assets && depth == 1 && arr_depth == 1) {
        in_assets = 0; seen_colon_d1 = 0
      }
      if (arr_depth > 0) arr_depth--
    } else if (c == ":") {
      if (depth == 1 && arr_depth == 0) seen_colon_d1 = 1
      else if (in_asset_obj && depth == 2 && arr_depth == 1) seen_colon_a = 1
    } else if (c == ",") {
      if (depth == 1 && arr_depth == 0) { expect_key_d1 = 1; seen_colon_d1 = 0; cur_d1_key = "" }
      else if (in_asset_obj && depth == 2 && arr_depth == 1) { expect_key_a = 1; seen_colon_a = 0; cur_a_key = "" }
    }
  }
}
END {
  if (result != "" && depth == 0 && arr_depth == 0 && !in_str) {
    print result
    exit 0
  }
  exit 1
}
'
}

parse_asset_digest_from_release() {
  local asset_name="$1"
  if command -v python3 >/dev/null 2>&1; then
    parse_asset_digest_from_release_python "$asset_name"
  else
    parse_asset_digest_from_release_awk "$asset_name"
  fi
}

# 官方 API 优先；被限流 / 不通时改读 updates.json 镜像（与应用的检查顺序
# 一致，见 lib/services/update_service.dart）。
fetch_release_json() {
  local endpoint="$1"
  curl -fsSL --connect-timeout 6 --max-time 15 \
    -H 'Accept: application/vnd.github+json' \
    -H 'User-Agent: ApexDrama-Installer' \
    "https://api.github.com/repos/$OWNER/$REPO/$endpoint" 2>/dev/null
}

latest_tag_from_api() {
  fetch_release_json "releases/latest" | parse_tag_from_release
}

latest_version_from_manifest() {
  local url body ver
  for url in \
    "https://xget.xi-xu.me/gh/$OWNER/$REPO/raw/master/updates.json" \
    "https://cdn.jsdelivr.net/gh/$OWNER/$REPO@master/updates.json" \
    "https://fastly.jsdelivr.net/gh/$OWNER/$REPO@master/updates.json" \
    "https://raw.githubusercontent.com/$OWNER/$REPO/master/updates.json"; do
    body="$(curl -fsSL --connect-timeout 6 --max-time 15 "$url" 2>/dev/null || true)"
    [ -n "$body" ] || continue
    ver="$(printf '%s\n' "$body" | parse_latest_version_from_manifest || true)"
    if [ -n "$ver" ]; then
      printf '%s\n' "$ver"
      return 0
    fi
  done
  return 1
}

resolve_version() {
  local tag ver
  if [ -n "${APEX_VERSION:-}" ]; then
    printf '%s\n' "${APEX_VERSION#v}"
    return 0
  fi
  say "查询最新版本…"
  tag="$(latest_tag_from_api || true)"
  if [ -n "$tag" ]; then
    printf '%s\n' "${tag#v}"
    return 0
  fi
  warn "GitHub 接口不可用，改读 updates.json 镜像"
  ver="$(latest_version_from_manifest || true)"
  if [ -n "$ver" ]; then
    printf '%s\n' "$ver"
    return 0
  fi
  return 1
}

# 下载候选列表（每行：<独立来源标识>\t<下载地址>）。
# 顺序与应用的镜像链一致：gh-proxy → ghfast.top → xget → 官方直链。
tarball_candidates() {
  local version="$1"
  local asset base
  asset="ApexDrama-$version-linux-x64.tar.gz"
  base="https://github.com/$OWNER/$REPO/releases/download/v$version/$asset"
  printf '%s\t%s\n' "gh-proxy" "https://gh-proxy.com/$base"
  printf '%s\t%s\n' "ghfast" "https://ghfast.top/$base"
  printf '%s\t%s\n' "xget" "https://xget.xi-xu.me/gh/$OWNER/$REPO/releases/download/v$version/$asset"
  printf '%s\t%s\n' "official" "$base"
}

fetch_url() {
  local url="$1" dest="$2"
  curl -fL --connect-timeout 10 --max-time 600 --retry 1 --retry-delay 1 \
    -o "$dest" "$url" 2>/dev/null
}

# 下载并做 SHA-256 完整性校验（与 lib/services/update_integrity.dart 一致）：
#   - 给了可信摘要（APEX_SHA256 或 GitHub API 资产 digest）：命中即采纳，不符丢弃；
#   - 未拿到可信摘要：要求至少两家独立来源下载到的包 SHA-256 完全一致才采纳，
#     否则拒绝安装并清理所有临时文件。
download_and_verify_tarball() {
  local version="$1" dest="$2" expected_sha256="${3:-}"
  local dest_dir dl_dir candidates idx op url cand actual i matched_file matched_op seen_op
  local held_count=0
  local -a held_ops=()
  local -a held_files=()
  local -a held_shas=()

  if [ -n "$expected_sha256" ]; then
    expected_sha256="$(normalize_sha256 "$expected_sha256")" || {
      warn "期望的 SHA-256 摘要格式无效：$expected_sha256"
      return 1
    }
  else
    warn "未能获取可信 SHA-256 摘要，将要求至少两家独立镜像下载到的安装包 SHA-256 一致"
  fi

  rm -f "$dest" 2>/dev/null || true
  dest_dir="$(dirname "$dest")"
  if [ -d "$dest_dir" ] && [ -w "$dest_dir" ]; then
    dl_dir="$(mktemp -d "$dest_dir/.apexduanju-dl.XXXXXX")" || return 1
  else
    dl_dir="$(mktemp -d "${TMPDIR:-/tmp}/apexduanju-dl.XXXXXX")" || return 1
  fi

  candidates="$(tarball_candidates "$version" || true)"
  idx=0
  while IFS="$(printf '\t')" read -r op url; do
    [ -n "$op" ] && [ -n "$url" ] || continue
    idx=$((idx + 1))
    cand="$dl_dir/cand-$idx.tar.gz"
    say "下载（$op）：$url"
    if ! fetch_url "$url" "$cand" || [ ! -s "$cand" ] || ! tar -tzf "$cand" >/dev/null 2>&1; then
      rm -f "$cand" 2>/dev/null || true
      continue
    fi
    if ! actual="$(compute_sha256 "$cand")" || [ -z "$actual" ]; then
      rm -f "$cand" 2>/dev/null || true
      continue
    fi

    if [ -n "$expected_sha256" ]; then
      if [ "$actual" = "$expected_sha256" ]; then
        mv -f "$cand" "$dest"
        rm -rf "$dl_dir" 2>/dev/null || true
        say "SHA-256 校验通过（$op）：$actual"
        return 0
      fi
      warn "SHA-256 校验不匹配（$op：期望 $expected_sha256，实际 $actual），丢弃该文件"
      rm -f "$cand" 2>/dev/null || true
      continue
    fi

    matched_file=""
    matched_op=""
    i=0
    while [ "$i" -lt "$held_count" ]; do
      if [ "${held_ops[$i]}" != "$op" ] && [ "${held_shas[$i]}" = "$actual" ]; then
        matched_file="${held_files[$i]}"
        matched_op="${held_ops[$i]}"
        break
      fi
      i=$((i + 1))
    done
    if [ -n "$matched_file" ]; then
      mv -f "$matched_file" "$dest"
      rm -rf "$dl_dir" 2>/dev/null || true
      say "双来源 SHA-256 一致（$matched_op 与 $op：$actual），校验通过"
      return 0
    fi

    seen_op=0
    i=0
    while [ "$i" -lt "$held_count" ]; do
      if [ "${held_ops[$i]}" = "$op" ]; then
        seen_op=1
        break
      fi
      i=$((i + 1))
    done
    if [ "$seen_op" -eq 0 ]; then
      held_ops+=("$op")
      held_files+=("$cand")
      held_shas+=("$actual")
      held_count=$((held_count + 1))
    else
      rm -f "$cand" 2>/dev/null || true
    fi
  done <<EOF
$candidates
EOF

  rm -rf "$dl_dir" 2>/dev/null || true
  rm -f "$dest" 2>/dev/null || true
  if [ -n "$expected_sha256" ]; then
    warn "所有来源均下载失败或未通过 SHA-256 校验（已清理临时文件）"
  else
    warn "未能凑齐两家独立镜像的 SHA-256 一致校验（已清理临时文件），拒绝安装"
    warn "可稍后重试，或通过 APEX_SHA256=<64位摘要> 指定摘要，或下载本地包后用 APEX_TARBALL=<路径> APEX_SHA256=<摘要> 离线安装"
  fi
  return 1
}

main() {
  local PREFIX DATA_HOME APPS_DIR ICON_DIR BIN_DIR
  local arch expected_sha256 actual_sha256 release_json tag version asset
  local TARBALL parent dev_prefix dev_parent NEW_ROOT BACKUP ICON_PATH SHELL_HINT

  PREFIX="${APEX_PREFIX:-$HOME/.local/opt/apexduanju}"
  DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
  APPS_DIR="$DATA_HOME/applications"
  ICON_DIR="$DATA_HOME/icons/hicolor/128x128/apps"
  BIN_DIR="$HOME/.local/bin"

  trap cleanup EXIT

  # ---- 0. 环境 ----
  arch="$(uname -m)"
  [ "$arch" = "x86_64" ] || die "只提供 x86_64 包，当前架构是 $arch"
  command -v curl >/dev/null 2>&1 || die "缺少 curl，请先安装（sudo apt install curl）"
  command -v tar >/dev/null 2>&1 || die "缺少 tar"
  if ! command -v sha256sum >/dev/null 2>&1 && ! command -v shasum >/dev/null 2>&1; then
    die "缺少 sha256sum 或 shasum，无法校验安装包完整性"
  fi

  expected_sha256=""
  if [ -n "${APEX_SHA256:-}" ]; then
    expected_sha256="$(normalize_sha256 "$APEX_SHA256")" ||
      die "APEX_SHA256 格式无效（应为 64 位十六进制 SHA-256）"
  fi

  # libmpv 是运行期依赖（media_kit 链接系统库），随包不带；缺了应用起不来。
  # 只提示不中断：装包本身是完好的，装完再补库即可。
  if ! ldconfig -p 2>/dev/null | grep -q 'libmpv\.so\.2'; then
    warn "没有找到 libmpv.so.2，应用可能无法启动或播放"
    warn "Ubuntu 24.04 / Debian 13 上执行：sudo apt install libmpv2"
  fi

  # ---- 1. 取包 ----
  WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/apexduanju-install.XXXXXX")" ||
    die "无法创建临时目录"

  if [ -n "${APEX_TARBALL:-}" ]; then
    TARBALL="$APEX_TARBALL"
    [ -f "$TARBALL" ] || die "APEX_TARBALL 指向的文件不存在：$TARBALL"
    # 从发布命名里反推版本，只用于提示；本地包不必严格合规。
    version="$(basename "$TARBALL" |
      sed -n 's/^ApexDrama-\([0-9][0-9.]*\)-linux-x64\.tar\.gz$/\1/p')"
    version="${APEX_VERSION:-${version:-unknown}}"
    say "使用本地安装包：$TARBALL"
    if [ -n "$expected_sha256" ]; then
      actual_sha256="$(compute_sha256 "$TARBALL")"
      if [ "$actual_sha256" != "$expected_sha256" ]; then
        die "本地安装包 SHA-256 校验失败（期望 $expected_sha256，实际 $actual_sha256）"
      fi
      say "SHA-256 校验通过：$actual_sha256"
    fi
  else
    version=""
    if [ -n "${APEX_VERSION:-}" ]; then
      version="${APEX_VERSION#v}"
      if [ -z "$expected_sha256" ]; then
        release_json="$(fetch_release_json "releases/tags/v$version" || true)"
        if [ -n "$release_json" ]; then
          asset="ApexDrama-$version-linux-x64.tar.gz"
          expected_sha256="$(printf '%s\n' "$release_json" | parse_asset_digest_from_release "$asset" || true)"
        fi
      fi
    else
      say "查询最新版本…"
      release_json="$(fetch_release_json "releases/latest" || true)"
      tag=""
      if [ -n "$release_json" ]; then
        tag="$(printf '%s\n' "$release_json" | parse_tag_from_release || true)"
      fi
      if [ -n "$tag" ]; then
        version="${tag#v}"
        if [ -z "$expected_sha256" ]; then
          asset="ApexDrama-$version-linux-x64.tar.gz"
          expected_sha256="$(printf '%s\n' "$release_json" | parse_asset_digest_from_release "$asset" || true)"
        fi
      else
        warn "GitHub 接口不可用，改读 updates.json 镜像"
        version="$(latest_version_from_manifest || true)"
      fi
    fi
    [ -n "$version" ] ||
      die "无法解析最新版本，请用 APEX_VERSION=x.y.z 指定后重试"

    TARBALL="$WORK_DIR/ApexDrama-$version-linux-x64.tar.gz"
    say "目标版本：$version"
    download_and_verify_tarball "$version" "$TARBALL" "$expected_sha256" ||
      die "下载或完整性校验失败：可到 Release 页手动下载后通过 APEX_TARBALL 与 APEX_SHA256 离线安装"
  fi
  tar -tzf "$TARBALL" >/dev/null 2>&1 || die "安装包损坏：$TARBALL"

  # ---- 2. 解压到暂存目录并校验 ----
  say "安装到 $PREFIX（版本 $version）"
  if [ -e "$PREFIX" ] && [ ! -d "$PREFIX" ]; then
    die "$PREFIX 已存在且不是目录"
  fi
  parent="$(dirname "$PREFIX")"
  mkdir -p "$parent" || die "无法创建 $parent"
  [ -w "$parent" ] || die "$parent 不可写"

  # 跨文件系统的 mv 是「先复制再删」，不是原子的；升级时遇到这种安装目录
  # 宁可拒绝，避免中途失败留下半个目录。
  if [ -d "$PREFIX" ]; then
    dev_prefix="$(stat -c %d "$PREFIX" 2>/dev/null || true)"
    dev_parent="$(stat -c %d "$parent" 2>/dev/null || true)"
    if [ -n "$dev_prefix" ] && [ -n "$dev_parent" ] && [ "$dev_prefix" != "$dev_parent" ]; then
      die "$PREFIX 与所在目录不在同一文件系统，无法原子替换"
    fi
  fi

  # 暂存目录与安装目录同一个父级 → 同一文件系统 → 最后一步是原子的。
  STAGING="$parent/$(basename "$PREFIX").new.$$"
  rm -rf "$STAGING" 2>/dev/null || true
  mkdir -p "$STAGING" || die "无法创建暂存目录 $STAGING"
  tar -xzf "$TARBALL" -C "$STAGING" || die "解压失败（磁盘已满或包损坏）"

  # 发布包只有一个顶层 bundle/；也兼容直接把内容打在根上的包。
  if [ -d "$STAGING/bundle" ]; then
    NEW_ROOT="$STAGING/bundle"
  else
    NEW_ROOT="$STAGING"
  fi
  [ -f "$NEW_ROOT/apexduanju" ] || die "安装包里没有可执行文件 apexduanju"
  [ -f "$NEW_ROOT/lib/libopenhongguo.so" ] || die "安装包缺少 lib/libopenhongguo.so"
  chmod +x "$NEW_ROOT/apexduanju" 2>/dev/null || true
  [ -x "$NEW_ROOT/apexduanju" ] || die "安装包里的 apexduanju 不可执行"

  # ---- 3. 替换（失败要把旧版本放回去）----
  if [ -d "$PREFIX" ]; then
    BACKUP="$parent/$(basename "$PREFIX").bak.$$"
    rm -rf "$BACKUP" 2>/dev/null || true
    say "备份旧版本：$BACKUP"
    mv "$PREFIX" "$BACKUP" || die "无法重命名旧版本（是否有进程占用？）"
    if ! mv "$NEW_ROOT" "$PREFIX"; then
      if mv "$BACKUP" "$PREFIX"; then
        die "新版本无法就位，已恢复旧版本"
      fi
      die "新版本无法就位，且恢复失败；旧版本在 $BACKUP"
    fi
    rm -rf "$BACKUP" 2>/dev/null || warn "未能删除备份 $BACKUP（可手动删除）"
    say "已升级"
  else
    mv "$NEW_ROOT" "$PREFIX" || die "无法就位新版本"
    say "已安装"
  fi

  # ---- 4. 桌面入口 / 图标 / 命令 ----
  mkdir -p "$ICON_DIR" "$APPS_DIR" 2>/dev/null || true
  ICON_PATH="$PREFIX/data/apexduanju.png"
  if [ -f "$ICON_PATH" ] && cp -f "$ICON_PATH" "$ICON_DIR/apexduanju.png" 2>/dev/null; then
    ICON_PATH="$ICON_DIR/apexduanju.png"
  fi

  # 菜单项写不进去不该让整个安装失败：应用已经在磁盘上了，用户还能从
  # 安装目录直接运行。
  if cat >"$APPS_DIR/apexduanju.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=ApexDrama
GenericName=Short Drama Player
Comment=短剧客户端
Exec="$PREFIX/apexduanju"
Icon=$ICON_PATH
Terminal=false
Categories=AudioVideo;Video;Player;
StartupWMClass=com.apex.apexduanju
EOF
  then
    chmod 0644 "$APPS_DIR/apexduanju.desktop" 2>/dev/null || true
  else
    warn "未能写入菜单项 $APPS_DIR/apexduanju.desktop（不影响使用）"
  fi

  # 菜单缓存：有 update-desktop-database 就刷新，没有也不影响（多数桌面会
  # 自己发现新文件）。
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
  fi

  SHELL_HINT="$BIN_DIR/apexduanju"
  if mkdir -p "$BIN_DIR" 2>/dev/null && [ -w "$BIN_DIR" ]; then
    if ln -sfn "$PREFIX/apexduanju" "$BIN_DIR/apexduanju"; then
      :
    else
      SHELL_HINT=""
    fi
  else
    SHELL_HINT=""
  fi

  cat <<EOF

安装完成：$version
  安装目录：$PREFIX
  菜单项：  $APPS_DIR/apexduanju.desktop
启动方式：
  - 在应用菜单里搜索「ApexDrama」
  - 终端执行：$PREFIX/apexduanju
EOF
  if [ -n "$SHELL_HINT" ]; then
    cat <<EOF
  - 或（~/.local/bin 在 PATH 里时）：apexduanju
EOF
  fi
  cat <<EOF

以后再升级，重跑本脚本即可（也可以等应用内提示更新）。
EOF
}

if [ -z "${APEX_INSTALL_SOURCE_ONLY:-}" ]; then
  main ${1+"$@"}
fi
