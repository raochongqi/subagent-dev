#!/usr/bin/env bash
# check-alignment.sh — 任务书「引用完整性」与「设计锁一致性」校验（fail-closed）
#
# 设计锁的判定是三方一致：任务书锁块 ⇄ DESIGN.lock ⇄ 实际文件。
# 只比其中两方等于没比：换掉图、改一行任务书 hash，就能骗过「只比两方」的脚本。
#
# 用法：
#   check-alignment.sh <任务文档.md> [--design <设计稿>] [--design-lock <DESIGN.lock>] [--verify-refs] [-q]
#
# 退出码（多个错误取最严重者）：
#   0 通过   1 需求区不合格   2 设计锁不合格   3 结构/用法错误、外观写法不合法、引用指向不存在

set -u

die() { echo "✗ $*" >&2; exit 3; }

usage() {
  cat <<'USAGE'
用法：
  check-alignment.sh <任务文档.md> [--design <设计稿>] [--design-lock <DESIGN.lock>] [--verify-refs] [-q]

退出码（多个错误取最严重者）：
  0 通过   1 需求区不合格   2 设计锁不合格   3 结构/用法错误、外观写法不合法、引用指向不存在

必填：任务书里要有一行「外观：无」「外观：待批」或「外观：有 <设计稿路径>」——
     「有」后面只写路径，路径必须存在，且与锁块 design: 指向同一份文件。
USAGE
}

BRIEF=""; DESIGN=""; LOCK=""; VERIFY_REFS=0; QUIET=0
while [ $# -gt 0 ]; do
  case "$1" in
    --design)      [ $# -ge 2 ] && [ "${2#-}" = "$2" ] || die "--design 需要一个路径（不能以 - 开头）"; DESIGN="$2"; shift 2 ;;
    --design-lock) [ $# -ge 2 ] && [ "${2#-}" = "$2" ] || die "--design-lock 需要一个路径"; LOCK="$2"; shift 2 ;;
    --verify-refs) VERIFY_REFS=1; shift ;;
    -q|--quiet)    QUIET=1; shift ;;
    -h|--help)     usage; exit 0 ;;
    -*)            die "未知参数：$1" ;;
    *)             [ -z "$BRIEF" ] || die "只能校验一个任务书"; BRIEF="$1"; shift ;;
  esac
done

[ -n "$BRIEF" ] || die "用法：check-alignment.sh <任务文档.md> [--design <路径>] [--design-lock <DESIGN.lock>] [--verify-refs]"
[ -f "$BRIEF" ] || die "任务书不存在：$BRIEF"

FAIL=0
bump() { [ "$1" -gt "$FAIL" ] && FAIL="$1" || true; }
fail2() { echo "✗ $*"; bump 2; }
fail3() { echo "✗ $*"; bump 3; }

# sha256：GNU 的 sha256sum、macOS/BSD 的 shasum、只有 openssl 的环境都要能跑
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
  elif command -v openssl >/dev/null 2>&1; then openssl dgst -sha256 "$1" | sed 's/.*=[[:space:]]*//'
  else echo "✗ 找不到 sha256 工具（sha256sum / shasum / openssl 都没有）" >&2; exit 3
  fi
}

# 引用校验认哪些扩展名：内置一张大表，可用 REF_EXTS 环境变量或 overlay 的 ref_exts: 覆盖
DEFAULT_REF_EXTS="ts tsx js jsx mjs cjs md markdown json py rs go java kt kts cs c h cpp hpp cc rb php swift m mm scss css html htm vue svelte astro yml yaml toml ini sh ps1 ps sql tex ex exs lua dart zig"
REF_EXTS="${REF_EXTS:-}"

