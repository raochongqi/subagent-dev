# 运行环境契约：正文只写能力名

## 为什么有这一页

技能正文里**不出现任何具体项目的命令**。需要跑命令的地方，写的是能力名：

> 🅰 「用 **<worktree 工具>** 建一支 worktree」而不是「跑 `tools/wt.mjs create`」
> 🅱 「diff 区间是 **<主干分支>**..HEAD」而不是「`main..HEAD`」

能力名到实际命令的映射，由项目 overlay（`references/project-overlay.md` 复制进项目后填）提供。
overlay 没写，用本页的缺省值。**缺省值也不成立时，写「本项目未定义」，不许自己发明一个看着像的命令。**

好处只有一个，但值全部：同一份技能能落在 React 前端、Python 后端、Go 服务、没有浏览器 CLI 的环境上，
而引用表、设计锁、审查分级这些真正的规则一个字都不用改。

## 一、能力清单

| 能力名 | 正文里用它做什么 | overlay 字段 | 缺省（overlay 没写时） |
|---|---|---|---|
| **<主干分支>** | 合并目标、`merge-base`、合并前非文本检查 | `trunk:` | 依次探测：`git symbolic-ref --short refs/remotes/origin/HEAD` → `main` → `master` → 当前分支；探不到就问用户 |
| **<worktree 工具>** | 建 / 列 / 删 worktree 与分支 | `worktree_create_sh:` / `worktree_create_ps1:`（分平台）/ `worktree_create:`（共用）/ `worktree_list:` / `worktree_remove:` | 全是原生 git：`git worktree add -b task/<slug> <仓库父目录>/<仓库名>_wt/<slug> <base>`、`git worktree list --porcelain`、`git worktree remove <目录>` + `git branch -d` |
| **<门禁命令>** | 单测、类型、层依赖、其它 | `gate_test:` `gate_types:` `gate_layers:` `gate_extra:` | **无**。项目没定义就在任务书里写「本项目无此门禁」，不许假装跑过 |
| **<截图手段>** | 一次调用拍完多状态、落盘只回路径 | `screenshot:` | 宿主有浏览器工具就用它；没有就走「文字规格 + 未在浏览器验证」这条合法退路（见 `visual-design.md` §八） |
| **<消息工具>** | 审核者把判定发回 owner、修复轮两边互相唤醒 | 不用配（宿主能力） | 宿主自带的子代理发消息能力（如 `send_message`）；没有就退回「最终回答本身就是那段摘要」，不许自己编一个命令 |
| **<审核者标识>** | 合并提交的 `Review:` | 不用配 | 审核者的会话 id；宿主不给 id 就用 `<审核者名字>@<ISO 时间>`，并在 §3 标题里写全 |
| **<状态文档>** | G5 收尾更新一条状态 | `status_doc:` | 无。写「本项目无状态文档」，不要新建一个只有一处引用的文件 |
| **<引用扩展名白名单>** | `check-alignment --verify-refs` 认哪些 `file:line` | `ref_exts:` | 见 §三 |
| **过程产物目录** | 截图、日志、变体 | **固定** `.dsh-tmp/<slug>/`，不可配置 | — |
| **留存根** | 任务文档、设计稿、调查 | **固定** `.docs/`，不可配置 | — |

`.dsh-tmp` 与 `.docs` 是这套流程的地基：一个放「随 worktree 消失的」，一个放「要跟着分支合并的」。
把它们的名字做成可配置项，只会在每个项目里多长出一套不兼容的目录习惯。

**占位符规则（两个脚本都遵守）**：overlay 里一行等于「没填」，当且仅当它的值**以 `<` 开头**，
或者是 `无` / `none` / `N/A` / `未定义`。真实命令里可以带 `<slug>`、`<dir>` 这类参数位，不算没填。

### worktree 建在哪（固定，不做成配置项）

```
<仓库父目录>/<仓库名>_wt/<slug>        # 例：仓库 /x/app ⇒ /x/app_wt/<slug>
```

- **每个仓库一个专属根**，不共用 `wt/`：共用根时两个仓库的同名 `<slug>` 会撞到同一个目录。
- **不建在仓库内部**：tsc / eslint / 递归 glob 默认不读 `.git/info/exclude`，会把 worktree 扫进去，
  出现重复文件、重复索引、莫名其妙的「同名模块」报错。
- **位置可预测**：给出仓库路径就能推出 worktree 路径，不用翻 `git worktree list` 猜，也不用问上一个 agent。
- 覆盖只在宿主环境不允许时用（脚本的 `WORKTREE_BASE`，或 overlay 的 `worktree_create_*`）；
  覆盖过就在 §0 或 §5 记一行「worktree 根：<path>，因为 <原因>」。
