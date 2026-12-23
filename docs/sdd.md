# SDD 规约与 AI Vibe Coding 协同守则

## 1. 目标

`ts-strip` 采用 **Specification-Driven Development（SDD）+ AI Vibe Coding** 模式推进。`docs/` 中的规格文档、语法矩阵、API 契约与 ADR 是编码 Agent 的单一事实源（Single Source of Truth）：先锁边界、先补正反例测试、再写最小实现、最后以门禁证据回写规格状态。

每个功能切片都必须明确回答四个问题：

1. **语法与上下文边界在哪里？**（哪些是可擦除 TS 语法、哪些是合法纯 JS 上下文关键字、哪些必须显式 `raise UnsupportedSyntax`？）
2. **输出字节序列的精确预期是什么？**（等长空格替换后 `\n` / `\r` 是否完全保留？逗号/ASI 修补是否产出合法 JS？）
3. **歧义与异常如何收口？**（遇到 `<` 泛型/比较歧义、`/` 正则/除号歧义、嵌套模板字面量或非擦除语法时，如何零误伤回溯或精准定位 `offset/line/col` 报错？）
4. **用哪一组测试和哪条校验命令证明其成立？**（`moon test` 四目标 + Node.js/V8 语法解析校验）

## 2. 需求追踪链路

```text
REQ-TS-* ──▶ spec/ 契约与语法矩阵 ──▶ architecture/ 算法约束 ──▶ *_test.mbt & fixtures ──▶ 四目标门禁 + V8 解析校验
```

需求编号分类：

- `REQ-TS-LEX-*`：词法分析器（注释、字符串、模板字符串嵌套栈、正则 vs 除号上下文状态、UTF-8 扫描与行列号追踪）。
- `REQ-TS-TYPE-*`：专用类型表达式跳过器（泛型、条件类型、映射类型、元组、函数/构造签名、索引访问、`infer`/`keyof`/`typeof` 等）。
- `REQ-TS-DECL-*`：声明级与模块级擦除（`interface`、`type`、`declare`、`import type`、`export type`、内联 `type` 修饰符、函数重载签名）。
- `REQ-TS-EXPR-*`：表达式、类与语句级擦除（变量/参数/解构注解、`as`/`satisfies`/`!`/泛型实参/泛型箭头函数回溯、类修饰符、`this: T` 参数）。
- `REQ-TS-REJ-*`：显式拒绝的非擦除语法（`enum`、`const enum`、非 `declare` 的 `namespace`/`module`、构造函数参数属性、`import x = require(...)`、旧版实验性装饰器）。
- `REQ-TS-INV-*`：全局架构红线（行号 100% 守恒、零 AST 分配、纯 JS 逐字节恒等、全四目标兼容与性能吞吐）。

## 3. 三条不可变红线（Core Invariants）

编码 Agent 每完成任意一个 Phase 或单个提交，所有测试必须 100% 满足以下三条红线，违背任一条即视为构建失败：

1. **行号 100% 守恒（Line Preservation）**
   - 任何擦除区间内**严禁删除 `\n`（`0x0A`）和 `\r`（`0x0D`）**。
   - 仅允许将非换行字节替换为 ASCII 空格 `0x20`（极少数结构修补按 `ReplaceByte` 规则执行），确保 V8 / Node.js 报错堆栈行号与原 `.ts` 文件逐行对齐。
2. **零 AST 节点分配（Zero AST Allocation）**
   - Parser 在 `BytesView` 上仅通过字节索引游标推进，只向线性缓冲区 `Array[Edit]` 写入 `(start, end, kind)` 区间。
   - 严禁构造递归语法树节点（如 `Expr` / `Stmt` / `TypeNode` AST 枚举树）；禁止因回溯而拷贝整份源码或分配堆上的临时 Token 数组。
3. **有效纯 JS 逐字节守恒（Pure JS Identity）**
   - 对任意合法纯 JavaScript 输入，`strip_utf8(src)` 的输出必须与输入 `src` **逐字节 100% 一致**（零误伤）。
   - 特别保护上下文关键字（`type`、`interface`、`declare`、`abstract`、`override`、`as`、`satisfies`、`readonly`、`public` 等）作为变量名、属性名或标签名出现的纯 JS 场景。

## 4. 五步交付节奏

1. **锁定切片与需求**：在 [requirements.md](spec/requirements.md) 与 [syntax-matrix.md](spec/syntax-matrix.md) 确认本次要落地的 `REQ-TS-*` 范围。
2. **测试先行（防幻觉）**：在实现任何新语法支持前，先编写 5~10 条正反例测试（包含来自 `ts-blank-space` / `amaro` 的边界输入、同名上下文关键字纯 JS 反例、以及跨行擦除的行号守恒断言）。
3. **单特性小步实现**：在对应 `.mbt` 文件实现最小逻辑，严格遵守零 AST 约束与禁止静默兜底原则。
4. **门禁验证**：
   ```bash
   moon fmt --check
   moon check --deny-warn --target native
   moon check --deny-warn --target js
   moon check --deny-warn --target wasm
   moon check --deny-warn --target wasm-gc
   moon test --target native
   moon test --target js
   moon test --target wasm
   moon test --target wasm-gc
   ```
   每完成一个 Phase，还需检查 `pkg.generated.mbti` 公共 API 变更并执行对应 Phase 门禁（Phase 4 含 Node.js/V8 语法解析验证与 Benchmark）。
5. **回写证据**：在 [requirements.md](spec/requirements.md) 将对应 `REQ-TS-*` 状态更新为 `Implemented` 并填入测试文件与门禁命令证据；若涉及架构决策调整，新建递增编号的 ADR，严禁修改历史 ADR。

## 5. AI Vibe Coding 协同守则（同步至 `AGENTS.md`）

1. **强制小步闭环**：每个 Phase 内按单文件 / 单语法族拆分提交，每完成一个小特性必须先跑 `moon check` + `moon test --target native`，**严禁**一次性生成跨越多个阶段的未测试代码。
2. **禁止静默兜底**：遇到不支持的 TS 语法（如 `enum`、`constructor(public x: number)`、非 `declare` 的 `namespace` 等）必须立刻 `raise UnsupportedSyntax(message~, offset~, line~, col~)`，**严禁**偷偷跳过导致产出损坏的 JS。
3. **禁止越界扩展 Non-Goals**：不得自行添加类型检查器、语法自动修复、SourceMap 生成、运行时降级代码生成或未冻结的 JSX/TSX 实现。
4. **测试驱动防幻觉**：每个新语法分支开工前必须先落盘正反例单测（至少覆盖：常规单行、跨多行保留 `\n`、嵌套组合、纯 JS 同名标识符反例）。
5. **MoonBit 工程规范**：
   - 使用 `///|` 分隔顶层声明；公共 API 变更后审阅 `moon info` 生成的 `pkg.generated.mbti`。
   - 错误传播遵循 MoonBit v1.0 现代语法（`raise StripError`，直接调用传播，不用已废弃的 `!` / `?` 后缀）。
   - 自动化校验脚本（如 fixture 导入、V8 解析比对）优先采用 `.mbtx` 或仓库约定的纯验证工具，保持主库零外部依赖。