# 路径解析：绝对路径 > 任务书所在树的根 > 主仓根 > 给它的 base 目录。
# 任务书里写的是「仓库根相对」路径（.docs/design/...），脚本却曾经在 lock 旁边再拼一次，
# 结果是 .docs/design/<slug>/.docs/design/<slug>/mock.html —— 按规范布局永远红。
# 根必须从**任务书所在目录**算：lead 在主仓里拿 worktree 的文档重跑闸门时，cwd 不是那棵树。
BRIEF_DIR=$(cd "$(dirname "$BRIEF")" && pwd)
REPO_ROOT=$(git -C "$BRIEF_DIR" rev-parse --show-toplevel 2>/dev/null || true)
# worktree 里 toplevel 是 worktree 自己；但设计稿可能已经合并进主仓、
# 或任务已经合并、在主仓里核对，所以还要能解析到主仓根（git 公共目录的上一级）。
GIT_COMMON=$(git -C "$BRIEF_DIR" rev-parse --git-common-dir 2>/dev/null || true)
MAIN_ROOT=""
[ -n "$GIT_COMMON" ] && MAIN_ROOT=$(cd "$BRIEF_DIR" 2>/dev/null && cd "$GIT_COMMON" 2>/dev/null && cd .. && pwd)
[ "$MAIN_ROOT" = "$REPO_ROOT" ] && MAIN_ROOT=""
resolve_path() {
  _p=$1; _base=${2:-.}
  case "$_p" in
    /*) printf '%s' "$_p"; return ;;
  esac
  if [ -n "$REPO_ROOT" ] && [ -f "$REPO_ROOT/$_p" ]; then printf '%s' "$REPO_ROOT/$_p"; return; fi
  if [ -f "$_p" ]; then printf '%s' "$_p"; return; fi
  if [ -n "$MAIN_ROOT" ] && [ -f "$MAIN_ROOT/$_p" ]; then printf '%s' "$MAIN_ROOT/$_p"; return; fi
  if [ -f "$_base/$_p" ]; then printf '%s' "$_base/$_p"; return; fi
  printf '%s' "$_p"
}

# ---------------------------------------------------------------
# 0) 锁块提取：优先 fenced code block；否则从 `design:` 起到空行为止
# ---------------------------------------------------------------
extract_lock_block() {
  awk '
    /^[[:space:]]*```/ {
      if (inb) { if (hasd && hass) { printf "%s", buf; exit } ; buf=""; hasd=0; hass=0; inb=0; next }
      buf=""; hasd=0; hass=0; inb=1; next
    }
    inb {
      buf = buf $0 "\n"
      if ($0 ~ /^[[:space:]]*design[[:space:]]*[:：]/) hasd=1
      if ($0 ~ /^[[:space:]]*sha256[[:space:]]*[:：]/) hass=1
    }
    END { if (inb && hasd && hass) printf "%s", buf }
  ' "$1"
}

# 无 fence 时：从 design: 行开始取到空行
extract_loose_block() {
  awk '
    !started && /^[[:space:]]*design[[:space:]]*[:：]/ { started=1 }
    started { if ($0 ~ /^[[:space:]]*$/) exit; print }
  ' "$1"
}

lock_field() {  # $1=block  $2=key
  printf '%s' "$1" | grep -m1 -iE "^[[:space:]]*$2[[:space:]]*[:：]" | sed -E "s/^[^:：]*[:：][[:space:]]*//" | sed -E 's/[[:space:]]+$//'
}

# ---------------------------------------------------------------
# 0) 完成判据：验收链的源头。缺了它，§1.7 的验收指标就没有依据
# ---------------------------------------------------------------
if ! grep -qE '^[[:space:]]*完成判据[[:space:]]*[:：][[:space:]]*[^[:space:]<]' "$BRIEF"; then
  echo "✗ 缺少「完成判据：…」——用户怎么判断这件事做完了。它是验收指标的源头，不能由 lead 或 owner 代填。"
  bump 1
fi

