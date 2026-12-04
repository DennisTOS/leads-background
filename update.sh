#!/usr/bin/env bash
# ============================================================
# leads-background 一键更新脚本 v2（安全加固版）
#
# 安全特性：
#   1. 原子写入：先下载到临时文件 → 校验 → mv 原子替换，绝不留下截断文件
#   2. 内容校验：SKILL.md 必须以 --- 开头且含 name: leads-background
#   3. 哈希校验：若能取到 SHA256SUMS（仅从主源取），强制校验下载文件
#   4. 镜像需显式开启：第三方 GitHub Proxy 镜像默认禁用（防供应链投毒），
#      且 .sh / .ps1 可执行脚本永不从镜像下载
#   5. 覆盖前自动备份：保留最近 3 份 .bak，本地改动丢失可找回
#   6. 脚本自身最后更新：先下到 .new，全部完成后 mv 替换（原子，安全）
#   7. 代理探测验证连通性，不覆盖已有环境变量代理，全失败回退直连
#
# 用法:
#   bash update.sh                    更新所有已安装 Agent 的 skill 目录
#   bash update.sh -q                 静默模式（仅真更新时才输出）
#   bash update.sh codex              只更新指定 Agent（workbuddy/codex/claude/cursor）
#   bash update.sh --dir /自定义路径   更新自定义目录
#   bash update.sh --allow-mirror     允许在主源失败时使用第三方镜像（非官方源，介意安全者勿用）
#   bash update.sh --no-backup        不生成备份（不推荐）
# ============================================================
set -uo pipefail

QUIET=0
ALLOW_MIRROR=0
DO_BACKUP=1
TARGETS=()

info() { if [ "$QUIET" -eq 0 ]; then echo "$@"; fi; }

REPO="DennisTOS/leads-background"
BRANCH="main"
BASE="https://raw.githubusercontent.com/${REPO}/${BRANCH}"
API="https://api.github.com/repos/${REPO}/contents"

# 已知 Agent 的 skill 目录（只更新实际存在的；新 Agent 在此加一行即可）
# 注意：兼容 macOS 自带 bash 3.2，不使用关联数组，用两个平行数组
AGENT_NAMES=(workbuddy codex claude cursor)
AGENT_DIRS=(
  "$HOME/.workbuddy/skills/leads-background"
  "$HOME/.codex/skills/leads-background"
  "$HOME/.claude/skills/leads-background"
  "$HOME/.cursor/skills/leads-background"
)

# 按 Agent 名解析目录；找不到返回 1
resolve_agent_dir() {
  local name="$1" i
  for i in "${!AGENT_NAMES[@]}"; do
    if [ "${AGENT_NAMES[$i]}" = "$name" ]; then
      echo "${AGENT_DIRS[$i]}"
      return 0
    fi
  done
  return 1
}

# 解析参数
ARGS=("$@")
i=0
while [ "$i" -lt "${#ARGS[@]}" ]; do
  a="${ARGS[$i]}"
  case "$a" in
    -q|--quiet) QUIET=1 ;;
    --allow-mirror) ALLOW_MIRROR=1 ;;
    --no-backup) DO_BACKUP=0 ;;
    --dir)
      i=$((i+1))
      if [ "$i" -lt "${#ARGS[@]}" ]; then TARGETS+=("${ARGS[$i]}"); fi
      ;;
    -h|--help)
      sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      d=$(resolve_agent_dir "$a")
      if [ -n "$d" ]; then
        TARGETS+=("$d")
      else
        echo "⚠️  未知 Agent: ${a}（可用: ${AGENT_NAMES[*]}）" >&2
      fi
      ;;
  esac
  i=$((i+1))
done

# 无参数：自动收集所有已安装 Agent 的目录；一个都没有时回退 workbuddy
if [ "${#TARGETS[@]}" -eq 0 ]; then
  for i in "${!AGENT_NAMES[@]}"; do
    d="${AGENT_DIRS[$i]}"
    if [ -d "$d" ]; then TARGETS+=("$d"); fi
  done
  if [ "${#TARGETS[@]}" -eq 0 ]; then
    TARGETS+=("${AGENT_DIRS[0]}")
  fi
fi

# ============================================================
# 代理探测（验证连通性，不盲目采用 git 配置，不覆盖环境变量代理）
# ⚠️ 探测目标必须是真实下载目标（raw.githubusercontent.com），
#    不能用 gstatic 之类的通用探针——实测发现某些代理能通通用探针
#    却对 GitHub 返回 502，误判会导致全部下载失败。
# ============================================================
PROBE_URL="${BASE}/README.md"

