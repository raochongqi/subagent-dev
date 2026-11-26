#!/usr/bin/env bash
# new-task.sh — 建 worktree → 建任务文档骨架 → 打印下一步
#
# 顺序很重要：**先建 worktree，成功后才落文档**。反过来的话，分支已存在或
# base 无效时会在仓库里留下一份永远对不上的骨架，重跑还会说「已存在，不覆盖」。
#
# 用法：
#   new-task.sh <slug> [--base <git-ref>] [--data]
#
# 约定：
#   slug        ^[a-z0-9]+(-[a-z0-9]+)*$，同时是分支 task/<slug>
#   任务文档    <worktree>/.docs/tasks/<slug>.md（§0 = parent 贴的用户原话；§1 = owner 写的任务书；主仓不另写）
#   设计稿      .docs/design/<slug>/（批准后写 DESIGN.lock）
#   过程产物    <worktree>/.dsh-tmp/<slug>/（截图/日志/图片变体；.docs 只放留存件）
#   worktree    <repo 的兄弟目录>/wt/<slug>，可用 WORKTREE_BASE 覆盖

set -eu

usage() {
  cat <<'USAGE'
用法：
  new-task.sh <slug> [--base <git-ref>] [--data]

  slug        ^[a-z0-9]+(-[a-z0-9]+)*$，同时是分支 task/<slug>
  任务文档    <worktree>/.docs/tasks/<slug>.md（§0 = parent 贴的用户原话；§1 = owner 写的任务书；主仓不另写）
  设计稿      .docs/design/<slug>/（批准后写 DESIGN.lock）
  过程产物    <worktree>/.dsh-tmp/<slug>/（截图/日志/图片变体）
  worktree    <仓库的兄弟目录>/wt/<slug>，可用 WORKTREE_BASE 覆盖
  --data      把主仓 data/ 软链进 worktree（要跑依赖数据的测试时用）
USAGE
}

SLUG=""; BASE="HEAD"; DATA=0
while [ $# -gt 0 ]; do
  case "$1" in
    --base) [ $# -ge 2 ] || { echo "✗ --base 需要一个 git ref（如 main、HEAD~2）" >&2; exit 2; }
            [ "${2#-}" = "$2" ] || { echo "✗ --base 的值不能以 - 开头：$2" >&2; exit 2; }
            BASE="$2"; shift 2 ;;
    --data) DATA=1; shift ;;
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
WORKTREE_BASE="${WORKTREE_BASE:-$(dirname "$ROOT")/wt}"
WT_PATH="$WORKTREE_BASE/$SLUG"
BRANCH="task/$SLUG"

echo "▸ 仓库：$ROOT"
echo "▸ slug：$SLUG（base $BASE）"

# ---------- 1) worktree 先建 ----------
# 实际路径以 git 为准：tools/wt.mjs 可能用 WT_ROOT 之类的环境变量决定位置，
# 我们自己算的 $WT_PATH 只是期望值，写进文档前必须核对。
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
elif [ -f "$ROOT/tools/wt.mjs" ]; then
  echo "▸ 用项目自带工具建 worktree"
  DATA_ARG=""; [ "$DATA" -eq 1 ] && DATA_ARG="--data"
  node "$ROOT/tools/wt.mjs" create "$SLUG" --from "$BASE" $DATA_ARG || {
    echo "✗ tools/wt.mjs create 失败；不改用 git worktree，避免两套目录布局并存" >&2; exit 1; }
else
  mkdir -p "$WORKTREE_BASE"
  git worktree add -b "$BRANCH" "$WT_PATH" "$BASE"
fi

WT_PATH=$(find_worktree_for_branch || true)
[ -n "$WT_PATH" ] || { echo "✗ 建完之后在 git worktree list 里找不到 $BRANCH（实际路径与预期不同），不写文档" >&2; exit 1; }
[ -d "$WT_PATH" ] || { echo "✗ worktree 路径不存在：$WT_PATH" >&2; exit 1; }
echo "✓ worktree：$WT_PATH"
# 过程产物（截图/日志/图片变体）落 worktree 的 .dsh-tmp：被 .gitignore 忽略，随 worktree 删除
mkdir -p "$WT_PATH/.dsh-tmp/$SLUG/evidence"
echo "✓ 过程产物目录：$WT_PATH/.dsh-tmp/$SLUG/（截图、并排图、日志放这里）"

# ---------- 2) 文档与目录（worktree 成功后才做） ----------
# 任务文档与文本设计稿都建在 worktree 里：它们随分支合并进主干，主仓不需要单独一份
mkdir -p "$WT_PATH/.docs/tasks" "$WT_PATH/.docs/design/$SLUG"
DOC="$WT_PATH/.docs/tasks/$SLUG.md"

if [ -f "$DOC" ]; then
  echo "· 任务文档已存在，不覆盖：$DOC"
elif [ -f "$TEMPLATE" ]; then
  sed -e "s|<slug>|$SLUG|g" -e "s|<worktree>|$WT_PATH|g" "$TEMPLATE" > "$DOC"
  echo "✓ 任务文档：$DOC（worktree 内，合并后出现在主仓）"
else
  printf '# 任务文档：%s\n\n状态：进行中\n分支：`%s`\nworktree：`%s`\n' "$SLUG" "$BRANCH" "$WT_PATH" > "$DOC"
  echo "✓ 任务文档：$DOC（模板缺失，写了最小骨架）"
fi

# ---------- 3) 下一步 ----------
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
       git -C $WT_PATH add .docs/tasks/$SLUG.md
       git -C $WT_PATH commit -m "docs($SLUG): 建档"
  3. parent：派 owner——说「你是本任务的 owner」+ $SKILL_DIR/SKILL.md 路径 + 任务文档 + worktree（不给摘要）
  4. owner：自己读 SKILL.md 走路线 → 调研 → 定级 → 写 §1（需求带 [→ 来源]、外观行、计划）
  5. owner：跑闸自检（有外观再加 --design / --design-lock）
       $SKILL_DIR/scripts/check-alignment.sh $DOC${DESIGN_ARGS:+ $DESIGN_ARGS} --verify-refs
     exit 0 才许报「规划完毕」
  6. 用户批准后才写代码（T1 免规划批准，外观批准不免）

提醒：
  · $DESIGN_NOTE
  · 设计稿批准后写 DESIGN.lock（10 必填字段 + 可选 coverage，见 references/contracts.md）
  · parent 不读源码、不写需求、不定级；任务书是 owner 的 §1
  · 依赖只在主仓装；worktree 里只跑只读命令
  · 结束要清 worktree 与分支，清理前先列一次确认
EOF