# ---------------------------------------------------------------
# 1) 需求区
# ---------------------------------------------------------------
# 标题必须基本精确：允许编号与括号后缀，不允许「背景与要求来源」这种夹带。
secs=()
while IFS= read -r _sec; do secs+=("$_sec"); done < <(awk '
  /^##(#(#)?)?[[:space:]]/ {   # 2–4 级；不用 {2,4}——区间写法在部分 awk 上行为不一致
    t=$0
    sub(/^#+[[:space:]]*/, "", t)
    sub(/^[0-9]+(\.[0-9]+)*[.)]?[[:space:]]*/, "", t)
    # 允许「需求（补充）」这类后缀；但不允许「背景与要求来源」这种夹带
    if (tolower(t) ~ /^(需求|要求|requirements?)([[:space:]]|[（(]|$)/) print NR
  }
' "$BRIEF")

if [ "${#secs[@]}" -eq 0 ]; then
  echo "✗ 找不到需求小节（标题须为「## 需求」「### 1.1 需求」「## 2. 要求」「## Requirements」，可带括号后缀）"
  echo "  不接受把全文列表当需求，也不接受「背景与要求来源」这类夹带标题。"
  bump 3
elif [ "${#secs[@]}" -gt 1 ]; then
  echo "✗ 有 ${#secs[@]} 个需求小节（第 ${secs[*]} 行）。只追加的文档最容易在这里分叉——请合并成一个。"
  bump 3
else
  start=${secs[0]}
  section=$(awk -v s="$start" '
    NR>s {
      if ($0 ~ /^#{1,4}[[:space:]]/ ) exit
      print
    }' "$BRIEF")

  total=0; untraced=0; suggest=0; placeholder=0; report=""
  while IFS= read -r line; do
    case "$line" in
      ''|'#'*) continue ;;
      '|'*)
        printf '%s' "$line" | grep -qE '^\|[-: |]+\|?[[:space:]]*$' && continue
        # 表头：任意一格含「要求/来源/条目/序号/requirement」
        printf '%s' "$line" | grep -qiE '^\|[^|]*([要条]求|来源|条目|序号|requirement)' && continue
        ;;
    esac
    printf '%s' "$line" | grep -Eq '^[[:space:]]*([-*+][[:space:]]|[0-9]+[.)][[:space:]]|\|)' || continue
    total=$((total + 1))
    if printf '%s' "$line" | grep -qE '<[^<>]{1,60}>'; then
      placeholder=$((placeholder + 1)); report="${report}  第 ${total} 条占位符未替换：${line}
"; fi
    if ! printf '%s' "$line" | grep -q '\[→'; then
      untraced=$((untraced + 1)); report="${report}  第 ${total} 条无来源：${line}
"; continue; fi
    # 来源只有三种算数：设计稿 / 用户原话 / 建议·待批。自造来源（[→ 项目规矩]、[→ 我记得]）
    # 会让「引用」变成一句免责声明，所以这里按前缀白名单卡住。
    if ! printf '%s' "$line" | grep -qE '\[→[[:space:]]*(设计稿|用户原话|建议·待批)'; then
      untraced=$((untraced + 1)); report="${report}  第 ${total} 条来源不合规（只认 设计稿/用户原话/建议·待批）：${line}
"; fi
    if printf '%s' "$line" | grep -q '建议·待批'; then
      suggest=$((suggest + 1)); report="${report}  第 ${total} 条把「建议·待批」混进了需求：${line}
"; fi
  done <<EOF
$section
EOF

  if [ "$total" -eq 0 ]; then
    echo "✗ 需求小节里没有条目（段落式需求无法校验）。请改成一行一条的列表或表格。"
    bump 1
  elif [ "$untraced" -gt 0 ] || [ "$suggest" -gt 0 ] || [ "$placeholder" -gt 0 ]; then
    echo "✗ 需求区不合格：$total 条，${untraced} 条无来源，${suggest} 条建议混入，${placeholder} 条占位符未替换"
    printf '%s' "$report"
    bump 1
  elif [ "$QUIET" -eq 0 ]; then
    echo "✓ 引用完整：$total 条要求全部可追溯"
  fi
fi

# ---------------------------------------------------------------
# 2) 设计锁：任务书 ⇄ DESIGN.lock ⇄ 实际文件
# ---------------------------------------------------------------
BRIEF_BLOCK=$(extract_lock_block "$BRIEF")
[ -n "$BRIEF_BLOCK" ] || BRIEF_BLOCK=$(extract_loose_block "$BRIEF")

# 2.0 外观声明（必填）：没有它，「删掉锁块」就是一条合法绕过路径
# 取「外观」那一行冒号后的值。用参数展开切第一个冒号，避免 sed 的多字节字符类把「无」
# 前面切出半个汉字（那样 case 匹配不到「无」，就会被当成「有外观」）。
# 只认「行首（可带引用符号）就是 外观：…」的那一行——标题「## 设计锁（仅当涉及外观…）」不算。
APPEARANCE_LINE=$(grep -m1 -E '^[[:space:]>*|+-]*外观[：:]' "$BRIEF" || true)
# 只切「外观：」这一个记号。不能先切全角冒号再切半角——后半行里出现 ASCII 冒号
# （时间 11:46、ratio 3:2）时，第二次切会把值切掉一半，把「无」误判成别的东西。
case "$APPEARANCE_LINE" in
  *外观：*) APPEARANCE=${APPEARANCE_LINE#*外观：} ;;
  *外观:*)  APPEARANCE=${APPEARANCE_LINE#*外观:} ;;
  *)        APPEARANCE="" ;;