probe_proxy() {
  local p="$1"
  [ -z "$p" ] && return 1
  curl -s -o /dev/null --connect-timeout 4 --max-time 10 -x "$p" "$PROBE_URL" 2>/dev/null
}

detect_proxy() {
  local p=""
  # 1) 已有环境变量代理：优先验证（不覆盖）；必须能访问真实目标才采用
  for v in HTTPS_PROXY https_proxy HTTP_PROXY http_proxy; do
    p=$(eval "echo \${$v:-}")
    if [ -n "$p" ] && probe_proxy "$p"; then
      echo "$p"; return 0
    fi
  done
  # 2) git 全局配置代理：必须验证连通性才采用
  p=$(git config --global --get http.proxy 2>/dev/null)
  if [ -n "$p" ] && probe_proxy "$p"; then echo "$p"; return 0; fi
  # 3) 常见本地端口逐个探测
  for port in 7890 7897 10809 1080 8080; do
    p="http://127.0.0.1:${port}"
    if probe_proxy "$p"; then echo "$p"; return 0; fi
  done
  return 1
}

PROXY=""
if command -v curl >/dev/null 2>&1; then
  PROXY=$(detect_proxy) || true
fi
CURL_EXTRA=""
if [ -n "$PROXY" ]; then
  CURL_EXTRA="-x $PROXY"
  info "   已检测到可用代理（已验证可访问 GitHub）: $PROXY"
else
  info "   未检测到可访问 GitHub 的代理，将直连尝试（已有环境变量代理不会被覆盖）"
fi

info "📦 leads-background 更新脚本 v2（安全加固版）"
info "   源仓库: ${REPO} (${BRANCH})"
info "   目标目录: ${TARGETS[*]}"
if [ "$ALLOW_MIRROR" -eq 1 ]; then
  info "   ⚠️ 已允许第三方镜像：主源失败时会回退到 ghproxy 等非官方源（可执行脚本仍只走主源）"
fi

# ============================================================
# 下载源：主源优先；镜像需显式开启
# ============================================================
CANDIDATE_BASES=("$BASE")
if [ "$ALLOW_MIRROR" -eq 1 ]; then
  CANDIDATE_BASES+=("https://ghproxy.com/${BASE}" "https://ghproxy.net/${BASE}" "https://mirror.ghproxy.com/${BASE}")
fi

# 可执行脚本永不从镜像下载
is_executable_file() {
  case "$1" in
    *.sh|*.ps1) return 0 ;;
    *) return 1 ;;
  esac
}

# ============================================================
# 哈希工具（兼容 macOS shasum / Linux sha256sum）
# ============================================================
sha256_of() {
  local f="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$f" 2>/dev/null | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$f" 2>/dev/null | awk '{print $1}'
  else
    echo ""
  fi
}

# 取远端 SHA256SUMS（仅主源，不走镜像）；取不到返回空
fetch_sums() {
  local tmp="$1"
  if curl -fsSL --http1.1 $CURL_EXTRA -o "$tmp" "${BASE}/SHA256SUMS" 2>/dev/null; then
    if [ -s "$tmp" ]; then return 0; fi
  fi
  rm -f "$tmp" 2>/dev/null
  return 1
}

# 从 SHA256SUMS 中查某文件的期望哈希
sum_for() {
  local sums_file="$1" f="$2"
  [ -f "$sums_file" ] || { echo ""; return; }
  awk -v n="$f" '$2==n || $2=="./"n {print $1; exit}' "$sums_file" 2>/dev/null
}

# ============================================================
# 内容校验（防截断 / 防被替换成无关文件）
# ============================================================
validate_content() {
  local f="$1" path="$2"
  local sz
  sz=$(wc -c < "$path" 2>/dev/null | tr -d ' ')
  case "$sz" in ''|*[!0-9]*) echo "  ❌ $f 大小异常" >&2; return 1 ;; esac
  if [ "$sz" -lt 100 ]; then
    echo "  ⚠️ $f 下载文件异常小 (${sz} 字节)，疑似截断，已放弃写入" >&2
    return 1
  fi
  case "$f" in
    SKILL.md)
      # 必须以 frontmatter 开头且声明了正确的 name
      if ! head -1 "$path" | grep -q '^---$'; then
        echo "  ❌ SKILL.md 首行不是 ---（frontmatter 缺失），疑似下载异常或被篡改，已放弃写入" >&2
        return 1
      fi
      if ! head -20 "$path" | grep -q '^name: leads-background'; then
        echo "  ❌ SKILL.md 缺少 name: leads-background，疑似下载异常或被篡改，已放弃写入" >&2
        return 1
      fi
      ;;
    *.sh)
      if ! head -1 "$path" | grep -q '^#!/usr/bin/env bash'; then
        echo "  ❌ $f 首行 shebang 异常，已放弃写入" >&2
        return 1
      fi
      ;;
  esac
  return 0
}

