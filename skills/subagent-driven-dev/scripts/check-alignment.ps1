<#
.SYNOPSIS
  check-alignment.ps1 — 任务书「引用完整性」与「设计锁一致性」校验（fail-closed）

.DESCRIPTION
  与 check-alignment.sh 等价：参数、退出码、输出含义一致（PowerShell 5.1+ / pwsh 7+）。

  设计锁的判定是三方一致：任务书锁块 ⇄ DESIGN.lock ⇄ 实际文件。
  只比其中两方等于没比：换掉图、改一行任务书 hash，就能骗过「只比两方」的脚本。

  用法：
    pwsh -NoProfile -File check-alignment.ps1 <任务文档.md> [-Design <设计稿>] [-DesignLock <DESIGN.lock>] [-VerifyRefs] [-Quiet]

  退出码（多个错误取最严重者）：
    0 通过   1 需求区不合格   2 设计锁不合格   3 结构/用法错误、外观写法不合法、引用指向不存在

  必填：任务书里要有一行「外观：无」「外观：待批」或「外观：有 <设计稿路径>」——
        「有」后面只写路径，路径必须存在，且与锁块 design: 指向同一份文件。
#>

$ErrorActionPreference = 'Stop'
$script:FAIL = 0
$NL = [char]10
$FENCE = ([string][char]96) * 3

function Bump([int]$n) { if ($n -gt $script:FAIL) { $script:FAIL = $n } }
function Fail2([string]$m) { Write-Output "✗ $m"; Bump 2 }
function Fail3([string]$m) { Write-Output "✗ $m"; Bump 3 }
function Die([string]$m) { [Console]::Error.WriteLine("✗ $m"); exit 3 }

function Show-Usage {
  Write-Output @"
用法：
  check-alignment.ps1 <任务文档.md> [-Design <设计稿>] [-DesignLock <DESIGN.lock>] [-VerifyRefs] [-Quiet]
  也接受 POSIX 写法：--design / --design-lock / --verify-refs / -q / --quiet

退出码（多个错误取最严重者）：
  0 通过   1 需求区不合格   2 设计锁不合格   3 结构/用法错误、外观写法不合法、引用指向不存在
"@
}

# ---------------------------------------------------------------
# 参数
# ---------------------------------------------------------------
$BRIEF = ''; $DESIGN = ''; $LOCK = ''; $VERIFY_REFS = $false; $QUIET = $false
$argv = @($args)
$i = 0
while ($i -lt $argv.Count) {
  $a = [string]$argv[$i]
  if ($a -eq '-h' -or $a -eq '--help' -or $a -eq '-?') { Show-Usage; exit 0 }
  elseif ($a -eq '--design' -or $a -eq '-Design') {
    if ($i + 1 -ge $argv.Count -or ([string]$argv[$i + 1]).StartsWith('-')) { Die "--design 需要一个路径（不能以 - 开头）" }
    $DESIGN = [string]$argv[$i + 1]; $i += 2
  }
  elseif ($a -eq '--design-lock' -or $a -eq '-DesignLock') {
    if ($i + 1 -ge $argv.Count -or ([string]$argv[$i + 1]).StartsWith('-')) { Die "--design-lock 需要一个路径" }
    $LOCK = [string]$argv[$i + 1]; $i += 2
  }
  elseif ($a -eq '--verify-refs' -or $a -eq '-VerifyRefs') { $VERIFY_REFS = $true; $i += 1 }
  elseif ($a -eq '-q' -or $a -eq '--quiet' -or $a -eq '-Quiet') { $QUIET = $true; $i += 1 }
  elseif ($a.StartsWith('-')) { Die "未知参数：$a" }
  else {
    if ($BRIEF -ne '') { Die "只能校验一个任务书" }
    $BRIEF = $a; $i += 1
  }
}

if ($BRIEF -eq '') { Die "用法：check-alignment.ps1 <任务文档.md> [-Design <路径>] [-DesignLock <DESIGN.lock>] [-VerifyRefs]" }

function Resolve-Abs([string]$p) {
  if ([IO.Path]::IsPathRooted($p)) { return [IO.Path]::GetFullPath($p) }
  return [IO.Path]::GetFullPath((Join-Path (Get-Location).Path $p))
}
if (-not (Test-Path -LiteralPath $BRIEF -PathType Leaf)) { Die "任务书不存在：$BRIEF" }