esac
APPEARANCE=$(printf '%s' "$APPEARANCE" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
APPEARANCE_PATH=""
case "$APPEARANCE" in
  无*|none*|None*|N/A*|不涉及*) APPEARANCE=none ;;
  待批*|待定*|pending*) APPEARANCE=pending ;;
  '') echo "✗ 任务书缺少外观声明：写一行「外观：无」「外观：待批」或「外观：有 <设计稿路径>」"
      echo "  （没有这一行，外观任务只要删掉锁块就能过闸——所以它跟引用表一样必填）"
      bump 3; APPEARANCE=none ;;
  有*)
      # 「有」后面只许写路径：路径必须真实存在，且与锁块 design: 是同一份。
      # 只把它当布尔开关的话，写成「外观：有 wrong.html」也能过闸，这一行就白写了。
      APPEARANCE_PATH=${APPEARANCE#有}
      APPEARANCE_PATH=$(printf '%s' "$APPEARANCE_PATH" \
        | sed -E 's/<!--.*$//; s/^[[:space:]]+//; s/[[:space:]]+$//; s/^[`*]+//; s/[`*]+$//')
      case "$APPEARANCE_PATH" in
        ''|*'<'*) echo "✗ 「外观：有」后面必须写真实路径：外观：有 .docs/design/<slug>/mock.html"
                  bump 3; APPEARANCE=none ;;
        *[[:space:]]*) echo "✗ 外观声明里只写路径，不要加说明或括号：$APPEARANCE_PATH"
                       bump 3; APPEARANCE=none ;;
        *) APPEARANCE=yes ;;
      esac ;;
  批准件*) echo "✗ 「外观：批准件 …」不是合法写法：写「外观：有 <设计稿路径>」"
           echo "  （只认 无 / 待批 / 有 <路径> 三种；变体写法一律拒绝）"
           bump 3; APPEARANCE=none ;;
  *)  echo "✗ 外观声明只认三种写法：「外观：无」「外观：待批」「外观：有 <路径>」，读到的是：$APPEARANCE"
      bump 3; APPEARANCE=none ;;
esac

if [ "$APPEARANCE" = pending ] && [ -n "$BRIEF_BLOCK" ]; then
  fail2 "写了「外观：待批」却又给了设计锁块——要么还没批（留待批），要么已批（改成「外观：有 <路径>」）"
fi

