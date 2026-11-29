#!/usr/bin/env bash
# new-task.sh — 准备一个任务：worktree → 目录 → 任务文档骨架 → 打印下一步
#
# 顺序很重要：**先建 worktree，成功后才落文档**。反过来的话，分支已存在或
# base 无效时会在仓库里留下一份永远对不上的骨架，重跑还会说「已存在，不覆盖」。
#
# 用法：
#   new-task.sh <slug> [--base <git-ref>] [--overlay <overlay 路径>]
#
# 约定（缺省见 references/environment.md；项目可在 overlay 里覆盖）：
#   slug        ^[a-z0-9]+(-[a-z0-9]+)*$，同时是分支 task/<slug>
#   任务文档    <worktree>/.docs/tasks/<slug>.md（§0 = parent 贴的用户原话；§1 = owner 写的任务书；主仓不另写）
#   设计稿      .docs/design/<slug>/（批准后写 DESIGN.lock）
#   过程产物    <worktree>/.dsh-tmp/<slug>/（截图/日志/图片变体；**固定名**，写进 .git/info/exclude）
#   worktree    固定 <仓库父目录>/<仓库名>_wt/<slug>（例：/x/app → /x/app_wt/<slug>），
#               可用 WORKTREE_BASE 覆盖；覆盖了要在 §0 或 §5 记一行原因；
#               项目自带封装工具就写在 overlay 的 worktree_create: 里
#
# Windows 用户跑 new-task.ps1，参数与输出含义相同。

set -eu

usage() {
  cat <<'USAGE'
用法：
  new-task.sh <slug> [--base <git-ref>] [--overlay <overlay 路径>]

  slug        ^[a-z0-9]+(-[a-z0-9]+)*$，同时是分支 task/<slug>
  任务文档    <worktree>/.docs/tasks/<slug>.md（§0 = parent 贴的用户原话；§1 = owner 写的任务书）
  设计稿      .docs/design/<slug>/（批准后写 DESIGN.lock）
  过程产物    <worktree>/.dsh-tmp/<slug>/（固定名；脚本会写进 .git/info/exclude）
  worktree    <仓库父目录>/<仓库名>_wt/<slug>（例：/x/app → /x/app_wt/<slug>）；
            overlay 的 worktree_create_sh: / worktree_create: 优先；WORKTREE_BASE 可覆盖
  --overlay   指定 overlay 文件（默认 <仓库根>/.docs/subagent-overlay.md，缺了就建）

需要把主仓的大目录（数据/fixture）带进 worktree 时：写进 overlay 的 worktree_create:，
或建完之后自己软链——不默认假设仓库里有个 data/。
USAGE
}

SLUG=""; BASE="HEAD"; OVERLAY_ARG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base) [ $# -ge 2 ] || { echo "✗ --base 需要一个 git ref（如 main、HEAD~2）" >&2; exit 2; }
            [ "${2#-}" = "$2" ] || { echo "✗ --base 的值不能以 - 开头：$2" >&2; exit 2; }
            BASE="$2"; shift 2 ;;
    --overlay) [ $# -ge 2 ] || { echo "✗ --overlay 需要一个路径" >&2; exit 2; }
            OVERLAY_ARG="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "未知参数：$1" >&2; exit 2 ;;
    *) [ -z "$SLUG" ] || { echo "✗ 只能建一个任务" >&2; exit 2; }; SLUG="$1"; shift ;;
  esac
done

[ -n "$SLUG" ] || { usage; exit 2; }
printf '%s' "$SLUG" | grep -Eq '^[a-z0-9]+(-[a-z0-9]+)*$' || {
  echo "✗ slug 只许小写字母/数字，中间用单个连字符连接，不以连字符开头或结尾：$SLUG" >&2; exit 2; }

ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "✗ 当前目录不在 git 仓库里" >&2; exit 2; }
cd "$ROOT"

git rev-parse --verify --quiet "$BASE^{commit}" >/dev/null || {
  echo "✗ base 不存在：$BASE" >&2; exit 2; }

SKILL_DIR=$(cd "$(dirname "$0")/.." && pwd)
TEMPLATE="$SKILL_DIR/templates/task-doc.md"
REPO_NAME=$(basename "$ROOT")
# 固定布局：<仓库父目录>/<仓库名>_wt/<slug>。不共用 wt/（会撞车），不建在仓库内（会被 tsc/eslint 扫进去）
WORKTREE_BASE="${WORKTREE_BASE:-$(dirname "$ROOT")/${REPO_NAME}_wt}"
WT_PATH="$WORKTREE_BASE/$SLUG"
BRANCH="task/$SLUG"