- 机械判断：`git worktree list` 里除主仓外的路径**必须全在这个根下面**。

## 二、两个固定目录：缺了就建

进场第一步（包括手工进 worktree、不跑脚本的情况），先确认这两处存在，缺就建：

| 目的 | POSIX | PowerShell |
|---|---|---|
| 留存 | `mkdir -p .docs/tasks .docs/design/<slug> .docs/investigations` | `New-Item -ItemType Directory -Force .docs/tasks,.docs/design/<slug>,.docs/investigations` |
| 过程产物 | `mkdir -p .dsh-tmp/<slug>/evidence .dsh-tmp/<slug>/variants` | `New-Item -ItemType Directory -Force .dsh-tmp/<slug>/evidence,.dsh-tmp/<slug>/variants` |

**`.dsh-tmp/` 必须被 git 忽略。** 两个建档脚本会把它写进 `.git/info/exclude`（本地文件，不产生提交，
worktree 共享同一份 common dir，所以写一次就够）。判断标准只有一条：

```
git status --porcelain            # 建了目录、还没放东西时应当为空
```

出现了 `.dsh-tmp/` ⇒ 没被忽略，先补 exclude 再干活。漏了这一步的后果不是「多几个文件」，
是截图和日志混进合并提交，触发 G5 的非文本检查，让一支本来能合的分支被打回。

## 三、脚本有两份等价实现

| 用途 | POSIX（bash 3.2+ / awk / sed / git） | Windows（PowerShell 5.1+ / pwsh 7+） |
|---|---|---|
| 建档 | `scripts/new-task.sh` | `scripts/new-task.ps1` |
| 闸门 | `scripts/check-alignment.sh` | `scripts/check-alignment.ps1` |

- 两份的**参数、退出码、输出含义完全一致**；正文里写 `scripts/new-task.sh` 的地方，Windows 上读作 `.ps1`。
  两份共用同一批 fixtures 做过差分测试（16 个用例，退出码与输出逐字相同）。
- Windows 调用：`pwsh -NoProfile -File scripts/check-alignment.ps1 <任务文档> --verify-refs`。
- 都不改 PATH、不装依赖、不联网。
- 闸门脚本**只读不写**：它不会替你建目录、不会改文档。目录按 §二 由人或建档脚本建。
- **脚本必须是 LF 换行**。Windows 上编辑器或 `core.autocrlf` 把它存成 CRLF 后，bash 会报
  `syntax error near unexpected token $'{\r'`——这个技能的第一版就是这么坏的。项目里加一行更省事：

  ```
  # .gitattributes
  *.sh text eol=lf
  ```

## 四、overlay 从哪里读

按顺序找，找到第一份就用：

1. `<worktree>/.docs/subagent-overlay.md`
2. `<主仓根>/.docs/subagent-overlay.md`（worktree 里还没有 `.docs` 时）
3. 都没有 ⇒ 全用本页缺省值；在 §1 或 §5 记一行「按技能缺省执行（无 overlay）」，让下一个人知道你用的是哪一版参数。

## 五、常见平台等价命令（写命令时的对照表）

| 用途 | POSIX | PowerShell |
|---|---|---|
| 建目录 | `mkdir -p X` | `New-Item -ItemType Directory -Force X` |
| 文件是否存在 | `[ -f X ]` | `Test-Path -PathType Leaf X` |
| sha256 | `sha256sum X` / macOS `shasum -a 256 X` | `(Get-FileHash X -Algorithm SHA256).Hash.ToLower()` |
| 行数 | `awk 'END{print NR}' X` | `(Get-Content X).Count` |
| 文本搜索 | `grep -n PAT X` | `Select-String -Path X -Pattern PAT` |
| 列进程 | `ps -eo pid,ppid,args \| grep PAT` | `Get-CimInstance Win32_Process \| Where-Object CommandLine -match PAT` |
| 退出码 | `echo $?` | `$LASTEXITCODE` |

技能正文里不写这些命令，只在「必须给出具体命令才说得清」的地方成对给（例如 §二 的建目录）。

## 六、怎么证明这层没有被架空

一句机械检查，改完技能跑一次：

```
grep -rnE 'tools/wt\.mjs|merge-base main|diff --[a-z]+ main' SKILL.md references/ templates/
grep -rnE 'browser_(run_code_unsafe|snapshot|find)' SKILL.md references/ templates/
```

**命中只能是本页与 `references/examples/`**（那两处是说明书和示例，不是规范）。
命中在别处，说明正文又被某个项目的命令绑住了——这正是这份技能上一版无法通用的原因。