# 外观：有 时，--design-lock 不能靠“忘记传”绕过：默认用设计稿旁边的 DESIGN.lock
if [ "$APPEARANCE" = yes ] && [ -z "${LOCK:-}" ]; then
  _bd=$(lock_field "$BRIEF_BLOCK" design)
  if [ -n "$_bd" ]; then
    _bd=$(resolve_path "$_bd" "$(dirname "$BRIEF")")
    [ -f "$(dirname "$_bd")/DESIGN.lock" ] && LOCK="$(dirname "$_bd")/DESIGN.lock"
  fi
  if [ -z "${LOCK:-}" ]; then
    echo "✗ 写了「外观：有」但没有 DESIGN.lock：它必须和设计稿放在一起，或用 --design-lock 指定"
    echo "  （没有 lock 就只剩任务书自说自话，三方比对少一方）"
    bump 2; LOCK_MISSING=1
  fi
fi

need_lock=0
[ "$APPEARANCE" = yes ] && need_lock=1
{ [ -n "${DESIGN:-}" ] || [ -n "${LOCK:-}" ]; } && need_lock=1
[ -n "$BRIEF_BLOCK" ] && need_lock=1

if [ "$need_lock" -eq 1 ]; then
  if [ -z "$BRIEF_BLOCK" ]; then
    fail2 "任务书写了外观但里面没有设计锁块（应是一段以 design:/sha256: 开头的代码块）"
  else

  fail_before=$FAIL
  REQUIRED="design sha256 viewport approved_at approved_by approved_quote"
  OPTIONAL="dpr theme font fixture coverage delegated_quote"
  LOCK_BLOCK=""
  if [ -n "${LOCK:-}" ]; then
    [ -f "$LOCK" ] || fail2 "--design-lock 指向的文件不存在：$LOCK"
    [ -f "$LOCK" ] && { LOCK_BLOCK=$(extract_lock_block "$LOCK"); [ -n "$LOCK_BLOCK" ] || LOCK_BLOCK=$(extract_loose_block "$LOCK"); }
  fi

  missing=""
  for k in $REQUIRED; do
    v=$(lock_field "$BRIEF_BLOCK" "$k")
    [ -n "$v" ] || v=$(lock_field "$LOCK_BLOCK" "$k")
    [ -n "$v" ] || missing="$missing $k"
  done
  [ -n "$missing" ] && fail2 "设计锁字段缺失：$missing（design/sha256/viewport/approved_at/approved_by/approved_quote 必填；approved_quote 是用户原话）"

  # 代批：批准人不是用户时，必须留下用户授权的原话（没有授权原话的代批就是 lead 自证）
  ab=$(lock_field "$BRIEF_BLOCK" approved_by)
  case "$ab" in 用户|user|User|'') ;; *)
    dq=$(lock_field "$BRIEF_BLOCK" delegated_quote)
    [ -n "$dq" ] || fail2 "approved_by 是「$ab」（代批），但没有 delegated_quote——代批必须记下用户授权原话"
  ;; esac

  # 给了 DESIGN.lock 就要求同样的必填项也在 lock 里——只在任务书里有，等于 lock 是残的
  if [ -n "$LOCK_BLOCK" ]; then
    missing_lock=""
    for k in $REQUIRED; do
      v=$(lock_field "$LOCK_BLOCK" "$k")
      [ -n "$v" ] || missing_lock="$missing_lock $k"
    done
    [ -n "$missing_lock" ] && fail2 "DESIGN.lock 字段缺失：$missing_lock"
  fi

  brief_sha=$(lock_field "$BRIEF_BLOCK" sha256 | grep -oE '[0-9a-fA-F]{64}' | head -1 | tr 'A-F' 'a-f')
  brief_design=$(lock_field "$BRIEF_BLOCK" design)

  [ -n "$brief_sha" ] || fail2 "任务书锁块里的 sha256 不是 64 位十六进制"

  # 2.0b 外观声明里的路径必须是真的，且与锁块 design: 指向同一份。
  # 只检查「有没有锁块」的话，「外观：有 wrong.html」照样过闸——声明就失去了核对价值。
  if [ "$APPEARANCE" = yes ] && [ -n "$APPEARANCE_PATH" ]; then
    ap=$(resolve_path "$APPEARANCE_PATH" "$BRIEF_DIR")
    if [ ! -f "$ap" ]; then
      fail3 "外观声明里的路径不存在：$APPEARANCE_PATH（路径后面不要写说明）"
    elif [ -n "$brief_design" ]; then
      bd=$(resolve_path "$brief_design" "$BRIEF_DIR")
      if [ -f "$bd" ] && [ "$ap" != "$bd" ]; then
        fail2 "外观声明与锁块 design 指向两份不同的文件：外观「$APPEARANCE_PATH」/ 锁块「$brief_design」"
      fi
    fi
  fi

  # 2a 任务书 ⇄ DESIGN.lock：必填 6 项 + 双方都写的可选项，全比。
  # 只比 sha/viewport/dpr/theme/font/fixture 的话，把 approved_quote 换成一句好听的话、
  # 把 approved_at 改成去年，仍然「✓ 设计锁一致」——等于用户的签字可以被替换。
  if [ -n "$LOCK_BLOCK" ]; then
    lock_sha=$(lock_field "$LOCK_BLOCK" sha256 | grep -oE '[0-9a-fA-F]{64}' | head -1 | tr 'A-F' 'a-f')
    if [ -z "$lock_sha" ]; then
      fail2 "DESIGN.lock 里没有可用的 sha256"
    elif [ "$lock_sha" != "$brief_sha" ]; then
      fail2 "任务书与 DESIGN.lock 的 sha256 不一致：任务书 ${brief_sha:0:12}… / lock ${lock_sha:0:12}…（改一处、留一处，就是想绕过重批）"
    fi
    for k in $REQUIRED $OPTIONAL; do
      a=$(lock_field "$BRIEF_BLOCK" "$k"); b=$(lock_field "$LOCK_BLOCK" "$k")
      [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ] && fail2 "$k 两处不一致：任务书「$a」/ lock「$b」"
    done
    ld_lock=$(lock_field "$LOCK_BLOCK" design)
    if [ -n "$ld_lock" ] && [ -n "$brief_design" ]; then
      pa=$(resolve_path "$brief_design" "$(dirname "$BRIEF")")
      pb=$(resolve_path "$ld_lock" "$(dirname "${LOCK:-.}")")
      [ "$pa" != "$pb" ] && fail2 "design 指向两份不同的文件：任务书「$brief_design」/ lock「$ld_lock」"
    fi
  fi

  # 2b 实际文件：--design 优先；否则 lock 的 design:；再否则任务书的 design:
  target="${DESIGN:-}"
  if [ -z "$target" ] && [ -n "$LOCK_BLOCK" ]; then
    ld=$(lock_field "$LOCK_BLOCK" design)
    [ -n "$ld" ] && target=$(resolve_path "$ld" "$(dirname "${LOCK:-.}")")
  fi
  if [ -z "$target" ] && [ -n "$brief_design" ]; then
    target=$(resolve_path "$brief_design" "$(dirname "$BRIEF")")
  fi

  if [ -z "$target" ]; then
    fail2 "任务书与 DESIGN.lock 都没有 design: 路径，无法重算实际文件"
  elif [ ! -f "$target" ]; then
    fail2 "设计稿文件不存在：$target"
  else
    actual=$(sha256_of "$target" | cut -d' ' -f1 | tr 'A-F' 'a-f')
    if [ "$actual" != "$brief_sha" ]; then
      fail2 "设计稿已变：记 ${brief_sha:0:12}… / 实 ${actual:0:12}…（唯一处理：回 🔒 请用户重新批准，§5 记「重批」；改 hash 让它变绿 = P0）"
    elif [ "$QUIET" -eq 0 ] && [ "$FAIL" -eq "$fail_before" ] && [ "${LOCK_MISSING:-0}" -eq 0 ]; then
      echo "✓ 设计锁一致：${actual:0:12}…（任务书 = DESIGN.lock = 实际文件）"
    fi
  fi
  fi