# ---------------------------------------------------------------
# 根解析：任务书所在树 > 主仓根（git common dir 的上一级）
# ---------------------------------------------------------------
$BRIEF = Resolve-Abs $BRIEF
$BRIEF_DIR = Split-Path -Parent $BRIEF
$REPO_ROOT = ''
$MAIN_ROOT = ''
try {
  $out = (& git -C $BRIEF_DIR rev-parse --show-toplevel 2>$null)
  if ($LASTEXITCODE -eq 0 -and $out) { $REPO_ROOT = ([string]$out).Trim() }
} catch { }
try {
  $gc = (& git -C $BRIEF_DIR rev-parse --git-common-dir 2>$null)
  if ($LASTEXITCODE -eq 0 -and $gc) {
    $gc = ([string]$gc).Trim()
    if (-not [IO.Path]::IsPathRooted($gc)) { $gc = [IO.Path]::GetFullPath((Join-Path $BRIEF_DIR $gc)) }
    $MAIN_ROOT = Split-Path -Parent $gc
    if ($MAIN_ROOT -eq $REPO_ROOT) { $MAIN_ROOT = '' }
  }
} catch { }

function Resolve-Path2([string]$p, [string]$base) {
  if ([IO.Path]::IsPathRooted($p)) { return $p }
  if ($REPO_ROOT -ne '') {
    $c = Join-Path $REPO_ROOT $p
    if (Test-Path -LiteralPath $c -PathType Leaf) { return $c }
  }
  if (Test-Path -LiteralPath $p -PathType Leaf) { return [IO.Path]::GetFullPath($p) }
  if ($MAIN_ROOT -ne '') {
    $c = Join-Path $MAIN_ROOT $p
    if (Test-Path -LiteralPath $c -PathType Leaf) { return $c }
  }
  if ($base -ne '') {
    $c = Join-Path $base $p
    if (Test-Path -LiteralPath $c -PathType Leaf) { return $c }
  }
  return $p
}

function Get-Lines([string]$path) { return @(Get-Content -LiteralPath $path) }

# ---------------------------------------------------------------
# 0) 锁块提取：优先 fenced code block；否则从 design: 起到空行
# ---------------------------------------------------------------
function Get-FencedBlock($lines) {
  $inb = $false; $buf = @(); $hasd = $false; $hass = $false
  $fenceRe = '^\s*' + [regex]::Escape($FENCE)
  foreach ($l in $lines) {
    if ($l -match $fenceRe) {
      if ($inb) {
        if ($hasd -and $hass) { return (($buf -join $NL) + $NL) }
        $buf = @(); $hasd = $false; $hass = $false; $inb = $false
        continue
      }
      $buf = @(); $hasd = $false; $hass = $false; $inb = $true
      continue
    }
    if ($inb) {
      $buf += $l
      if ($l -match '^\s*design\s*[:：]') { $hasd = $true }
      if ($l -match '^\s*sha256\s*[:：]') { $hass = $true }
    }
  }
  if ($inb -and $hasd -and $hass) { return (($buf -join $NL) + $NL) }
  return ''
}

function Get-LooseBlock($lines) {
  $started = $false; $buf = @()
  foreach ($l in $lines) {
    if (-not $started -and $l -match '^\s*design\s*[:：]') { $started = $true }
    if ($started) {
      if ($l -match '^\s*$') { break }
      $buf += $l
    }
  }
  return ($buf -join $NL)
}

function Get-LockBlock([string]$path) {
  $lines = Get-Lines $path
  $b = Get-FencedBlock $lines
  if ($b -ne '') { return $b }
  return (Get-LooseBlock $lines)
}

function Get-LockField([string]$block, [string]$key) {
  if ($block -eq '') { return '' }
  foreach ($l in ($block -split $NL)) {
    if ($l -match ('^\s*' + [regex]::Escape($key) + '\s*[:：]')) {
      $v = $l -replace '^[^:：]*[:：]\s*', ''
      return $v.TrimEnd()
    }
  }
  return ''
}

# ---------------------------------------------------------------
# 0b) 完成判据：验收链的源头
# ---------------------------------------------------------------
$hasAcceptance = $false
foreach ($l in (Get-Lines $BRIEF)) {
  if ($l -match '^\s*完成判据\s*[:：]\s*[^\s<]') { $hasAcceptance = $true; break }
}
if (-not $hasAcceptance) {
  Write-Output "✗ 缺少「完成判据：…」——用户怎么判断这件事做完了。它是验收指标的源头，不能由 lead 或 owner 代填。"
  Bump 1
}

