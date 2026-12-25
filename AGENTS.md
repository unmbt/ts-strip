# `unmbt/ts-strip` 智能体工程总纲（AGENTS.md）

> **模块标识**：`unmbt/ts-strip`（纯 MoonBit 轻量级、零外部依赖、单趟无 AST 的 TypeScript 类型擦除库，对齐 Node.js `amaro` / TypeScript `erasableSyntaxOnly` / `ts-blank-space`）  
> **支持目标**：全四目标（`native` / `js` / `wasm` / `wasm-gc`），零第三方依赖  
> **目标编译器与工具链**：MoonBit `v1.0.0-rc1+`（`moon 0.1.20261126+`），现代 `moon.mod` / `moon.pkg` DSL  
> **许可协议**：MIT（第三方依赖许可见 [`THIRD_PARTY_NOTICES.md`](./THIRD_PARTY_NOTICES.md)）  
> **文档用途**：面向 AI 编码智能体的顶层协作入口、红线约束与验收门禁。在修改任何代码前，必须先阅读本总纲与 [`docs/README.md`](./docs/README.md)，并按任务加载对应 `docs/spec/`、`docs/architecture/` 与 `docs/decisions/` 文档。

## 1. SDD 规格文档导航索引

| 文档路径 | 核心职责 | 必读时机 |
| :--- | :--- | :--- |
| [`docs/README.md`](./docs/README.md) | 文档总览、阅读顺序、状态标记与工具链基线 | 初次进入仓库或核对环境基线时 |
| [`docs/sdd.md`](./docs/sdd.md) | SDD 规约、`REQ-TS-*` 追踪规则、三条核心红线与五步交付节奏 | 规划新切片、评审边界或回写证据时 |
| [`docs/spec/requirements.md`](./docs/spec/requirements.md) | 项目硬边界、显式 Non-Goals 与全量 `REQ-TS-*` 验收追踪表 | 开工前锁边界、阶段验收后回写证据时 |
| [`docs/spec/syntax-matrix.md`](./docs/spec/syntax-matrix.md) | 整句擦除、局部擦除、结构修补、显式拒绝与纯 JS 上下文关键字对照矩阵 | 新增或修改任一 TS 语法擦除/拒绝分支前 |
| [`docs/spec/api-and-contracts.md`](./docs/spec/api-and-contracts.md) | 公开 API 契约（`StripMode`/`StripError`/`strip_utf8`/`strip`）、`Edit` 契约与行列号计算规则 | 修改公开签名、错误定位或 `emitter.mbt` 时 |
| [`docs/architecture/system-overview.md`](./docs/architecture/system-overview.md) | 单趟无 AST 流水线、源码文件职责划分与 `moon.mod`/`moon.pkg` 配置 | 搭建脚手架、拆分模块或排查架构越界时 |
| [`docs/architecture/algorithms-and-edge-cases.md`](./docs/architecture/algorithms-and-edge-cases.md) | 正则 vs 除号上下文机、模板嵌套栈、尖括号 `<` 零堆分配快照回溯、`>>` 类型拆分与 ASI/逗号修补 | 实现或调试 `lexer.mbt`/`type_skip.mbt`/`parser.mbt` 时 |
| [`docs/spec/roadmap-and-acceptance.md`](./docs/spec/roadmap-and-acceptance.md) | Phase 1 ~ Phase 4 路线图、黄金测试集导入与 Node.js/V8 校验门禁 | 推进每个 Phase 与执行阶段门禁签收时 |
| [`docs/decisions/README.md`](./docs/decisions/README.md) | 架构决策记录（ADR-001 ~ ADR-004） | 涉及架构权衡或需新增变更决策时 |

## 2. 不可变红线与 MoonBit 编码规范

