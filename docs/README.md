# `ts-strip` SDD 开发文档总览

> 状态：**`Implemented`（Phase 1 ~ Phase 4 全部完成，全四目标门禁 + 119 项差分测试全绿）**
>
> `ts-strip`（包名 `unmbt/ts-strip`）是一个**纯 MoonBit、零外部依赖、单趟无 AST、全后端（`native` / `wasm` / `wasm-gc` / `js`）**的 TypeScript 类型擦除（Type Stripping）库。它以**等长 ASCII 空格替换**方式将可擦除的 TypeScript 语法转为可执行 JavaScript，严格保持 100% 行号守恒，无需生成 SourceMap，既可独立使用，也可作为 [`mbt-v8`](../../mbt-v8/docs/README.md) 的可选前端管线直接将 `.ts` 源码以零编码转换路径喂给 V8 引擎。

## 阅读顺序

1. [SDD 规约与 AI 协同守则](sdd.md)：追踪链路、三条不可变红线、五步交付节奏与 AI Vibe Coding 协同规则（可直接同步至仓库根 `AGENTS.md`）。
2. [项目定位与需求规格矩阵](spec/requirements.md)：硬边界、显式 Non-Goals、`REQ-TS-*` 全量需求与验收追踪表。
3. [TypeScript 语法处理矩阵](spec/syntax-matrix.md)：整句擦除、局部擦除、结构修补、显式拒绝（`UnsupportedSyntax`）与纯 JS 上下文关键字守恒对照表。
4. [公开 API 与数据契约](spec/api-and-contracts.md)：`declare` 接口契约、`StripMode` / `StripError` / `Edit` 定义、UTF-8 与行列号规范。
5. [系统架构与包拓扑](architecture/system-overview.md)：单趟 AST-Free 扫描-覆写管线、模块职责边界与 `moon.mod` / `moon.pkg` 布局。
6. [核心算法防翻车指南](architecture/algorithms-and-edge-cases.md)：正则 vs 除号上下文机、模板字符串嵌套栈、尖括号 `<` 轻量回溯快照、类型跳过器状态机与 ASI/逗号修补。
7. [分阶段执行路线图与验收门禁](spec/roadmap-and-acceptance.md)：Phase 1 ~ Phase 4 交付切片、黄金测试集（`ts-blank-space` + `amaro`）导入规范、Node.js/V8 合法性校验与性能基线。
8. [架构决策记录（ADR）](decisions/README.md)：关键架构选型与边界约束（ADR-001 ~ ADR-004）。

## 目录结构

```text
docs/
├── README.md                                          # 本导航文档
├── sdd.md                                             # SDD 规约、三条红线与 AI Vibe Coding 守则
├── architecture/
│   ├── system-overview.md                             # 单趟无 AST 管线与源码目录/包配置规范
│   └── algorithms-and-edge-cases.md                   # 词法/语法歧义消除与回溯算法细则
├── spec/
│   ├── requirements.md                                # 硬边界、Non-Goals 与 REQ-TS-* 需求矩阵
│   ├── syntax-matrix.md                               # erasableSyntaxOnly 语法处理矩阵与正反例
│   ├── api-and-contracts.md                           # 公开 API 契约、错误模型与编码约定
│   └── roadmap-and-acceptance.md                      # Phase 1 ~ 4 路线图与自动化验收门禁
└── decisions/
    ├── README.md                                      # ADR 索引
    ├── 001-single-pass-ast-free-blanking.md           # 单趟无 AST 架构与等长空格覆写
    ├── 002-erasable-syntax-only-strict-rejection.md   # 严格对齐 erasableSyntaxOnly 与显式报错
    ├── 003-pure-moonbit-four-target-and-utf8-api.md   # 零依赖全四目标与 UTF-8 快速路径
    └── 004-backtracking-snapshot-and-lexer-context.md # 轻量快照回溯与 Parser 驱动词法状态机
```

## 状态标记

| 标记 | 含义 |
| :--- | :--- |
| `Proposed` | 已提出，细节或边界用例待确认 |
| `Accepted` | 契约已冻结，可进入对应 Phase 实现 |
| `Implemented` | 已实现并具备可复现的 `moon test` / 门禁验证证据 |
| `Deferred` | 明确延后至 MVP 之后（如 `StripMode::Tsx`） |
| `Rejected` | 明确不纳入范围（Non-Goal，如 `enum` 转译、类型检查） |

## 当前工具链与规范基线

- **MoonBit 工具链**：`moon 0.1.20261126` / `moonc v1.0.0-rc1+`（支持现代 `moon.mod` / `moon.pkg` DSL；若使用兼容 `moon.mod.json` 需确保与 `moon fmt` 同步）。
- **编译目标矩阵**：全四目标 `native`、`js`、`wasm`、`wasm-gc` 必须同时通过 `moon check --deny-warn` 与 `moon test`。
- **规格对齐基准**：
  - Node.js [`amaro`](https://github.com/nodejs/amaro)（Node.js 内置 `--experimental-strip-types` 行为）
  - TypeScript 5.8+ `erasableSyntaxOnly` 规则集
  - Bloomberg [`ts-blank-space`](https://github.com/bloomberg/ts-blank-space) 擦除规则与黄金测试集
  - Sucrase 无全量 AST 单趟扫描思想
