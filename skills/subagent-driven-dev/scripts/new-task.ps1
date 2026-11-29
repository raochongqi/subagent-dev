<#
.SYNOPSIS
  new-task.ps1 — 准备一个任务：worktree → 目录 → 任务文档骨架 → 打印下一步

.DESCRIPTION
  与 new-task.sh 等价：参数、退出码、输出含义一致（PowerShell 5.1+ / pwsh 7+）。

  顺序很重要：**先建 worktree，成功后才落文档**。反过来的话，分支已存在或
  base 无效时会在仓库里留下一份永远对不上的骨架，重跑还会说「已存在，不覆盖」。

  用法：
    pwsh -NoProfile -File new-task.ps1 <slug> [-Base <git-ref>] [-Overlay <overlay 路径>]

  约定（缺省见 references/environment.md；项目可在 overlay 里覆盖）：
    slug        ^[a-z0-9]+(-[a-z0-9]+)*$，同时是分支 task/<slug>
    任务文档    <worktree>/.docs/tasks/<slug>.md
    设计稿      .docs/design/<slug>/（批准后写 DESIGN.lock）
    过程产物    <worktree>/.dsh-tmp/<slug>/（固定名，写进 .git/info/exclude）
    worktree    固定 <仓库父目录>/<仓库名>_wt/<slug>（例：/x/app → /x/app_wt/<slug>），
                可用 WORKTREE_BASE 覆盖；覆盖了要在 §0 或 §5 记一行原因；
                项目自带封装工具就写在 overlay 的 worktree_create_ps1: 里
#>

$ErrorActionPreference = 'Stop'
$NL = [char]10
$BT = [char]96

function Show-Usage {
  Write-Output @"
用法：
  new-task.ps1 <slug> [-Base <git-ref>] [-Overlay <overlay 路径>]

  slug        ^[a-z0-9]+(-[a-z0-9]+)*$，同时是分支 task/<slug>
  任务文档    <worktree>/.docs/tasks/<slug>.md（§0 = parent 贴的用户原话；§1 = owner 写的任务书）
  设计稿      .docs/design/<slug>/（批准后写 DESIGN.lock）
  过程产物    <worktree>/.dsh-tmp/<slug>/（固定名；脚本会写进 .git/info/exclude）
  worktree    <仓库父目录>/<仓库名>_wt/<slug>（例：/x/app → /x/app_wt/<slug>）；
              overlay 的 worktree_create_ps1: / worktree_create: 优先；WORKTREE_BASE 可覆盖
  -Overlay    指定 overlay 文件（默认 <仓库根>/.docs/subagent-overlay.md，缺了就建）

需要把主仓的大目录（数据/fixture）带进 worktree 时：写进 overlay 的 worktree_create_ps1:，
或建完之后自己软链——不默认假设仓库里有个 data/。
"@
}

function Fail2([string]$m) { [Console]::Error.WriteLine("✗ $m"); exit 2 }
function Fail1([string]$m) { [Console]::Error.WriteLine("✗ $m"); exit 1 }

$SLUG = ''; $BASE = 'HEAD'; $OVERLAY_ARG = ''
$argv = @($args)
$i = 0
while ($i -lt $argv.Count) {
  $a = [string]$argv[$i]
  if ($a -eq '--base' -or $a -eq '-Base') {
    if ($i + 1 -ge $argv.Count) { Fail2 "--base 需要一个 git ref（如 main、HEAD~2）" }
    $v = [string]$argv[$i + 1]
    if ($v.StartsWith('-')) { Fail2 "--base 的值不能以 - 开头：$v" }
    $BASE = $v; $i += 2
  }
  elseif ($a -eq '--overlay' -or $a -eq '-Overlay') {
    if ($i + 1 -ge $argv.Count) { Fail2 "--overlay 需要一个路径" }
    $OVERLAY_ARG = [string]$argv[$i + 1]; $i += 2
  }
  elseif ($a -eq '-h' -or $a -eq '--help' -or $a -eq '-?') { Show-Usage; exit 0 }
  elseif ($a.StartsWith('-')) { Fail2 "未知参数：$a" }
  else {
    if ($SLUG -ne '') { Fail2 "只能建一个任务" }
    $SLUG = $a; $i += 1
  }
}

