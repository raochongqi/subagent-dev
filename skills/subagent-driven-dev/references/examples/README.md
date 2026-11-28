# 示例区（非规范）

这里的文件是**某个真实项目留下的写法示例**，用来解释正文里的判据怎么落地。
它们**不是规则**：

- 项目不是 React / 不是 vitest / 不是 TS，正文的判据照样成立，只是命令换成项目自己的。
- 示例与正文冲突时，**以正文为准**（`references/` 下的说明页与 `SKILL.md`）。
- 新增示例的条件：能补足一个正文说不透的落地细节。不要在这里攒「以前怎么做」的考古层。

| 文件 | 讲什么 | 对应的正文 |
|---|---|---|
| `web-frontend-react.md` | 目录分层、hook 判据、层级检查命令、vitest 的预算参数 | `references/modules.md`、`references/testing.md` |
| `screenshot-recipes.md` | 三种截图手段的具体调用（浏览器 MCP / playwright 脚本 / 无浏览器） | `references/visual-design.md` §四 |