echo "▸ 仓库：$ROOT"
echo "▸ slug：$SLUG（base $BASE）"

# ---------- 0) overlay：缺了就建（能力名 → 本项目命令的唯一落点） ----------
OVERLAY="$OVERLAY_ARG"
if [ -z "$OVERLAY" ]; then OVERLAY="$ROOT/.docs/subagent-overlay.md"; fi
if [ ! -f "$OVERLAY" ]; then
  mkdir -p "$ROOT/.docs"
  cp "$SKILL_DIR/references/project-overlay.md" "$OVERLAY"
  echo "✓ overlay 已按技能模板创建：$OVERLAY"
  echo "  · 把 <占位符> 换成项目实际命令；不填的项按 references/environment.md 的缺省值执行"
  echo "  · 提交它到主干，之后每个 worktree 都会自带一份；不提交也能用（技能回退读主仓这份）"
fi

overlay_field() {  # $1=key —— 模板里的 <占位符> 视为「没填」
  [ -f "$OVERLAY" ] || return 0
  _v=$(grep -m1 -E "^[[:space:]]*$1[[:space:]]*[:：]" "$OVERLAY" 2>/dev/null \
    | sed -E 's/^[^:：]*[:：][[:space:]]*//' | sed -E 's/[[:space:]]+$//' || true)
  # 只把「以 < 开头」的当成模板占位符：真实命令里也会带 <slug> 这类参数位
  case "$_v" in ''|'<'*|无|none|None|N/A|未定义) return 0 ;; esac
  printf '%s' "$_v"
}
WORKTREE_CREATE=$(overlay_field worktree_create_sh)
[ -n "$WORKTREE_CREATE" ] || WORKTREE_CREATE=$(overlay_field worktree_create)

# ---------- 1) worktree 先建 ----------
find_worktree_for_branch() {
  git worktree list --porcelain | awk -v b="refs/heads/$BRANCH" '
    /^worktree /{ w=$2 }
    /^branch /{ if ($2==b) print w }
  '
}

EXISTING=$(find_worktree_for_branch || true)
if [ -n "$EXISTING" ]; then
  echo "· worktree 已存在：$EXISTING"
elif git rev-parse --verify --quiet "$BRANCH" >/dev/null; then
  echo "✗ 分支 $BRANCH 已存在（但没有对应 worktree）。换 slug，或先清理分支。" >&2; exit 1
