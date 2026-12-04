#!/usr/bin/env bash
# ============================================================
# leads-background 静态校验脚本（lint）
# 用途：在修改 SKILL.md / 脚本后跑一遍，拦住历史上反复出现的
#       「增量修改漏改旧文案 → 规则自相矛盾」类缺陷。
# 用法：bash lint.sh            （在 skill 目录内运行）
#       bash lint.sh /path/to/skill
# 退出码：0=全部通过 1=有 ERROR
# ============================================================
set -uo pipefail

DIR="${1:-$(cd "$(dirname "$0")" && pwd)}"
cd "$DIR" || { echo "❌ 无法进入目录: $DIR"; exit 1; }

ERRORS=0
WARNS=0
err()  { echo "❌ ERROR: $*"; ERRORS=$((ERRORS+1)); }
warn() { echo "⚠️  WARN : $*"; WARNS=$((WARNS+1)); }
ok()   { echo "✅ $*"; }

SKILL="SKILL.md"
[ -f "$SKILL" ] || { echo "❌ 找不到 ${SKILL}（当前目录: ${DIR}）"; exit 1; }

echo "🔍 校验目标: $DIR"
echo ""

# ------------------------------------------------------------
# 1. frontmatter 必填项
# ------------------------------------------------------------
echo "── 1. frontmatter ──"
if [ "$(head -1 "$SKILL")" != "---" ]; then
  err "SKILL.md 首行必须是 ---"
else
  fm_end=$(awk 'NR>1 && /^---$/{print NR; exit}' "$SKILL")
  if [ -z "$fm_end" ]; then
    err "frontmatter 未闭合（缺少第二个 ---）"
  else
    fm=$(sed -n "1,${fm_end}p" "$SKILL")
    for key in name description; do
      echo "$fm" | grep -qE "^${key}: *[^ ]" || err "frontmatter 缺少必填字段: $key"
    done
    echo "$fm" | grep -qE "^name: *leads-background" || err "frontmatter name 必须是 leads-background"
    if echo "$fm" | grep -qE "^version: *[0-9]{8}[a-z]?"; then
      ok "frontmatter 含 version: $(echo "$fm" | grep -E '^version:' | head -1 | sed 's/version: *//')"
    else
      warn "frontmatter 缺少 version（格式应为 YYYYMMDDx，如 20261204a）"
    fi
  fi
fi

# ------------------------------------------------------------
# 2. 十三主板块完整性
# ------------------------------------------------------------
echo ""
echo "── 2. 报告主板块完整性 ──"
for sec in "一、基础档案" "二、" "三、业务定位" "四、供应链现状" "五、线上资产" "六、" "七、" "八、" "九、" "十、风险" "十一、业务对接建议" "十二、备注说明" "十三、"; do
  grep -q "## ${sec}" "$SKILL" || err "缺少主板块: ## ${sec}"
done
ok "13 主板块标题检查完毕"

# ------------------------------------------------------------
# 3. 已知的矛盾表述黑名单（历史上真实出现过的 P0）
# ------------------------------------------------------------
echo ""
echo "── 3. 矛盾表述黑名单 ──"
# 3.1 「逐字一致」与豆包呈现规范冲突
if grep -nE "逐字一致" "$SKILL" | grep -vE "替代旧|一致性口径|不得删改|历史|由此产生" >/dev/null 2>&1; then
  err "发现未加限定的「逐字一致」表述（与豆包呈现规范冲突，P0-1）:"
  grep -nE "逐字一致" "$SKILL" | grep -vE "替代旧|一致性口径|不得删改|历史|由此产生" | sed 's/^/     /'
else
  ok "无冲突的「逐字一致」表述"
fi

# 3.2 「13 板块」必须带条件限定
if grep -nE "全 ?13 ?板块|十三个主板块|完整 ?13 ?板块" "$SKILL" | grep -vE "上市公司|非上市|板块数口径|实际输出|13 主板块" >/dev/null 2>&1; then
  err "发现未加条件限定的「13 板块」表述（与非上市/轻量版冲突，P0-2）:"
  grep -nE "全 ?13 ?板块|十三个主板块|完整 ?13 ?板块" "$SKILL" | grep -vE "上市公司|非上市|板块数口径|实际输出|13 主板块" | sed 's/^/     /'
else
  ok "「13 板块」表述均已条件化"
fi

# 3.3 「任意平台必须实时进度」与静默铁律冲突
if grep -nE "任意( Agent)? ?平台.*(必须|都).*(实时进度|看到进度)|必须能看到实时进度" "$SKILL" >/dev/null 2>&1; then
  err "发现「任意平台必须实时进度」类绝对化表述（与静默执行铁律冲突）:"
  grep -nE "任意( Agent)? ?平台.*(必须|都).*(实时进度|看到进度)|必须能看到实时进度" "$SKILL" | sed 's/^/     /'
