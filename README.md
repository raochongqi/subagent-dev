# subagent-driven-dev

一个面向编码代理（coding agent）的技能：用「parent 编排 + owner 编写 + 对抗式审核者」推进**会改变用户可见行为或外观**的代码任务，以及需要多文件改动、方案取舍、多步编排的开发任务。

核心是三条不可违反：

1. **引用，不许转述** —— 任务书里每条要求都要指回来源（设计稿、用户原话）。
2. **偏离由用户裁定，不留痕即违规** —— 实现中发现的更好做法必须写进「偏离建议」交用户裁定。
3. **验收必须可机械核对** —— 用户批准过的设计锁成文件（hash + 视口 + 原话），每条派生要求都能追回来源。

## 安装

```bash
# 交互式：选择要装的技能与目标 agent
npx skills add raochongqi/subagent-dev

# 非交互：装到所有检测到的 agent，仅本项目
npx skills add raochongqi/subagent-dev -s subagent-driven-dev -a '*' -y

# 全局安装（跨项目可用）
npx skills add raochongqi/subagent-dev -s subagent-driven-dev -a '*' -g -y
```

技能会被安装到 `.agents/skills/subagent-driven-dev/`（全局为 `~/.agents/skills/`），并链接到各 agent 的 skills 目录。

需要 Node.js 22.20+。更多选项见 `npx skills add --help`。

## 何时使用

适用：

- 改界面、按设计稿做、调交互；
- 需要派子代理、拆成几步、评审并合并；
- 多文件改动、有方案取舍的开发任务。

不适用（直接做即可）：解释代码、查报错、纯文档校对、单行修复。不确定时先读 `references/tiers.md`，T0/T1 会告诉你什么可以跳过。

## 目录结构

```
skills/subagent-driven-dev/
├── SKILL.md                     # 技能入口：触发条件、三条不可违反、工作流程
├── references/
│   ├── tiers.md                 # T0–T3 任务分级：哪些步骤可以跳过
│   ├── phases.md                # 阶段流程（设计锁定 → 任务书 → 实现 → 审核）
│   ├── contracts.md             # 任务书/交付/审核的契约格式
│   ├── roles/                   # parent / owner / writer / reviewer / investigator 职责
│   ├── quality.md               # 质量标准
│   ├── ux.md                    # 交互与可用性检查项
│   ├── visual-design.md         # 设计件只画改动区、截图规则、看图助手模板
│   ├── testing.md               # 测试要求
│   ├── modules.md               # 任务拆分与模块边界
│   ├── project-overlay.md       # 项目级覆盖配置
│   ├── skip-and-escalate.md     # 何时跳过、何时升级给用户
│   └── failure-modes.md         # 常见失败模式与对策
├── templates/
│   ├── task-doc.md              # 任务文档模板
│   └── review-verdict.md        # 审核结论模板
├── scripts/
│   ├── new-task.sh              # 生成任务文档
│   └── check-alignment.sh       # 校验任务书与设计稿的一致性
└── evals/evals.json             # 触发与行为评测用例
```

## 外观任务的几条约定

- **设计件只画改动区**：一个菜单、一行、一个下拉，按真实宽度和真实样式常量摆放，不复刻整页。整页复刻既贵又假，比出来的是假界面的差异。
- **不拼图**：设计件与实现截图各自打开、逐项核对，结论写成一张表。并排图、对比页不产生新信息。
- **图片只进一次性「看图助手」**：owner 拍一次图、派一个只读助手拿回 ≤10 行差异表，图片不进 owner 上下文。
- **审核者自己看**：owner 的差异表只用来查漏报，不能代替审核者分别打开两张原图。

细节见 `references/visual-design.md`。

## 更新与卸载

```bash
npx skills update subagent-driven-dev   # 更新
npx skills remove subagent-driven-dev   # 卸载
```

## License

MIT