# ---------------------------------------------------------------
# 1) 需求区
# ---------------------------------------------------------------
$lines = Get-Lines $BRIEF
$secs = @()
for ($k = 0; $k -lt $lines.Count; $k++) {
  $l = $lines[$k]
  if ($l -notmatch '^##(#(#)?)?\s') { continue }
  $t = $l -replace '^#+\s*', ''
  $t = $t -replace '^[0-9]+(\.[0-9]+)*[.)]?\s*', ''
  if ($t -match '^(需求|要求|requirements?)(\s|[（(]|$)') { $secs += ($k + 1) }
}

if ($secs.Count -eq 0) {
  Write-Output "✗ 找不到需求小节（标题须为「## 需求」「### 1.1 需求」「## 2. 要求」「## Requirements」，可带括号后缀）"
  Write-Output "  不接受把全文列表当需求，也不接受「背景与要求来源」这类夹带标题。"
  Bump 3
}
elseif ($secs.Count -gt 1) {
  Write-Output ("✗ 有 {0} 个需求小节（第 {1} 行）。只追加的文档最容易在这里分叉——请合并成一个。" -f $secs.Count, ($secs -join ' '))
  Bump 3
}
else {
  $start = $secs[0]
  $body = @()
  for ($j = $start; $j -lt $lines.Count; $j++) {
    if ($lines[$j] -match '^#{1,4}\s') { break }
    $body += $lines[$j]
  }

  $total = 0; $untraced = 0; $suggest = 0; $placeholder = 0; $report = ''
  foreach ($line in $body) {
    if ($line -eq '') { continue }
    if ($line -match '^#') { continue }
    if ($line.StartsWith('|')) {
      if ($line -match '^\|[-: |]+\|?\s*$') { continue }
      if ($line -match '^\|[^|]*([要条]求|来源|条目|序号|requirement)') { continue }
    }
    if ($line -notmatch '^\s*([-*+]\s|[0-9]+[.)]\s|\|)') { continue }
    $total++
    if ($line -match '<[^<>]{1,60}>') { $placeholder++; $report += ("  第 {0} 条占位符未替换：{1}" -f $total, $line) + $NL }
    if ($line -notmatch '\[→') { $untraced++; $report += ("  第 {0} 条无来源：{1}" -f $total, $line) + $NL; continue }
    if ($line -notmatch '\[→\s*(设计稿|用户原话|建议·待批)') { $untraced++; $report += ("  第 {0} 条来源不合规（只认 设计稿/用户原话/建议·待批）：{1}" -f $total, $line) + $NL }
    if ($line -match '建议·待批') { $suggest++; $report += ("  第 {0} 条把「建议·待批」混进了需求：{1}" -f $total, $line) + $NL }
  }

  if ($total -eq 0) {
    Write-Output "✗ 需求小节里没有条目（段落式需求无法校验）。请改成一行一条的列表或表格。"
    Bump 1
  }
  elseif ($untraced -gt 0 -or $suggest -gt 0 -or $placeholder -gt 0) {
    Write-Output ("✗ 需求区不合格：{0} 条，{1} 条无来源，{2} 条建议混入，{3} 条占位符未替换" -f $total, $untraced, $suggest, $placeholder)
    Write-Output $report.TrimEnd()
    Bump 1
  }
  elseif (-not $QUIET) {
    Write-Output ("✓ 引用完整：{0} 条要求全部可追溯" -f $total)
  }
}

# ---------------------------------------------------------------
# 2) 设计锁：任务书 ⇄ DESIGN.lock ⇄ 实际文件
# ---------------------------------------------------------------
$BRIEF_BLOCK = Get-LockBlock $BRIEF

# 2.0 外观声明（必填）
$appearanceLine = ''
foreach ($l in $lines) {
  if ($l -match '^[\s>*|+-]*外观[：:]') { $appearanceLine = $l; break }
}
$APPEARANCE = ''
if ($appearanceLine -match '外观：') { $APPEARANCE = $appearanceLine -replace '^.*?外观：', '' }
elseif ($appearanceLine -match '外观:') { $APPEARANCE = $appearanceLine -replace '^.*?外观:', '' }
$APPEARANCE = $APPEARANCE.Trim()

