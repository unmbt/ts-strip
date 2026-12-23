# 项目定位、硬边界与需求规格矩阵

## 1. 项目定位与硬边界

- **核心定位**：`ts-strip`（模块名 `unmbt/ts-strip`）是一个**零外部依赖、单趟流式扫描、支持全后端（`native` / `wasm` / `wasm-gc` / `js`）**的纯 MoonBit TypeScript 类型擦除库。它通过**等长 ASCII 空格替换**将合法 TS 源码转换为可执行 JS，直接服务于 MoonBit Native JS 引擎管线（如 `mbt-v8`）以及通用前端/工具链场景。
- **规格基准**：严格对齐 **Node.js `amaro`（`--experimental-strip-types`）** 与 **TypeScript `erasableSyntaxOnly`** 语义；核心算法借鉴 **Sucrase**（无全量 AST 递归下降）与 **Bloomberg `ts-blank-space`**（擦除规则与黄金测试集）。
- **显式 Non-Goals（编码 Agent 严禁自行扩展）**：
  1. **不做类型检查**：不解析跨文件模块类型，不校验类型兼容性。
  2. **不做语法纠错或格式化**：不尝试修复非法 JS/TS 语法，不重排代码格式。
  3. **不生成 SourceMap**：通过 100% 保持原行号与等长空格替代 SourceMap。
  4. **不转译非擦除语法**：严禁对 `enum`、`const enum`、非 `declare` 的 `namespace`/`module`、类构造函数参数属性（`constructor(public x: number)`）、`import x = require(...)`、`export = ...`、旧版实验性装饰器生成任何运行时降级代码；遇到此类语法必须立即 `raise UnsupportedSyntax`。
  5. **MVP 阶段不支持 JSX / TSX**：`StripMode` 仅开放 `Ts`（可预留注释或后续扩展位，不得在 MVP 偷偷解析 JSX 标签）。

## 2. 功能与非功能需求规格矩阵

> **状态追踪**：每完成一个 Phase 并通过门禁后，编码 Agent 必须将对应 `REQ-TS-*` 更新为 `Implemented` 并填入测试文件与命令证据。