# ============================================================
# 备份（保留最近 3 份）
# ============================================================
backup_file() {
  local path="$1"
  [ "$DO_BACKUP" -eq 1 ] || return 0
  [ -f "$path" ] || return 0
  local ts
  ts=$(date +%Y%m%d-%H%M%S 2>/dev/null) || ts="unknown"
  local bak="${path}.bak.${ts}"
  if cp -p "$path" "$bak" 2>/dev/null; then
    info "  💾 已备份: $(basename "$bak")"
    # 清理旧备份，只保留最近 3 份
    local base
    base=$(basename "$path")
    # shellcheck disable=SC2012
    ls -1t "${path}".bak.* 2>/dev/null | tail -n +4 | while read -r old; do
      rm -f "$old" 2>/dev/null
    done
  fi
}

# ============================================================
# 下载到临时文件（不直接写目标路径）
# ============================================================
# 返回 0=成功 1=全部源失败 2=无下载工具
download_to_tmp() {
  local tmp="$1" f="$2" cb
  for cb in "${CANDIDATE_BASES[@]}"; do
    # 可执行脚本只允许主源
    if [ "$cb" != "$BASE" ] && is_executable_file "$f"; then
      continue
    fi
    if command -v curl >/dev/null 2>&1; then
      if curl -fsSL --http1.1 $CURL_EXTRA -o "$tmp" "${cb}/${f}" 2>/dev/null; then return 0; fi
    elif command -v wget >/dev/null 2>&1; then
      if wget -q -O "$tmp" "${cb}/${f}" 2>/dev/null; then return 0; fi
    else
      echo "  ❌ 未找到 curl 或 wget，无法下载" >&2
      return 2
    fi
  done
  return 1
}

# ============================================================
# 更新单个目录
# 返回：0=无变更 1=有变更 2=致命错误
# ============================================================
FILES=(SKILL.md README.md CHANGELOG.md lint.sh update.ps1 update.sh)   # 脚本自身放最后