$state = ''
$APPEARANCE_PATH = ''
if ($APPEARANCE -match '^(无|none|None|N/A|不涉及)') { $state = 'none' }
elseif ($APPEARANCE -match '^(待批|待定|pending)') { $state = 'pending' }
elseif ($APPEARANCE -eq '') {
  Write-Output "✗ 任务书缺少外观声明：写一行「外观：无」「外观：待批」或「外观：有 <设计稿路径>」"
  Write-Output "  （没有这一行，外观任务只要删掉锁块就能过闸——所以它跟引用表一样必填）"
  Bump 3; $state = 'none'
}
elseif ($APPEARANCE -match '^有') {
  $p = $APPEARANCE -replace '^有', ''
  $p = $p -replace '<!--.*$', ''
  $p = $p.Trim()
  $p = $p.Trim([char]96, [char]42)
  if ($p -eq '' -or $p.Contains('<')) {
    Write-Output "✗ 「外观：有」后面必须写真实路径：外观：有 .docs/design/<slug>/mock.html"
    Bump 3; $state = 'none'
  }
  elseif ($p -match '\s') {
    Write-Output "✗ 外观声明里只写路径，不要加说明或括号：$p"
    Bump 3; $state = 'none'
  }
  else { $state = 'yes'; $APPEARANCE_PATH = $p }
}
elseif ($APPEARANCE -match '^批准件') {
  Write-Output "✗ 「外观：批准件 …」不是合法写法：写「外观：有 <设计稿路径>」"
  Write-Output "  （只认 无 / 待批 / 有 <路径> 三种；变体写法一律拒绝）"
  Bump 3; $state = 'none'
}
else {
  Write-Output "✗ 外观声明只认三种写法：「外观：无」「外观：待批」「外观：有 <路径>」，读到的是：$APPEARANCE"
  Bump 3; $state = 'none'
}

if ($state -eq 'pending' -and $BRIEF_BLOCK -ne '') {
  Fail2 "写了「外观：待批」却又给了设计锁块——要么还没批（留待批），要么已批（改成「外观：有 <路径>」）"
}

$LOCK_MISSING = $false
if ($state -eq 'yes' -and $LOCK -eq '') {
  $bd = Get-LockField $BRIEF_BLOCK 'design'
  if ($bd -ne '') {
    $bdPath = Resolve-Path2 $bd $BRIEF_DIR
    $cand = Join-Path (Split-Path -Parent $bdPath) 'DESIGN.lock'
    if (Test-Path -LiteralPath $cand -PathType Leaf) { $LOCK = $cand }
  }
  if ($LOCK -eq '') {
    Write-Output "✗ 写了「外观：有」但没有 DESIGN.lock：它必须和设计稿放在一起，或用 --design-lock 指定"
    Write-Output "  （没有 lock 就只剩任务书自说自话，三方比对少一方）"
    Bump 2; $LOCK_MISSING = $true
  }
}

$needLock = $false
if ($state -eq 'yes') { $needLock = $true }
if ($DESIGN -ne '' -or $LOCK -ne '') { $needLock = $true }
if ($BRIEF_BLOCK -ne '') { $needLock = $true }

