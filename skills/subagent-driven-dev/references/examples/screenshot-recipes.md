# 示例：三种截图手段

> 正文（`visual-design.md` §四）只要求能力：**一次调用把 N 个状态拍完、落盘、只回路径与关键数字**。
> 下面三种是落地写法，按环境挑一种。**任何一处的具体 API 名都可能不存在于你的宿主**，以宿主文档为准。

## 共同硬约束（三种手段都要满足）

1. **一次调用跑完**：设场景 → 逐状态截图 → 返回一段 JSON（每张图路径、尺寸、关键 computed style）。
2. **图落盘**，不让图片回传进对话；人只读那段 JSON。
3. **同一视口 / DPR / 主题 / 数据**，与 `DESIGN.lock` 完全一致。
4. **等字体**（Web）：截图前等 `document.fonts.ready`，否则字号字重全错。
5. **不拼图**：不做并排图、对比页、拖拽对比条。

## A. 宿主自带浏览器 MCP（以 chrome-devtools MCP 为例）

```
1) navigate_page   → 打开实现（一次，之后复用同一个页面）
2) evaluate_script → 设场景 + 读 computed style（返回 JSON）
3) take_screenshot → filePath 落盘，每个状态一张
4) 一次性把上面三步串在一个脚本里，人只看最后返回的 JSON
```

- 定位元素用 `evaluate_script` 里的 `querySelector`，**不要用无障碍树快照**（动辄上万 token，外观判断用不上）。
- 换了宿主，工具名不同（`browser_*`、`playwright_*` 各不相同），**只搬约束，不搬名字**。

## B. playwright 脚本（Node，无 MCP 时）

```js
import { chromium } from "playwright";
const b = await chromium.launch();
const ctx = await b.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
const p = await ctx.newPage();
await p.goto(url);
await p.evaluate(() => document.fonts.ready);
const states = [["default", null], ["hover", ".row:hover"], ["empty", "() => fillEmpty()"]];
const out = [];
for (const [name, setup] of states) {
  if (setup) await p.evaluate(setup);
  const path = `evidence/after-${name}.png`;
  await p.screenshot({ path });
  out.push({ name, path, box: await p.evaluate(sel => { const e = document.querySelector(sel); const r = e.getBoundingClientRect(); return { w: r.width, h: r.height }; }, ".target") });
}
console.log(JSON.stringify(out, null, 2));
await b.close();
```

一次性输出 `[{name, path, box}]`，owner 读这段 JSON 就够，不需要看图。

## C. 没有浏览器 / 无法看图

- 写「未在浏览器验证 + 原因」（`writer.md`「可以不截图」），由用户裁定是否够。
- 或者请用户自己打开页面看一眼，回一句原话。
- **不许假装截过图**，也不许拿代码里的 `borderRadius: 6` 当渲染结果。

## 反例（这几种都算把浏览器当调试器）

| 现象 | 真因 | 改法 |
|---|---|---|
| 一张一张拍、拍一张看一张 | 用截图代替判断 | 一次拍完，结论交给看图助手 |
| 用无障碍树快照找元素 | 快照便宜不了，还看不懂外观 | `querySelector` 或宿主的选择器工具 |
| 每个状态重开一个页面 | 冷启动 + 字体未加载 | 一次 navigate，之后复用 |
| 一轮外观调用浏览器 > 3 次 | 在拿浏览器当调试器 | 停下来写脚本 |
