# 分阶段执行路线图与验收门禁

`ts-strip` 严格按 **Phase 1 → Phase 4** 串行推进。上一阶段的自动化验收门禁未 100% 全绿前，**禁止**进入下一阶段编码。

---

## 阶段总览

| 阶段 | 核心交付文件 | 覆盖需求 ID | 自动化验收门禁（必须全绿才进下一阶段） |
| :--- | :--- | :--- | :--- |
| **Phase 1：词法与基础骨架** | `moon.mod`、`src/moon.pkg`、`src/error.mbt`、`src/token.mbt`、`src/lexer.mbt`、`src/emitter.mbt` | `REQ-TS-LEX-01..03`, `REQ-TS-INV-01..04` | `moon check --deny-warn` & `moon test` 四目标全绿；通过 **30+ 词法边界用例**（注释、Hashbang、字符串转义、正则 vs 除号、3 层嵌套模板字符串）与 `Emitter` 换行守恒单测 |
| **Phase 2：类型跳过与声明擦除** | `src/type_skip.mbt`、`src/parser.mbt`（声明/ESM 切片）、`src/lib.mbt` | `REQ-TS-TYPE-01`, `REQ-TS-DECL-01..02` | 能正确跳过嵌套泛型（含 `>>`/`>>>`）、条件类型、映射类型、元组、函数/构造签名；`interface`/`type`/`declare`/`import type`/`export type` 及内联 `import { type A, B }` 逗号修补全绿；纯 JS 同名上下文关键字逐字节不变 |
| **Phase 3：完整表达式/类解析与严格拒绝** | 完整 `src/parser.mbt`（含回溯快照、类修饰符、解构注解、`as`/`satisfies`/`!`、ASI 修补、拒绝检查） | `REQ-TS-EXPR-01..04`, `REQ-TS-REJ-01` | 覆盖全部可擦除与拒绝语法用例（含精确 `line`/`col` 校验）；任意纯 JS 回归样本输出 100% 逐字节一致；`(x as number) / 2`、`x! / 2`、`a < b && c > d`、`return <T>\n42` 全部通过 |
| **Phase 4：黄金测试集、V8 校验与性能基准** | `tests/fixtures/*`、`tests/strip_test.mbt`、性能基准 `*_bench_wbtest.mbt` | `REQ-TS-GOLD-01`, `REQ-TS-INV-01..04` | 迁入 `bloomberg/ts-blank-space` 与 `nodejs/amaro` 公开用例集且通过率 **100%**；用 Node.js/V8 校验全部成功输出可无语法错误解析；Native 吞吐量达到目标阈值 |

---

## 各阶段详细任务与必测清单

### Phase 1：词法分析器与线性覆写器