| 需求编号 | 所属阶段 | 规格描述 | 验收标准（Acceptance Criteria） | 状态 | 验证证据 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **REQ-TS-INV-01** | 全阶段 | **行号 100% 守恒**：任何擦除区间内严禁删除 `\n`（`0x0A`）与 `\r`（`0x0D`），仅将非换行字节替换为 `0x20`（或极少数等长单字节 `ReplaceByte`）。 | 对任意跨行擦除测试，输入与输出的 `\n` 计数、每行行号完全一致；V8/Node 抛出运行时异常时的行号与原 `.ts` 行号 1:1 匹配。 | Implemented | `src/emitter.mbt`, `src/emitter_wbtest.mbt`, `src/golden_test.mbt`, `tools/diff_test.mjs` (V8 `stack_test.ts:9:`) |
| **REQ-TS-INV-02** | 全阶段 | **零 AST 节点分配**：Parser 在 `Bytes` 字节游标上单趟推进，仅向 `Array[Edit]` 写入 `(start, end, kind)`，禁止构造语法树节点与全量 Token 数组。 | 代码审查无递归 AST 类型；空编辑路径（纯 JS）零修改直返；Native 基准吞吐达标。 | Implemented | `src/parser.mbt`, `src/parser_expr.mbt`, `src/strip_bench_wbtest.mbt` (`moon bench --target native --release`: 50KB TS 996µs / 500KB TS 9.99ms 严格 O(N)) |
| **REQ-TS-INV-03** | 全阶段 | **有效纯 JS 逐字节守恒**：任意合法纯 JS 源码输入（含上下文关键字作为变量/属性名、`module.exports`、正则字面量、嵌套模板）经 `strip_utf8` 后输出与输入逐字节相同。 | 纯 JS 回归集（含真实 JS 库片段与上下文关键字反例）通过 `output == input` 断言。 | Implemented | `src/decl_test.mbt`, `src/expr_class_test.mbt`, `src/golden_test.mbt`, 40/40 真实 `.js`/`.mjs` 逐字节守恒 |
| **REQ-TS-INV-04** | 全阶段 | **零外部依赖与全四目标支持**：仅依赖 `moonbitlang/core`，在 `native` / `js` / `wasm` / `wasm-gc` 四目标全部编译与测试通过。 | `moon check --deny-warn` 与 `moon test` 覆盖四目标 100% 全绿。 | Implemented | `moon check --deny-warn` & `moon test` 四目标 52/52 全绿；`src/pkg.generated.mbti` 核对一致 |
| **REQ-TS-LEX-01** | Phase 1 | **基础词法扫描**：完整识别单行/多行注释（含 Hashbang `#!...`）、标识符（含 Unicode / `$` / `_`）、数值字面量（含 `0x`/`0b`/`0o`/`_`/BigInt `n`/科学计数）、单/双引号字符串（含转义与行续接）。 | 30+ 词法边界单测在四目标全绿；注释与字符串内部的类 TS 关键字（如 `"as number"`、`/* interface A {} */`）绝不被擦除。 | Implemented | `src/lexer.mbt`, `src/token.mbt`, `src/lexer_wbtest.mbt`, `src/golden_test.mbt` |
| **REQ-TS-LEX-02** | Phase 1 | **正则 vs 除号上下文状态机**：维护 `regex_allowed : Bool`，正确区分 `/abc/gi`（含字符类 `[/]` 与转义 `\/`）与 `a / b / c`、`a /= 2`。 | 覆盖 `return /a/g`、`if (x) /a/.test(y)`、`x / 2 / 3`、`/a[/]b/gimsuy`、`return\n/a/g` 等边界用例全部通过。 | Implemented | `src/lexer.mbt`, `src/lexer_wbtest.mbt`, `src/golden_test.mbt` (12/12 正则/除号边界含函数/类表达式与声明区分) |
| **REQ-TS-LEX-03** | Phase 1 | **模板字符串嵌套栈**：维护 `template_brace_stack : Array[Int]`，精准追踪 `` `${ { a: `${x}` } }` `` 多层嵌套插值与花括号配对，保留模板内非插值文本原样。 | 3 层以上嵌套模板字符串（含对象字面量、箭头函数与内部 TS 注解）词法与擦除全绿。 | Implemented | `src/lexer.mbt`, `src/lexer_wbtest.mbt` (含跨模板 `}` 回溯快照恢复单测) |
| **REQ-TS-TYPE-01** | Phase 2 | **专用类型跳过器（`type_skip.mbt`）**：支持原始/字面量/模板字面量类型、联合/交叉（含前导 `|`/`&`）、泛型参数与实参（含嵌套 `>>`/`>>>` 拆分）、条件类型（`extends ? :` 与 `infer`）、映射类型（`[K in keyof T as P]-?:`）、元组（含标签与展开）、对象/函数/构造签名、索引访问、`keyof`/`typeof`/`readonly`/`unique`/`asserts`/`is`、`import("m").T`。 | 覆盖所有 TS 复杂嵌套类型用例并防爆栈（深度限制）；跨行类型完整保留 `\n`。 | Implemented | `src/type_skip.mbt`, `src/type_skip_wbtest.mbt` |
| **REQ-TS-DECL-01** | Phase 2 | **声明级整句擦除**：完整擦除 `interface`、`type` 别名、`declare`（含 `declare var/let/const/function/class/enum/namespace/module/global`）、函数重载签名与 `abstract` 签名，同时保护纯 JS 中 `type`/`interface`/`declare`/`module` 作为普通变量/属性名。 | 各类声明单行/多行/嵌套泛型用例全绿；`const type = 1; module.exports = {}` 逐字节不变。 | Implemented | `src/parser.mbt`, `src/decl_test.mbt`, `tools/diff_test.mjs` |
| **REQ-TS-DECL-02** | Phase 2 | **ESM 类型导入/导出与逗号修补**：整句擦除 `import type` / `export type`；精准擦除内联 `import { type A, b }` / `export { type A, b }` 并安全清理多余逗号（且 `import { type A } from 'm'` 保留模块副作用结构）。 | 所有 ESM 导入导出组合经 Node.js ESM 解析器验证零语法错误。 | Implemented | `src/parser.mbt`, `src/decl_test.mbt`, `tools/diff_test.mjs` (`modules.ts` 100% 逐字节匹配) |
| **REQ-TS-EXPR-01** | Phase 3 | **变量、参数、解构与返回值注解**：擦除 `let/const/var` 注解、确定赋值断言 `x!: T`、函数/方法/箭头函数参数注解、可选 `?`、默认参数组合 `(a?: number = 1)`、解构参数 `{ a }: T` / `[a]: T`、返回类型 `: R`（含 `x is T` / `asserts x`）与 `this: T`（连带逗号清理）。 | 含复杂嵌套解构与 `this: T, a: number` 的全量用例通过并通过 V8 解析校验。 | Implemented | `src/parser_class.mbt`, `src/parser.mbt`, `src/expr_class_test.mbt`, `tools/diff_test.mjs` |
| **REQ-TS-EXPR-02** | Phase 3 | **表达式级擦除与尖括号 `<` 回溯**：支持 `as Type`（含 `as const`）、`satisfies Type`、非空断言 `x!`（不误伤 `!=`/`!==`）、泛型调用/实例化/模板标签 `fn<T>(x)` / `new C<T>()` / `tag<T>\`...\``、泛型箭头函数 `<T>(x: T) => x` / `async <T>(x: T) => x`、以及 `a < b && c > d` / `a < b > c` 零分配回溯；擦除 `as`/`satisfies`/`!` 后正确保持 `regex_allowed = false`。 | 所有回溯歧义与 `(x as number) / 2`、`x! / 2` 用例全绿。 | Implemented | `src/parser_expr.mbt`, `src/expr_class_test.mbt`, `src/golden_test.mbt`, `tools/diff_test.mjs` |
| **REQ-TS-EXPR-03** | Phase 3 | **类语法与修饰符擦除**：擦除类泛型 `<T>`、`implements A, B`、`abstract` 类/成员、访问修饰符 `public`/`private`/`protected`、`readonly`、`override`、`declare` 类字段、索引签名 `[k: string]: any`、类属性类型注解与 `!`/`?`，同时保护同名类属性/方法（如 `readonly = 1`、`public() {}`）。 | 各类修饰符组合与同名成员反例全绿。 | Implemented | `src/parser_class.mbt`, `src/expr_class_test.mbt`, `src/golden_test.mbt`, `tools/diff_test.mjs` (`a.ts`/`decorators.ts`/`asi.ts` 100% 逐字节匹配) |
| **REQ-TS-EXPR-04** | Phase 3 | **旧式尖括号断言与 ASI 防护**：对齐 `ts-blank-space`/`amaro` 显式拒绝旧式 `<T>expr` 断言，完整实现多行泛型箭头括号移位（`<T>\n(` / `):\nT =>`）及语句/尾随 `as`/类成员 ASI `;` 防护（详见 `docs/STRIP_RULES.md` §5）。 | ASI 边界与多行箭头括号移位经 V8 执行语义 100% 等价且行号守恒。 | Implemented | `docs/STRIP_RULES.md`, `src/parser_expr.mbt`, `src/parser_class.mbt`, `src/golden_test.mbt`, `tools/diff_test.mjs` (`asi.ts` & `arrow-functions.ts` 100% 逐字节匹配) |
| **REQ-TS-REJ-01** | Phase 3 | **非擦除语法显式拒绝**：遇到 `enum`、`const enum`、非 `declare` 实例化 `namespace`、标识符 `module`、构造函数参数属性、`import =`、`export =`、旧式 `<T>expr`、参数装饰器、改变二元优先级的 `as`/`satisfies`、`??` 与 `&&`/`||` 混用、可选链结尾实例化 `a?.b<T>.c` 时，立即 `raise UnsupportedSyntax(message~, offset~, line~, col~)`。 | 每种拒绝语法均有正例报错测试与对应合法近似反例。 | Implemented | `src/decl_test.mbt`, `src/expr_class_test.mbt`, `src/golden_test.mbt`, `tools/diff_test.mjs` (78/78 拒绝用例全绿) |
| **REQ-TS-GOLD-01** | Phase 4 | **黄金测试集与 V8 解析验收**：导入 `bloomberg/ts-blank-space` 与 `nodejs/amaro` 公开用例集并 100% 通过；所有成功输出均通过 Node.js / V8 语法解析校验无 `SyntaxError`。 | 黄金测试集通过率 100%；V8 校验脚本零失败；Native 吞吐量基线已记录。 | Implemented | `src/golden_test.mbt`, `tools/diff_test.mjs` (119/119 差分与 V8 校验全绿), `src/strip_bench_wbtest.mbt` |