update_dir() {
  local TARGET_DIR="$1"
  local changed=0
  local failed=0
  mkdir -p "$TARGET_DIR" || { echo "  ❌ 无法创建目录 $TARGET_DIR" >&2; return 2; }

  # 先取远端 SHA256SUMS（仅主源）；取不到则降级为仅内容校验
  local SUMS=""
  local sums_tmp
  sums_tmp=$(mktemp 2>/dev/null) || sums_tmp=""
  if [ -n "$sums_tmp" ] && fetch_sums "$sums_tmp"; then
    SUMS="$sums_tmp"
    info "  🔐 已获取远端 SHA256SUMS，启用哈希校验"
  else
    [ -n "$sums_tmp" ] && rm -f "$sums_tmp" 2>/dev/null
    info "  ⚠️ 未取到 SHA256SUMS，本次降级为「大小 + 内容特征」校验（建议检查网络后重跑以启用哈希校验）"
  fi

  for f in "${FILES[@]}"; do
    local local_path="$TARGET_DIR/$f"
    local old_size=0
    if [ -f "$local_path" ]; then
      old_size=$(wc -c < "$local_path" | tr -d ' ')
    fi

    local tmp_f
    tmp_f=$(mktemp 2>/dev/null) || tmp_f=""
    if [ -z "$tmp_f" ]; then
      echo "  ❌ 无法创建临时文件，跳过 $f" >&2
      continue
    fi

    local dl_rc=0
    download_to_tmp "$tmp_f" "$f" || dl_rc=$?
    if [ "$dl_rc" -ne 0 ]; then
      rm -f "$tmp_f" 2>/dev/null
      if [ "$dl_rc" -eq 2 ]; then return 2; fi
      if [ "$ALLOW_MIRROR" -eq 1 ]; then
        echo "  ❌ $f 下载失败（主源与第三方镜像均不可达）" >&2
      else
        echo "  ❌ $f 下载失败（主源不可达；如需使用第三方镜像请加 --allow-mirror）" >&2
      fi
      echo "     可能原因：①网络不通 ②代理未启动 ③GitHub 被拦截。可稍后重试或加 --allow-mirror" >&2
      failed=$((failed+1))
      continue
    fi

    # 校验 1：内容特征（防截断 / 防替换）
    if ! validate_content "$f" "$tmp_f"; then
      rm -f "$tmp_f" 2>/dev/null
      failed=$((failed+1))
      continue
    fi

    # 校验 2：哈希（有 SHA256SUMS 时强制）
    if [ -n "$SUMS" ]; then
      local expect actual
      expect=$(sum_for "$SUMS" "$f")
      actual=$(sha256_of "$tmp_f")
      if [ -n "$expect" ] && [ -n "$actual" ]; then
        if [ "$expect" != "$actual" ]; then
          echo "  🚨 $f 哈希校验失败！期望 ${expect:0:12}… 实际 ${actual:0:12}…" >&2
          echo "     已拒绝写入。请检查网络/镜像是否被劫持，或联系维护者核对 SHA256SUMS" >&2
          rm -f "$tmp_f" 2>/dev/null
          failed=$((failed+1))
          continue
        fi
      fi
    fi

    # 内容一致 → 跳过
    if [ -f "$local_path" ] && cmp -s "$tmp_f" "$local_path"; then
      rm -f "$tmp_f" 2>/dev/null
      info "  ✅ $f 已是最新 (${old_size} 字节)，跳过"
      continue
    fi

    # 脚本自身：先写 .new，等全部跑完再原子替换（避免运行中自覆盖）
    if [ "$f" = "update.sh" ]; then
      local new_path="${local_path}.new"
      if mv -f "$tmp_f" "$new_path" 2>/dev/null; then
        backup_file "$local_path"
        echo "  ⬇️  $f 已下载到 update.sh.new，将在本次更新结束后自动替换"
        changed=1
        SELF_NEWS+=("$new_path")
        SELF_TARGETS+=("$local_path")
      else
        rm -f "$tmp_f" 2>/dev/null
        echo "  ❌ $f 写入 .new 失败，跳过" >&2
        failed=$((failed+1))
      fi
      continue
    fi

    # 常规文件：备份 → 原子替换
    backup_file "$local_path"
    if mv -f "$tmp_f" "$local_path" 2>/dev/null; then
      local new_size
      new_size=$(wc -c < "$local_path" | tr -d ' ')
      echo "  ✅ $f 已更新 (${old_size} → ${new_size} 字节)"
      changed=1
    else
      rm -f "$tmp_f" 2>/dev/null
      echo "  ❌ $f 写入失败（权限不足？），已保持原文件不变" >&2
      failed=$((failed+1))
    fi
  done

  [ -n "$SUMS" ] && rm -f "$SUMS" 2>/dev/null

  # 有文件处理失败 → 绝不能报「全部已是最新」（否则误导用户以为已同步）
  if [ "$failed" -gt 0 ]; then
    echo "⚠️  $TARGET_DIR 有 $failed 个文件未能更新（原因见上方），当前内容可能不是最新版。" >&2
    return 2
  fi
  if [ "$changed" -eq 1 ]; then
    echo "📍 $TARGET_DIR 已更新，重启对应 Agent 对话即可加载新版本。"
    return 1
  fi
  info "📍 $TARGET_DIR 全部已是最新。"
  return 0
}

SELF_NEWS=()
SELF_TARGETS=()
OVERALL=0
FAILED=0
for t in "${TARGETS[@]}"; do
  echo ""
  echo "==> $t"
  update_dir "$t"
  rc=$?
  if [ "$rc" -eq 1 ]; then OVERALL=1; fi
  if [ "$rc" -eq 2 ]; then
    FAILED=1
    echo "  ⚠️ 该目录出现致命错误，继续处理其余目录" >&2
  fi
done

# 最后原子替换脚本自身（mv 是 rename 操作，运行中的 bash 仍读旧 inode，安全）
if [ "${#SELF_NEWS[@]}" -gt 0 ]; then
  echo ""
  j=0
  while [ "$j" -lt "${#SELF_NEWS[@]}" ]; do
    src="${SELF_NEWS[$j]}"
    dst="${SELF_TARGETS[$j]}"
    if [ -f "$src" ] && mv -f "$src" "$dst" 2>/dev/null; then
      echo "🔄 update.sh 自身已更新为最新版: ${dst}（下次运行即生效）"
    else
      echo "⚠️ update.sh 自身替换失败，请手动执行: mv -f \"${src}\" \"${dst}\"" >&2
    fi
    j=$((j+1))
  done
fi

echo ""
if [ "$FAILED" -eq 1 ]; then
  echo "⚠️ 部分目录更新失败，请查看上方错误信息后重试（当前内容可能不是最新版）。"
  exit 2
fi
if [ "$OVERALL" -eq 0 ]; then
  info "🎉 全部已是最新，无需更新！"
fi
