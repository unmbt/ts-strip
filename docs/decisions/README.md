# 架构决策记录（ADR）

本目录记录 `ts-strip` 的核心架构选型与不可变约束。如需变更已 `Accepted` 的决策，必须新建递增编号的 ADR 替代或补充，严禁直接修改历史 ADR 结论。

| 编号 | 决策主题 | 状态 |
| :--- | :--- | :--- |
| [ADR-001](001-single-pass-ast-free-blanking.md) | 采用单趟无 AST 架构与等长空格覆写（行号 100% 守恒、零 SourceMap） | Accepted |
| [ADR-002](002-erasable-syntax-only-strict-rejection.md) | 严格对齐 Node.js `amaro` / TypeScript `erasableSyntaxOnly` 并显式拒绝非擦除语法 | Accepted |
| [ADR-003](003-pure-moonbit-four-target-and-utf8-api.md) | 零外部依赖全四目标支持与面向 V8 管线的 `strip_utf8(Bytes)` 接口设计 | Accepted |
| [ADR-004](004-backtracking-snapshot-and-lexer-context.md) | 零堆分配轻量快照回溯与 Parser 驱动的正则/模板词法状态机 | Accepted |
