# 系统架构与包拓扑

## 1. 核心架构：单趟扫描收集 + 一次性线性覆写

`ts-strip` 借鉴 **Sucrase**（轻量单趟扫描、不构造全量 AST）与 **Bloomberg `ts-blank-space`**（等长空格擦除语义与结构修补规则），采用两段式极简流水线：

```mermaid
flowchart LR
    Input["UTF-8 Bytes / String"] --> Lexer["Lexer (游标状态机 + 模板栈 + 正则上下文)"]
    Lexer --> Parser["Recursive-Descent Scanner (parser.mbt)"]
    Parser <--> TypeSkip["Type Expression Skipper (type_skip.mbt)"]
    Parser --> Edits["Linear Edit Buffer: Array[Edit]"]
    Edits --> Emitter["Single-Pass Linear Emitter (emitter.mbt)"]
    Input --> Emitter
    Emitter --> Output["Valid JS Bytes / String (100% Line Preserved)"]
```

### 数据流与内存特性

1. **零编码拷贝输入**：核心路径 `strip_utf8(source : Bytes)` 直接在不可变 `Bytes` 上以整数 byte offset 推进，不拆分为 `Array[Char]`，不预分配全量 `Array[Token]`。
2. **拉取式词法扫描（Pull-based Lexing）**：`Parser` 按需向 `Lexer` 请求当前 Token 与下一个 Token，并通过 `regex_allowed` 显式驱动 `/` 歧义判定。
3. **仅收集有序编辑区间**：`Parser` 与 `TypeSkip` 在遇到可擦除类型语法时，仅向 `Array[Edit]` 追加 `(start, end, EditKind)`；若整个输入为纯 JS，`edits` 保持为空，`Emitter` 可直接零修改返回原始 `Bytes`（满足红线 #3）。
4. **单次线性覆写**：`Emitter` 校验/归一 `edits`（单调非重叠，允许按栈序追加后处理）并在一次线性扫描中分配固定大小输出缓冲，原样拷贝未命中区段、以 `0x20` 覆盖擦除区段内的非 `\n`/`\r` 字节，并执行极少数 `ReplaceByte` 修补。

## 2. 源码目录与 MoonBit 包布局

```text
ts-strip/
├── moon.mod              # 模块清单：name = "unmbt/ts-strip", source = "src", 全四目标支持
├── AGENTS.md             # AI 编码协同守则（对齐 docs/sdd.md）
├── README.md
├── README.zh.md
├── docs/                 # 本 SDD 文档体系
├── src/
│   ├── moon.pkg          # 根包配置（零第三方依赖，仅依赖 moonbitlang/core/encoding/utf8）
│   ├── error.mbt         # StripError 错误类型与 (offset -> line, col) 按需行列计算
│   ├── token.mbt         # 紧凑 TokenKind 枚举、关键字/上下文关键字识别表
│   ├── lexer.mbt         # 带上下文状态的词法分析器（注释、字符串、模板栈、正则）
│   ├── parser.mbt        # 精简递归下降语法扫描器（声明、语句、表达式、类、ESM）
│   ├── type_skip.mbt     # 专用类型表达式跳过器（泛型、条件/映射/元组/函数类型等）
│   ├── emitter.mbt       # Edit 定义与单次线性拷贝 + 保留换行空格覆写 + 结构修补
│   ├── lib.mbt           # 对外门面 API（strip_utf8 / strip / StripMode）
│   └── *_wbtest.mbt      # 白盒单测（直接测试 lexer、type_skip、回溯快照与 emitter）
└── tests/
    ├── moon.pkg          # 黑盒集成测试包（或采用 src/*_test.mbt + fixtures/）
    ├── fixtures/         # 从 ts-blank-space 与 amaro 导入的黄金正反例测试集
    └── strip_test.mbt    # 端到端黑盒验收测试与黄金集回归
```

> **MoonBit 包路径说明**：
> 在 `moon.mod` 中配置 `source = "src"` 后，`src/` 即成为模块根包，下游用户可直接以 `"unmbt/ts-strip"` 引入，无需写 `"unmbt/ts-strip/src"`；黑盒测试可直接以 `src/*_test.mbt` 或独立测试目录组织，且 `fixtures/` 需同时兼容四目标测试（避免在 `wasm-gc` / `js` 测试中硬编码宿主机文件系统绝对路径，可通过内嵌测试表或 Native 专属文件加载门禁处理）。

## 3. 各模块职责与严格边界

| 文件 | 核心职责 | 严禁越界行为 |
| :--- | :--- | :--- |
| `error.mbt` | 定义 `StripError`；提供惰性 `compute_line_col(bytes, offset)`（仅在真正报错时扫描计算 1-based 行列号，热路径零开销） | 禁止在 Lexer 正常推进时维护复杂的 UTF-16 列号映射表拖慢吞吐 |
| `token.mbt` | 紧凑 `TokenKind` 枚举与基于字节长度+首字节分支的关键字匹配（避免每词分配 `String`） | 禁止为每个 Token 在堆上拷贝截取 `String` |
| `lexer.mbt` | 扫描注释、标识符、数值、字符串、正则字面量、模板字面量；维护 `pos`、`token_start`、`token_end`、`has_line_terminator_before`、`template_brace_stack`、`regex_allowed` | 禁止一次性把全文件 tokenize 为 `Array[Token]` |
| `type_skip.mbt` | 专门解析并跳过任意合法 TS 类型表达式（含嵌套泛型、函数/构造签名、条件/映射/模板字面量类型、索引/查询类型、谓词类型等） | 禁止构建类型 AST；必须精准处理 `>>` / `>>>` 拆分为嵌套泛型闭合 `>` |
| `parser.mbt` | 精简递归下降扫描顶层/块级声明、语句、表达式、类成员与 ESM；负责歧义回溯、记录 `Edit`、拦截非擦除语法并 `raise UnsupportedSyntax` | 禁止吞掉不支持语法；禁止静默跳过导致坏 JS |
| `emitter.mbt` | 定义 `Edit` / `EditKind`；校验区间有序且不越界；对空 `edits` 走零拷贝直返；单次线性构建输出 `Bytes` | 禁止删除任何 `\n` 或 `\r` 字节 |
| `lib.mbt` | 暴露唯一公开门面 `StripMode`、`StripError`、`strip_utf8`、`strip` | 禁止暴露内部 `Lexer` / `Parser` / `Edit` 结构到公开 API |

## 4. `moon.mod` 与 `moon.pkg` 基线配置

```moonbit
// moon.mod
name = "unmbt/ts-strip"
version = "0.1.0"
source = "src"
license = "Apache-2.0"
description = "Lightweight, zero-dependency, single-pass TypeScript type-stripping library in pure MoonBit"
```

```moonbit
// src/moon.pkg
pkgtype(kind: "library")

import {
  "moonbitlang/core/encoding/utf8",
}
```

- **零外部第三方依赖**：仅使用 `moonbitlang/core` 标准库，保证全四目标（`native`、`js`、`wasm`、`wasm-gc`）开箱即用。
- **性能关键约束**：热路径 `strip_utf8` 中**零 `String` 编码转换**；关键字识别直接比较 `BytesView` 字节切片；行列号仅在 `raise StripError` 慢路径按需计算。