1. **脚手架初始化**：建立 `moon.mod`、`src/moon.pkg` 与 `AGENTS.md`，确认空包通过四目标 `moon check --deny-warn`。
2. **实现 `error.mbt` & `token.mbt`**：定义 `StripError`、惰性 `compute_line_col`、紧凑 `TokenKind` 与零分配关键字匹配表。
3. **实现 `lexer.mbt`**：
   - 行注释 `//`、块注释 `/* ... */`、首行 `#!...`、BOM；
   - 字符串 `'...'` / `"..."`（含 `\` 转义与 `\\\n` 续行）；
   - 模板字面量 + `template_brace_stack`；
   - 正则字面量 `/pattern/flags`（受 `regex_allowed` 控制，正确处理 `[...]` 字符类与 `\/`）；
   - 数值字面量、标识符、全量 JS/TS 标点与运算符；
   - 专项提供 `next_type_token()`（不合并 `>>` / `>>>` / `>=`）。
4. **实现 `emitter.mbt`**：`Edit` / `EditKind`、空编辑零拷贝直返、保留 `\n`/`\r` 空格覆写、`ReplaceByte` 校验。
5. **Phase 1 验收必测（>= 30 条）**：
   - `return /a/g`、`x / 2 / 3`、`/a[/]b/gim`、`a /= 2`
   - `` `a ${ { k: `b ${c}` } } d` `` 三层嵌套模板
   - 注释内假关键字、Unicode 标识符、`compute_line_col` 对 `\n` / `\r\n` / `\r` 与多字节 UTF-8 的精确验证

### Phase 2：类型跳过器与声明/模块级擦除

1. **实现 `type_skip.mbt`**：按递归下降覆盖所有 TS 类型语法，限制最大嵌套深度（512）。
2. **实现 `parser.mbt` 声明切片**：
   - `interface`、`type`、`declare ...`（含 `declare enum`/`declare namespace`/`declare module`）；
   - `import type`、`export type`、内联 `import { type A, b }` 与 `export { type A, b }` 逗号清理；
   - 顶层 `function` 重载签名识别（有 `;` 或换行无 `{`）。
3. **Phase 2 验收必测**：
   - 复杂嵌套类型：`type Deep<T> = T extends Array<infer U extends Record<string, Map<K, V>>> ? { [P in keyof U as `get_${P & string}`]-?: U[P] } : never`
   - `import { type A, B } from "m"`、`import { type A } from "m"`、`import type from "m"`（纯 JS 反例）
   - `const type = 1; const interface = 2; module.exports = {}`（逐字节不变）

### Phase 3：完整语法扫描、回溯、类与显式拒绝

1. **补齐 `parser.mbt`**：
   - 轻量级 `Snapshot` 保存与回滚（零堆分配）；
   - 表达式扫描：`as`、`satisfies`、`!`、泛型实参 `fn<T>(x)` / `new C<T>()` / `tag<T>\`...\``、泛型箭头函数 `<T>(x: T) => x`、旧式 `<T>expr` 与 ASI 修补；
   - 参数列表扫描：解构注解、可选 `?`、默认值、`this: T`（含逗号清理）、返回类型与谓词；
   - 类声明与类表达式：`abstract`、`implements`、泛型、成员修饰符、同名成员保护、`constructor` 参数属性拦截；
   - 显式拒绝表全覆盖：`enum`、`const enum`、非 `declare` `namespace`/`module`、`constructor(public ...)`、`import x = require(...)`、`export =`、旧版实验性装饰器。
2. **Phase 3 验收必测**：
   - 每个拒绝语法正例（断言错误类型为 `UnsupportedSyntax` 且 `line`/`col` 精确）+ 近似合法反例；
   - 歧义回溯专项：`a < b && c > d`、`a < b > c`、`fn<T>(x)`、`<T,>(x: T) => x`、`async <T>(x: T): Promise<T> => x`；
   - 除号延续专项：`(x as number) / 2`、`x! / 2`、`obj.val satisfies number / 2`；
   - 多份真实纯 JS 文件 100% 逐字节恒等测试。

### Phase 4：黄金测试集、V8 校验与性能基准

1. **导入黄金测试集**：
   - 从 `bloomberg/ts-blank-space` 与 `nodejs/amaro` 提取公开正反例用例至 `tests/fixtures/`；
   - 记录上游来源版本/Commit SHA 与许可协议说明。
2. **Node.js / V8 语法合法性门禁**：
   - 对黄金集中全部合法 TS 用例执行 `strip_utf8`，并由 Node.js / V8 校验：
     - 脚本用例通过 `new Function(...)` 或 `vm.Script` 解析零 `SyntaxError`；
     - ESM 用例通过 `vm.SourceTextModule` 或 Node ESM 校验零 `SyntaxError`；
     - 含故意 `throw new Error()` 的跨行 TS 用例，校验 V8 报错堆栈行号与原 `.ts` 完全一致。
3. **性能基准（Native Target）**：
   - 使用 `moon bench --target native` 在小文件（~1 KB）、中文件（~50 KB）、大文件（~500 KB）三档 TS 源码上测量吞吐量（目标参考：Native Release 下 >= 100 MB/s 级别吞吐，且纯 JS 快速路径接近零开销）。

---

## 全阶段统一 CI 门禁命令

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