if ($needLock) {
  if ($BRIEF_BLOCK -eq '') {
    Fail2 "任务书写了外观但里面没有设计锁块（应是一段以 design:/sha256: 开头的代码块）"
  }
  else {
    $failBefore = $script:FAIL
    $REQUIRED = @('design', 'sha256', 'viewport', 'approved_at', 'approved_by', 'approved_quote')
    $OPTIONAL = @('dpr', 'theme', 'font', 'fixture', 'coverage', 'delegated_quote')
    $LOCK_BLOCK = ''
    if ($LOCK -ne '') {
      if (-not (Test-Path -LiteralPath $LOCK -PathType Leaf)) {
        Fail2 "--design-lock 指向的文件不存在：$LOCK"
      }
      else { $LOCK_BLOCK = Get-LockBlock $LOCK }
    }

    $missing = @()
    foreach ($k in $REQUIRED) {
      $v = Get-LockField $BRIEF_BLOCK $k
      if ($v -eq '') { $v = Get-LockField $LOCK_BLOCK $k }
      if ($v -eq '') { $missing += $k }
    }
    if ($missing.Count -gt 0) {
      Fail2 ("设计锁字段缺失：{0}（design/sha256/viewport/approved_at/approved_by/approved_quote 必填；approved_quote 是用户原话）" -f ($missing -join ' '))
    }

    $ab = Get-LockField $BRIEF_BLOCK 'approved_by'
    if ($ab -ne '' -and $ab -notmatch '^(用户|user|User)$') {
      $dq = Get-LockField $BRIEF_BLOCK 'delegated_quote'
      if ($dq -eq '') { Fail2 "approved_by 是「$ab」（代批），但没有 delegated_quote——代批必须记下用户授权原话" }
    }

    if ($LOCK_BLOCK -ne '') {
      $missingLock = @()
      foreach ($k in $REQUIRED) {
        if ((Get-LockField $LOCK_BLOCK $k) -eq '') { $missingLock += $k }
      }
      if ($missingLock.Count -gt 0) {
        Fail2 ("DESIGN.lock 字段缺失：{0}" -f ($missingLock -join ' '))
      }
    }

    $briefSha = ''
    $shaRaw = Get-LockField $BRIEF_BLOCK 'sha256'
    $m = [regex]::Match($shaRaw, '[0-9a-fA-F]{64}')
    if ($m.Success) { $briefSha = $m.Value.ToLower() }
    $briefDesign = Get-LockField $BRIEF_BLOCK 'design'
    if ($briefSha -eq '') { Fail2 "任务书锁块里的 sha256 不是 64 位十六进制" }

    if ($state -eq 'yes' -and $APPEARANCE_PATH -ne '') {
      $ap = Resolve-Path2 $APPEARANCE_PATH $BRIEF_DIR
      if (-not (Test-Path -LiteralPath $ap -PathType Leaf)) {
        Fail3 "外观声明里的路径不存在：$APPEARANCE_PATH（路径后面不要写说明）"
      }
      elseif ($briefDesign -ne '') {
        $bd2 = Resolve-Path2 $briefDesign $BRIEF_DIR
        if ((Test-Path -LiteralPath $bd2 -PathType Leaf) -and ($ap -ne $bd2)) {
          Fail2 "外观声明与锁块 design 指向两份不同的文件：外观「$APPEARANCE_PATH」/ 锁块「$briefDesign」"
        }
      }
    }

    if ($LOCK_BLOCK -ne '') {
      $lockShaRaw = Get-LockField $LOCK_BLOCK 'sha256'
      $ml = [regex]::Match($lockShaRaw, '[0-9a-fA-F]{64}')
      $lockSha = ''
      if ($ml.Success) { $lockSha = $ml.Value.ToLower() }
      if ($lockSha -eq '') {
        Fail2 "DESIGN.lock 里没有可用的 sha256"
      }
      elseif ($lockSha -ne $briefSha) {
        Fail2 ("任务书与 DESIGN.lock 的 sha256 不一致：任务书 {0}… / lock {1}…（改一处、留一处，就是想绕过重批）" -f $briefSha.Substring(0, [Math]::Min(12, $briefSha.Length)), $lockSha.Substring(0, [Math]::Min(12, $lockSha.Length)))
      }
      foreach ($k in ($REQUIRED + $OPTIONAL)) {
        $a = Get-LockField $BRIEF_BLOCK $k
        $b = Get-LockField $LOCK_BLOCK $k
        if ($a -ne '' -and $b -ne '' -and $a -ne $b) { Fail2 ("{0} 两处不一致：任务书「{1}」/ lock「{2}」" -f $k, $a, $b) }
      }
      $ldLock = Get-LockField $LOCK_BLOCK 'design'
      if ($ldLock -ne '' -and $briefDesign -ne '') {
        $baseLock = Split-Path -Parent $LOCK
        $pa = Resolve-Path2 $briefDesign $BRIEF_DIR
        $pb = Resolve-Path2 $ldLock $baseLock
        if ($pa -ne $pb) { Fail2 "design 指向两份不同的文件：任务书「$briefDesign」/ lock「$ldLock」" }
      }
    }

    $target = ''
    if ($DESIGN -ne '') { $target = Resolve-Path2 $DESIGN (Get-Location).Path }
    if ($target -eq '' -and $LOCK_BLOCK -ne '') {
      $ld = Get-LockField $LOCK_BLOCK 'design'
      if ($ld -ne '') { $target = Resolve-Path2 $ld (Split-Path -Parent $LOCK) }
    }
    if ($target -eq '' -and $briefDesign -ne '') {
      $target = Resolve-Path2 $briefDesign $BRIEF_DIR
    }

    if ($target -eq '') {
      Fail2 "任务书与 DESIGN.lock 都没有 design: 路径，无法重算实际文件"
    }
    elseif (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
      Fail2 "设计稿文件不存在：$target"
    }
    else {
      $actual = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLower()
      if ($actual -ne $briefSha) {
        Fail2 ("设计稿已变：记 {0}… / 实 {1}…（唯一处理：回 🔒 请用户重新批准，§5 记「重批」；改 hash 让它变绿 = P0）" -f $briefSha.Substring(0, [Math]::Min(12, $briefSha.Length)), $actual.Substring(0, [Math]::Min(12, $actual.Length)))
      }
      elseif (-not $QUIET -and $script:FAIL -eq $failBefore -and -not $LOCK_MISSING) {
        Write-Output ("✓ 设计锁一致：{0}…（任务书 = DESIGN.lock = 实际文件）" -f $actual.Substring(0, [Math]::Min(12, $actual.Length)))
      }
    }
  }
}