if ($SLUG -eq '') { Show-Usage; exit 2 }
if ($SLUG -notmatch '^[a-z0-9]+(-[a-z0-9]+)*$') {
  Fail2 "slug 只许小写字母/数字，中间用单个连字符连接，不以连字符开头或结尾：$SLUG"
}

$ROOT = ''
try {
  $out = (& git rev-parse --show-toplevel 2>$null)
  if ($LASTEXITCODE -eq 0 -and $out) { $ROOT = ([string]$out).Trim() }
} catch { }
if ($ROOT -eq '') { Fail2 "当前目录不在 git 仓库里" }
Set-Location -LiteralPath $ROOT

& git rev-parse --verify --quiet "$BASE^{commit}" > $null 2>&1
if ($LASTEXITCODE -ne 0) { Fail2 "base 不存在：$BASE" }

$SKILL_DIR = Split-Path -Parent $PSScriptRoot
$TEMPLATE = Join-Path $SKILL_DIR 'templates/task-doc.md'
# 固定布局：<仓库父目录>/<仓库名>_wt/<slug>。不共用 wt/（会撞车），不建在仓库内（会被 tsc/eslint 扫进去）
$repoName = Split-Path -Leaf $ROOT
$wtBaseDefault = Join-Path (Split-Path -Parent $ROOT) ($repoName + '_wt')
$WORKTREE_BASE = [string]$env:WORKTREE_BASE
if ($WORKTREE_BASE -eq '') { $WORKTREE_BASE = $wtBaseDefault }
$WT_PATH = Join-Path $WORKTREE_BASE $SLUG
$BRANCH = "task/$SLUG"

Write-Output "▸ 仓库：$ROOT"
Write-Output "▸ slug：$SLUG（base $BASE）"