elif [ -n "$WORKTREE_CREATE" ]; then
  echo "▸ 用 overlay 指定的 worktree 工具建"
  CMD=$WORKTREE_CREATE
  CMD=${CMD//<slug>/$SLUG}
  CMD=${CMD//<base>/$BASE}
  CMD=${CMD//<dir>/$WT_PATH}
  sh -c "$CMD" || {
    echo "✗ overlay 的 worktree_create 失败：$CMD" >&2
    echo "  不改用 git worktree 兜底——两套目录布局并存比建不出来更难查" >&2; exit 1; }
else
  mkdir -p "$WORKTREE_BASE"
  git worktree add -b "$BRANCH" "$WT_PATH" "$BASE"
fi

WT_PATH=$(find_worktree_for_branch || true)
[ -n "$WT_PATH" ] || { echo "✗ 建完之后在 git worktree list 里找不到 $BRANCH（实际路径与预期不同），不写文档" >&2; exit 1; }
[ -d "$WT_PATH" ] || { echo "✗ worktree 路径不存在：$WT_PATH" >&2; exit 1; }
echo "✓ worktree：$WT_PATH"

# ---------- 2) 两个固定目录（缺了就建）+ 忽略规则 ----------
mkdir -p "$WT_PATH/.docs/tasks" "$WT_PATH/.docs/design/$SLUG" "$WT_PATH/.docs/investigations"
mkdir -p "$WT_PATH/.dsh-tmp/$SLUG/evidence" "$WT_PATH/.dsh-tmp/$SLUG/variants"
echo "✓ 目录：.docs/{tasks,design/$SLUG,investigations}、.dsh-tmp/$SLUG/{evidence,variants}"

GIT_COMMON=$(git -C "$WT_PATH" rev-parse --git-common-dir 2>/dev/null || echo ".git")
# git 可能返回 /abs、F:/abs 或相对路径；只有相对路径才拼到 worktree 上
case "$GIT_COMMON" in
  /*) : ;;
  [A-Za-z]:/*) : ;;
  *) GIT_COMMON="$WT_PATH/$GIT_COMMON" ;;
esac
EXCLUDE="$GIT_COMMON/info/exclude"
if [ -f "$EXCLUDE" ] || mkdir -p "$GIT_COMMON/info" 2>/dev/null; then
  grep -qxF '.dsh-tmp/' "$EXCLUDE" 2>/dev/null || echo '.dsh-tmp/' >> "$EXCLUDE"
  echo "✓ .dsh-tmp/ 已写进 $EXCLUDE（本地文件，不产生提交）"
else
  echo "⚠ 没找到 .git/info/exclude，请自己把 .dsh-tmp/ 加进忽略规则" >&2
fi

# ---------- 3) 文档（worktree 成功后才做） ----------
DOC="$WT_PATH/.docs/tasks/$SLUG.md"

if [ -f "$DOC" ]; then
  echo "· 任务文档已存在，不覆盖：$DOC"
elif [ -f "$TEMPLATE" ]; then
  sed -e "s|<slug>|$SLUG|g" -e "s|<worktree>|$WT_PATH|g" "$TEMPLATE" > "$DOC"
  echo "✓ 任务文档：$DOC（worktree 内，合并后出现在主仓）"
else
  printf '# 任务文档：%s\n\n状态：进行中\n分支：`%s`\nworktree：`%s`\n\n## §0 原始材料\n\n## §1 任务书与规划\n' \
    "$SLUG" "$BRANCH" "$WT_PATH" > "$DOC"
  echo "✓ 任务文档：$DOC（模板缺失，写了最小骨架）"
fi

# ---------- 4) 下一步 ----------
LOCK_WT="$WT_PATH/.docs/design/$SLUG/DESIGN.lock"
if [ -f "$LOCK_WT" ]; then
  DESIGN_ARGS="--design-lock $LOCK_WT"
  DESIGN_NOTE="已发现 DESIGN.lock，闸门会做三方比对（任务书 ⇄ lock ⇄ 实际文件）。任务书写「外观：有 <设计稿路径>」"
else
  DESIGN_ARGS=""
  DESIGN_NOTE="还没有 DESIGN.lock：无外观写「外观：无」；要改外观先写「外观：待批」，用户看过样张后改成「有 <路径>」并补 DESIGN.lock"
fi
FILL_NOTE="把用户原话逐字贴进 $DOC 的 §0（带时间；没说就写「任务：$SLUG」）。不写需求、不写方案——那是 owner 的 §1"
cat <<EOF

下一步（按顺序，别跳）：
  1. parent：$FILL_NOTE
  2. parent：在 task 分支提交建档（只提交这一份；文档在 worktree 里，主仓不另写）：
       git -C $WT_PATH add .docs/tasks/$SLUG.md .docs/subagent-overlay.md
       git -C $WT_PATH commit -m "docs($SLUG): 建档"
     （overlay 若已经在主干里，就只提交任务文档）
  3. parent：派 owner——说「你是本任务的 owner」+ $SKILL_DIR/SKILL.md 路径 + 任务文档 + worktree（不给摘要）
  4. owner：自己读 SKILL.md 走路线 → 调研 → 定级 → 写 §1（需求带 [→ 来源]、外观行、计划）
  5. owner：跑闸自检（有外观再加 --design / --design-lock）
       $SKILL_DIR/scripts/check-alignment.sh $DOC${DESIGN_ARGS:+ $DESIGN_ARGS} --verify-refs
       （Windows：pwsh -NoProfile -File $SKILL_DIR/scripts/check-alignment.ps1 ... --verify-refs）
     exit 0 才许报「规划完毕」
  6. 用户批准后才写代码（T1 免规划批准，外观批准不免）

提醒：
  · $DESIGN_NOTE
  · 设计稿批准后写 DESIGN.lock（6 必填字段 + 可选 coverage，见 references/contracts.md）
  · parent 不读源码、不写需求、不定级；任务书是 owner 的 §1
  · 依赖只在主仓装；worktree 里只跑只读命令
  · 结束要清 worktree 与分支，清理前先列一次确认
EOF
