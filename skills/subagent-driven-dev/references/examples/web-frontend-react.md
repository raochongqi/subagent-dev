# 示例：React 前端 + vitest 项目

> 这是一个真实项目的落地写法。判据在正文，命令在这里。

## 目录分层（对应 `modules.md`「边界」）

```
packages/<name>/                  # 可独立发布的包
apps/web/src/features/<name>/     # 按功能切分
apps/web/src/app/                 # 装配层：注入能力、路由、shell
shared/                           # 词汇层：类型、常量，无业务逻辑
```

别的项目换成自己的分法（`src/<domain>/`、`internal/<pkg>/` 都行），**判据不变**：
模块内部怎么切文件，别的模块不许知道；跨模块只见接口。

## 层级检查（对应 `modules.md`「依赖方向靠门禁」）

```
gate_layers: node tools/check-layers.mjs    # 任一违规计数非 0 不许交付
```

Python 项目就是 `import-linter`，Go 项目是 `go vet` + 分层目录约定，Java 是架构测试——
**唯一的判据是「项目自带一个可执行的层级检查，违规数为 0」**，不是「必须有个 mjs 脚本」。

## hook 判据（对应 `modules.md`「何时改为 hooks」）

- hook 只做三件事：订阅（`useSyncExternalStore`）、生命周期（`useEffect`）、把 store/命令适配成组件能用的形状。
- 业务规则、IO、持久化先落进**不 import react** 的模块，再用 hook 适配。
  判据：这段逻辑能不能不挂组件直接单测。
- 组件里 ≥3 个互相依赖的 `useState/useEffect` ⇒ 抽 hook 或抽模型，不许加第 4 个。

非 React 项目里对应的是「视图层只做适配，规则在可单测的核心层」——同一条判据换个词。

## vitest 的预算参数（对应 `testing.md`）

```
gate_test: npx vitest run --reporter=dot
只跑受影响：npx vitest related <file>
```

- `testTimeout` / `hookTimeout` 默认 15 s：防死循环，**不替代**预算。
- **单例第三参数优先于配置**（`it(..., 240_000)` 会盖掉全局超时）。改预算时两处一起改：
  只改配置，那个文件照跑 500 秒；只删第三参数，它会先超时。
- 慢集靠文件名区分（`*.slow.test.*`）；靠 tag 一定会漏。
- 跑分脚本单独入口（`npm run bench`），**不挂在 `npm test` 下**。
- 门禁结尾打印：文件数、用例数、最慢的三个文件。

别的框架里对应的是：单例级超时与全局超时谁优先（pytest 的 `@pytest.mark.timeout`、
JUnit 的 `@Timeout`）、慢测试怎么打标、基准怎么和测试分开——知识点相同，参数名不同。

## 阈值（对应 `modules.md`「何时该重构」末段）

默认 600 行 / 8 文件 / +150 净行，项目可在 overlay 里覆盖。这三个数字是**申报触发线**，不是墙。