# ---------- 0) overlay：缺了就建（能力名 → 本项目命令的唯一落点） ----------
$OVERLAY = $OVERLAY_ARG
if ($OVERLAY -eq '') { $OVERLAY = Join-Path $ROOT '.docs/subagent-overlay.md' }
if (-not (Test-Path -LiteralPath $OVERLAY -PathType Leaf)) {
  $tplOverlay = Join-Path $SKILL_DIR 'references/project-overlay.md'
  New-Item -ItemType Directory -Force (Join-Path $ROOT '.docs') | Out-Null
  if (Test-Path -LiteralPath $tplOverlay -PathType Leaf) {
    $txt = [IO.File]::ReadAllText($tplOverlay)
    [IO.File]::WriteAllText($OVERLAY, $txt, (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "✓ overlay 已按技能模板创建：$OVERLAY"
    Write-Output "  · 把 <占位符> 换成项目实际命令；不填的项按 references/environment.md 的缺省值执行"
    Write-Output "  · 提交它到主干，之后每个 worktree 都会自带一份；不提交也能用（技能回退读主仓这份）"
  }
}

function Get-OverlayField([string]$path, [string]$key) {
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return '' }
  foreach ($l in @(Get-Content -LiteralPath $path)) {
    if ($l -match ("^\s*" + [regex]::Escape($key) + "\s*[:：]")) {
      $v = (($l -replace '^[^:：]*[:：]\s*', '') -replace '\s+$', '')
      # 只把「以 < 开头」的当成模板占位符：真实命令里也会带 <slug> 这类参数位
      if ($v -eq '' -or $v.StartsWith('<')) { return '' }
      if ($v -eq '无' -or $v -eq 'none' -or $v -eq 'None' -or $v -eq 'N/A' -or $v -eq '未定义') { return '' }
      return $v
    }
  }
  return ''
}

$WTCreate = Get-OverlayField $OVERLAY 'worktree_create_ps1'
if ($WTCreate -eq '') { $WTCreate = Get-OverlayField $OVERLAY 'worktree_create' }

function Find-WorktreeForBranch([string]$branch) {
  $lines = @(& git worktree list --porcelain)
  $cur = ''
  foreach ($l in $lines) {
    if ($l -match '^worktree (.+)') { $cur = $Matches[1] }
    elseif ($l -match '^branch (.+)') { if ($Matches[1] -eq "refs/heads/$branch") { return $cur } }
  }
  return ''
}

# ---------- 1) worktree 先建 ----------
$EXISTING = Find-WorktreeForBranch $BRANCH
if ($EXISTING -ne '') {
  Write-Output "· worktree 已存在：$EXISTING"
}
else {
  & git rev-parse --verify --quiet $BRANCH > $null 2>&1
  $branchExists = ($LASTEXITCODE -eq 0)
  if ($branchExists) {
    Fail1 "分支 $BRANCH 已存在（但没有对应 worktree）。换 slug，或先清理分支。"
  }
  elseif ($WTCreate -ne '') {
    Write-Output "▸ 用 overlay 指定的 worktree 工具建"
    $cmd = $WTCreate.Replace('<slug>', $SLUG).Replace('<base>', $BASE).Replace('<dir>', $WT_PATH)
    try {
      Invoke-Expression $cmd | Out-Host
      if ($LASTEXITCODE -ne 0) { throw "exit $LASTEXITCODE" }
    }
    catch {
      Fail1 ("overlay 的 worktree_create_ps1 失败：{0}{1}  不改用 git worktree 兜底——两套目录布局并存比建不出来更难查" -f $cmd, $NL)
    }
  }
  else {
    New-Item -ItemType Directory -Force $WORKTREE_BASE | Out-Null
    & git worktree add -b $BRANCH $WT_PATH $BASE
    if ($LASTEXITCODE -ne 0) { Fail1 "git worktree add 失败" }
  }
}

$WT_PATH = Find-WorktreeForBranch $BRANCH
if ($WT_PATH -eq '') { Fail1 "建完之后在 git worktree list 里找不到 $BRANCH（实际路径与预期不同），不写文档" }
if (-not (Test-Path -LiteralPath $WT_PATH)) { Fail1 "worktree 路径不存在：$WT_PATH" }
Write-Output "✓ worktree：$WT_PATH"

# ---------- 2) 两个固定目录（缺了就建）+ 忽略规则 ----------
New-Item -ItemType Directory -Force (Join-Path $WT_PATH ".docs/tasks"), (Join-Path $WT_PATH ".docs/design/$SLUG"), (Join-Path $WT_PATH ".docs/investigations") | Out-Null
New-Item -ItemType Directory -Force (Join-Path $WT_PATH ".dsh-tmp/$SLUG/evidence"), (Join-Path $WT_PATH ".dsh-tmp/$SLUG/variants") | Out-Null
Write-Output "✓ 目录：.docs/{tasks,design/$SLUG,investigations}、.dsh-tmp/$SLUG/{evidence,variants}"

$gitCommon = (& git -C $WT_PATH rev-parse --git-common-dir 2>$null)
$gitCommon = ([string]$gitCommon).Trim()
if ($gitCommon -eq '') { $gitCommon = '.git' }
if (-not [IO.Path]::IsPathRooted($gitCommon)) { $gitCommon = [IO.Path]::GetFullPath((Join-Path $WT_PATH $gitCommon)) }
$exclude = Join-Path (Join-Path $gitCommon 'info') 'exclude'
New-Item -ItemType Directory -Force (Split-Path -Parent $exclude) | Out-Null
$exLines = @()
if (Test-Path -LiteralPath $exclude) { $exLines = @(Get-Content -LiteralPath $exclude) }
if ($exLines -notcontains '.dsh-tmp/') {
  $all = ($exLines + '.dsh-tmp/') -join $NL
  [IO.File]::WriteAllText($exclude, $all + $NL, (New-Object System.Text.UTF8Encoding($false)))
}
Write-Output "✓ .dsh-tmp/ 已写进 $exclude（本地文件，不产生提交）"

# ---------- 3) 文档（worktree 成功后才做） ----------
$DOC = Join-Path $WT_PATH ".docs/tasks/$SLUG.md"
if (Test-Path -LiteralPath $DOC -PathType Leaf) {
  Write-Output "· 任务文档已存在，不覆盖：$DOC"
}
elseif (Test-Path -LiteralPath $TEMPLATE -PathType Leaf) {
  $docText = [IO.File]::ReadAllText($TEMPLATE)
  $docText = $docText.Replace('<slug>', $SLUG).Replace('<worktree>', $WT_PATH)
  [IO.File]::WriteAllText($DOC, $docText, (New-Object System.Text.UTF8Encoding($false)))
  Write-Output "✓ 任务文档：$DOC（worktree 内，合并后出现在主仓）"
}
else {
  $skel = "# 任务文档：$SLUG" + $NL + $NL + "状态：进行中" + $NL + "分支：" + $BT + $BRANCH + $BT + $NL + "worktree：" + $BT + $WT_PATH + $BT + $NL + $NL + "## §0 原始材料" + $NL + $NL + "## §1 任务书与规划" + $NL
  [IO.File]::WriteAllText($DOC, $skel, (New-Object System.Text.UTF8Encoding($false)))
  Write-Output "✓ 任务文档：$DOC（模板缺失，写了最小骨架）"
}

# ---------- 4) 下一步 ----------
$lockWt = Join-Path $WT_PATH ".docs/design/$SLUG/DESIGN.lock"
if (Test-Path -LiteralPath $lockWt -PathType Leaf) {
  $designArgs = "-DesignLock " + [char]34 + $lockWt + [char]34
  $designNote = "已发现 DESIGN.lock，闸门会做三方比对（任务书 ⇄ lock ⇄ 实际文件）。任务书写「外观：有 <设计稿路径>」"
}
else {
  $designArgs = ''
  $designNote = "还没有 DESIGN.lock：无外观写「外观：无」；要改外观先写「外观：待批」，用户看过样张后改成「有 <路径>」并补 DESIGN.lock"
}
$gate = Join-Path $SKILL_DIR 'scripts/check-alignment.ps1'

Write-Output ''
Write-Output "下一步（按顺序，别跳）："
Write-Output "  1. parent：把用户原话逐字贴进 $DOC 的 §0（带时间；没说就写「任务：$SLUG」）。不写需求、不写方案——那是 owner 的 §1"
Write-Output "  2. parent：在 task 分支提交建档（只提交这一份；文档在 worktree 里，主仓不另写）："
Write-Output "       git -C $WT_PATH add .docs/tasks/$SLUG.md .docs/subagent-overlay.md"
Write-Output ("       git -C $WT_PATH commit -m " + [char]34 + "docs($SLUG): 建档" + [char]34)
Write-Output "     （overlay 若已经在主干里，就只提交任务文档）"
Write-Output "  3. parent：派 owner——说「你是本任务的 owner」+ $SKILL_DIR/SKILL.md 路径 + 任务文档 + worktree（不给摘要）"
Write-Output "  4. owner：自己读 SKILL.md 走路线 → 调研 → 定级 → 写 §1（需求带 [→ 来源]、外观行、计划）"
Write-Output "  5. owner：跑闸自检（有外观再加 -Design / -DesignLock）"
Write-Output ("       pwsh -NoProfile -File $gate " + [char]34 + $DOC + [char]34 + " $designArgs -VerifyRefs")
Write-Output "     exit 0 才许报「规划完毕」"
Write-Output "  6. 用户批准后才写代码（T1 免规划批准，外观批准不免）"
Write-Output ''
Write-Output "提醒："
Write-Output "  · $designNote"
Write-Output "  · 设计稿批准后写 DESIGN.lock（6 必填字段 + 可选 coverage，见 references/contracts.md）"
Write-Output "  · parent 不读源码、不写需求、不定级；任务书是 owner 的 §1"
Write-Output "  · 依赖只在主仓装；worktree 里只跑只读命令"
Write-Output "  · 结束要清 worktree 与分支，清理前先列一次确认"