else
  ok "无「任意平台必须播报」类矛盾表述"
fi

# 3.4 推理邮箱不得默认生成
if grep -nE "推理邮箱.*默认一并发出|默认生成.*推理邮箱|推理邮箱（分区二）默认" "$SKILL" >/dev/null 2>&1; then
  err "推理邮箱仍为默认生成（应为默认关闭，合规风险）:"
  grep -nE "推理邮箱.*默认一并发出|默认生成.*推理邮箱|推理邮箱（分区二）默认" "$SKILL" | sed 's/^/     /'
else
  ok "推理邮箱为默认关闭"
fi

# 3.5 换算规则必须含归一化步骤（防 1000 倍错误）
if grep -q "换算两步法\|先归一到" "$SKILL"; then
  ok "营收换算含归一化两步法"
else
  err "营收换算缺少「先归一到百万元再乘汇率」步骤（1000 倍错误风险）"
fi

# 3.6 汇率日期必须如实标注
if grep -q "实际取到的中间价日期\|汇率日期必须如实标注" "$SKILL"; then
  ok "汇率日期如实标注规则在位"
else
  err "缺少「汇率按实际取到的日期如实标注」规则（缓存检索下会失实）"
fi

# ------------------------------------------------------------
# 4. 交叉引用可解析性
# ------------------------------------------------------------
echo ""
echo "── 4. 交叉引用 ──"
# 硬性核心规则 1-6
for n in 1 2 3 4 5 6; do
  grep -qE "硬性核心规则${n}】" "$SKILL" || err "缺少【硬性核心规则${n}】定义"
done
ok "硬性核心规则 1-6 定义齐全"

# 被引用的执行约束编号必须存在定义
refs=$(grep -oE "执行约束 ?#?([0-9]{1,2})" "$SKILL" | grep -oE "[0-9]{1,2}" | sort -u)
for n in $refs; do
  grep -qE "^${n}\." "$SKILL" || warn "引用了执行约束 #${n}，但未找到对应编号定义"
done
ok "执行约束引用检查完毕"

# § 引用
for s in "2.1" "2.2" "2.3" "十一" "十二" "十三"; do
  grep -qE "(### ${s}|## ${s})" "$SKILL" || warn "引用了 §${s}，但未找到对应章节标题"
done
ok "§ 章节引用检查完毕"

# ------------------------------------------------------------
# 5. 脚本语法
# ------------------------------------------------------------
echo ""
echo "── 5. 脚本语法 ──"
if command -v bash >/dev/null 2>&1; then
  if bash -n update.sh 2>/dev/null; then ok "update.sh 语法通过"; else err "update.sh 语法错误"; fi
  if [ -f lint.sh ] && bash -n lint.sh 2>/dev/null; then ok "lint.sh 语法通过"; fi
fi
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck -S error update.sh >/dev/null 2>&1; then ok "shellcheck 无 error"
  else warn "shellcheck 报告问题，运行: shellcheck update.sh"; fi
else
  warn "未安装 shellcheck（可选），跳过深度检查"
fi

# ------------------------------------------------------------
# 6. 分发完整性
# ------------------------------------------------------------
echo ""
echo "── 6. 分发文件完整性 ──"
for f in SKILL.md README.md update.sh update.ps1; do
  [ -f "$f" ] || err "缺少分发文件: $f"
done
ok "分发文件齐全"

# 纯净性：skill 本体不得含个人/公司专有信息
if grep -nE "wiseinco|WiseInCo|SBS|zipper|拉链|dennis@|东莞" "$SKILL" README.md >/dev/null 2>&1; then
  warn "分发文件中检测到疑似个人/公司专有信息（应保持分发纯净）:"
  grep -nE "wiseinco|WiseInCo|SBS|zipper|拉链|dennis@|东莞" "$SKILL" README.md | head -5 | sed 's/^/     /'
else
  ok "分发文件无个人/公司专有信息"
fi

# ------------------------------------------------------------
# 7. 体积与 token 成本提示
# ------------------------------------------------------------
echo ""
echo "── 7. 体积 ──"
sz=$(wc -c < "$SKILL" | tr -d ' ')
echo "   SKILL.md = ${sz} 字节（约 $((sz/3)) token 量级，估算）"
if [ "$sz" -gt 90000 ]; then
  warn "SKILL.md 超过 90KB，上下文成本偏高，建议评估拆分 references/"
elif [ "$sz" -gt 75000 ]; then
  warn "SKILL.md 已达 75KB+，注意每次运行的上下文成本"
else
  ok "体积在可接受范围"
fi

# ------------------------------------------------------------
echo ""
echo "════════════════════════════════════"
if [ "$ERRORS" -gt 0 ]; then
  echo "❌ 校验未通过：$ERRORS 个 ERROR，$WARNS 个 WARN"
  exit 1
fi
echo "✅ 校验通过（$WARNS 个 WARN）"
exit 0