fi

if [ "$APPEARANCE" = pending ] && [ "$FAIL" -eq 0 ] && [ "$QUIET" -eq 0 ]; then
  echo "⚠ 外观：待批——规划可以报，但写第一行代码前必须让用户看样张，改成「外观：有 <路径>」并补 DESIGN.lock"
fi

# ---------------------------------------------------------------
# 3) 引用目标
# ---------------------------------------------------------------
if [ "$VERIFY_REFS" -eq 1 ]; then
  bad=0
  # 扩展名白名单：overlay 优先，其次环境变量，最后内置大表
  if [ -z "${REF_EXTS:-}" ]; then
    for _ov in "${REPO_ROOT:-}/.docs/subagent-overlay.md" "${MAIN_ROOT:-}/.docs/subagent-overlay.md"; do
      [ -n "$_ov" ] || continue
      [ -f "$_ov" ] || continue
      _line=$(grep -m1 -E '^[[:space:]]*ref_exts[[:space:]]*[:：]' "$_ov" 2>/dev/null || true)
      [ -n "$_line" ] || continue
      REF_EXTS=$(printf '%s' "$_line" | sed -E 's/^[^:：]*[:：][[:space:]]*//' | tr ',' ' ')
      break
    done
  fi
  [ -n "${REF_EXTS:-}" ] || REF_EXTS="$DEFAULT_REF_EXTS"
  _ext_re=""
  for _e in $REF_EXTS; do
    case "$_e" in .*) _e=${_e#.} ;; esac
    [ -n "$_ext_re" ] && _ext_re="$_ext_re|"
    _ext_re="$_ext_re$_e"
  done

  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    f="${ref%:*}"; ln="${ref##*:}"
    f=$(resolve_path "$f" "$(dirname "$BRIEF")")
    [ -f "$f" ] || { echo "✗ 引用指向不存在的文件：$f"; bad=$((bad+1)); continue; }
    n=$(awk 'END{print NR}' "$f")
    if [ "$ln" -lt 1 ] || [ "$ln" -gt "$n" ]; then
      echo "✗ 行号越界：$ref（该文件 $n 行）"; bad=$((bad+1))
    fi
  done <<REFS
$(grep -oE "[A-Za-z0-9_./-]+\.($_ext_re):[0-9]+" "$BRIEF" | sort -u || true)
REFS

  # 只取正文里的 § 引用：文档自己的小节标题（## §1 任务书与规划）不是对设计稿的引用
  DESIGN_MD=""
  case "${DESIGN:-}" in
    *.md|*.markdown) DESIGN_MD=$(resolve_path "$DESIGN" "$(dirname "$BRIEF")") ;;
  esac
  while IFS= read -r sec; do
    [ -n "$sec" ] || continue
    [ -n "$DESIGN_MD" ] || continue
    grep -Eq "^#+[[:space:]]*${sec}([^0-9.]|$)" "$DESIGN_MD" || { echo "✗ 设计稿里没有第 ${sec} 节"; bad=$((bad+1)); }
  done <<SECS
$(grep -vE '^[[:space:]]*#' "$BRIEF" | grep -oE '§[0-9]+(\.[0-9]+)*' | tr -d '§' | sort -u || true)
SECS

  [ "$bad" -eq 0 ] && [ "$QUIET" -eq 0 ] && echo "✓ 引用目标都存在"
  [ "$bad" -gt 0 ] && bump 3
fi

[ "$FAIL" -ne 0 ] && { echo; echo "结论：不合格（exit $FAIL）。修完再派活。"; }
exit "$FAIL"