| 约束维度 | 强制正确做法 | 严禁出现的错误/越界做法 |
| :--- | :--- | :--- |
| **红线 #1：行号 100% 守恒** | `EditKind::Blank` 仅将非 `\n`(`0x0A`) / 非 `\r`(`0x0D`) 字节覆写为 `0x20`；极少数结构修补用等长 `ReplaceByte` | **严禁**删除任何 `\n` 或 `\r` 字节；严禁输出长度变化导致行号错位 |
| **红线 #2：零 AST 节点分配** | Parser 在 `Bytes` 字节索引游标上推进，仅向 `Array[Edit]` 追加 `(start, end, kind)`；回溯用纯值 `Snapshot` + `edits.truncate(...)` | **严禁**构造递归语法树 AST 节点；严禁一次性把整份源码扫描为全量 `Array[Token]` |
| **红线 #3：纯 JS 逐字节守恒** | `edits.is_empty()` 直接零拷贝返回原 `Bytes`；严格保护 `type`/`interface`/`declare`/`as`/`satisfies`/`module` 等上下文关键字作为普通变量/属性名 | **严禁**误擦除合法纯 JS（如 `const type = 1`、`module.exports = {}`、`import type from "m"`、`class C { public = 1 }`） |
| **严禁静默兜底与越界 Non-Goals** | 遇到 `enum`、`const enum`、非 `declare` `namespace`/`module`、`constructor(public x: T)`、`import x = require(...)`、`export =`、旧版实验性装饰器必须立即 `raise UnsupportedSyntax(message~, offset~, line~, col~)` | **严禁**静默跳过不支持语法产出损坏 JS；严禁自行实现类型检查、SourceMap、运行时降级转译或未立项的 JSX/TSX |
| **关键算法防翻车** | `Lexer` 的 `regex_allowed` 由 `Parser` 显式驱动（`as`/`satisfies`/`!` 后置 `false`）；用 `template_brace_stack` 追踪模板嵌套；`type_skip` 内遇 `>` 恒按单字节切分不合并 `>>`/`>>>` | 严禁把 `(x as number) / 2` 或 `x! / 2` 的 `/` 误判为正则起始；严禁在 `type_skip` 里误吃 `Array<Array<T>>` 的 `>>` |
| **MoonBit v1.0.0-rc1+ 规范** | 使用 `moon.mod`（`source = "src"`）与 `moon.pkg`；顶层项以 `///|` 分隔；使用 `pub(all) suberror StripError` 与 `raise StripError` 现代传播语法；按需在报错慢路径计算 `(line, col)` | 严禁新建废弃的 `moon.mod.json`/`moon.pkg.json`；严禁使用已废弃的 `fn!()` / `?` 错误后缀；严禁引入任何外部第三方依赖 |

## 3. AI Vibe Coding 协同执行纪律

1. **强制小步闭环**：严格按 Phase 1 → Phase 4 串行推进；每个 Phase 内按单文件 / 单语法族拆分提交，每完成一个小特性必须立刻执行 `moon check` + `moon test --target native`，**禁止**一次性生成跨越多个阶段的未测试代码。
2. **测试驱动防幻觉**：在实现每个新语法分支前，先从 `ts-blank-space` / `amaro` 提取或编写 **5~10 条正反例测试**（覆盖单行、跨行保留 `\n`、嵌套组合与纯 JS 同名上下文关键字反例）。
3. **语义探索优先**：优先用 `moon ide doc` / `moon ide outline` / `moon ide peek-def` 查阅标准库与包内符号，不凭记忆猜测 API。
4. **ADR 不可覆写**：若需调整已 `Accepted` 的决策，必须在 `docs/decisions/` 新建递增编号的 ADR，严禁直接篡改历史 ADR。
5. **阶段验收与证据回写**：每次提交与阶段收口前必须跑通全四目标门禁，审阅 `pkg.generated.mbti` 变更，并在 [`docs/spec/requirements.md`](./docs/spec/requirements.md) 回写对应 `REQ-TS-*` 状态与验证证据：
   ```bash
   moon fmt --check
   moon info
   moon check --deny-warn --target native
   moon check --deny-warn --target js
   moon check --deny-warn --target wasm
   moon check --deny-warn --target wasm-gc
   moon test --target native
   moon test --target js
   moon test --target wasm
   moon test --target wasm-gc
   ```