if ($state -eq 'pending' -and $script:FAIL -eq 0 -and -not $QUIET) {
  Write-Output "⚠ 外观：待批——规划可以报，但写第一行代码前必须让用户看样张，改成「外观：有 <路径>」并补 DESIGN.lock"
}

# ---------------------------------------------------------------
# 3) 引用目标
# ---------------------------------------------------------------
if ($VERIFY_REFS) {
  $bad = 0
  $DEFAULT_REF_EXTS = 'ts tsx js jsx mjs cjs md markdown json py rs go java kt kts cs c h cpp hpp cc rb php swift m mm scss css html htm vue svelte astro yml yaml toml ini sh ps1 ps sql tex ex exs lua dart zig'
  $refExts = [string]$env:REF_EXTS
  if ($refExts -eq '') {
    $ovs = @()
    if ($REPO_ROOT -ne '') { $ovs += (Join-Path $REPO_ROOT '.docs/subagent-overlay.md') }
    if ($MAIN_ROOT -ne '') { $ovs += (Join-Path $MAIN_ROOT '.docs/subagent-overlay.md') }
    foreach ($ov in $ovs) {
      if (-not (Test-Path -LiteralPath $ov -PathType Leaf)) { continue }
      $line = ''
      foreach ($l in (Get-Lines $ov)) {
        if ($l -match '^\s*ref_exts\s*[:：]') { $line = $l; break }
      }
      if ($line -eq '') { continue }
      $refExts = ($line -replace '^[^:：]*[:：]\s*', '') -replace ',', ' '
      break
    }
  }
  if ($refExts -eq '') { $refExts = $DEFAULT_REF_EXTS }

  $extList = @()
  foreach ($e in ($refExts -split '\s+')) {
    $x = $e.Trim()
    if ($x -eq '') { continue }
    $extList += ($x -replace '^\.', '')
  }
  $extRe = [string]::Join('|', $extList)

  $briefText = Get-Content -Raw -LiteralPath $BRIEF
  $refs = @([regex]::Matches($briefText, "[A-Za-z0-9_./-]+\.($extRe):[0-9]+") | ForEach-Object { $_.Value } | Sort-Object -Unique)
  foreach ($ref in $refs) {
    $idx = $ref.LastIndexOf(':')
    $rf = $ref.Substring(0, $idx)
    $ln = [int]$ref.Substring($idx + 1)
    $fp = Resolve-Path2 $rf $BRIEF_DIR
    if (-not (Test-Path -LiteralPath $fp -PathType Leaf)) {
      Write-Output "✗ 引用指向不存在的文件：$rf"
      $bad++
      continue
    }
    $n = (@(Get-Content -LiteralPath $fp)).Count
    if ($ln -lt 1 -or $ln -gt $n) {
      Write-Output "✗ 行号越界：$ref（该文件 $n 行）"
      $bad++
    }
  }

  if ($DESIGN -match '\.(md|markdown)$') {
    $dpath = Resolve-Path2 $DESIGN (Get-Location).Path
    if (Test-Path -LiteralPath $dpath -PathType Leaf) {
      $dText = Get-Content -Raw -LiteralPath $dpath
      $secRefs = @()
      foreach ($line in $lines) {
        if ($line -match '^\s*#') { continue }
        foreach ($mm in [regex]::Matches($line, '§[0-9]+(\.[0-9]+)*')) { $secRefs += ($mm.Value -replace '§', '') }
      }
      foreach ($sec in ($secRefs | Sort-Object -Unique)) {
        if ($dText -notmatch ("(?m)^#+\s*" + [regex]::Escape($sec) + "([^0-9.]|$)")) {
          Write-Output "✗ 设计稿里没有第 $sec 节"
          $bad++
        }
      }
    }
  }

  if ($bad -eq 0 -and -not $QUIET) { Write-Output "✓ 引用目标都存在" }
  if ($bad -gt 0) { Bump 3 }
}

if ($script:FAIL -ne 0) {
  Write-Output ""
  Write-Output ("结论：不合格（exit {0}）。修完再派活。" -f $script:FAIL)
}
exit $script:FAIL
