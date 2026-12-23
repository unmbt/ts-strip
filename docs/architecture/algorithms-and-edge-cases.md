# 核心算法与边界防翻车指南

本文档定义 `ts-strip` 中最容易触发解析器 Bug 或性能退化的五大核心算法细节。编码 Agent 在实现 Phase 1 ~ Phase 3 时必须严格遵循。

---

## 1. 正则字面量 vs 除号（`/` / `/=`）上下文机

JavaScript / TypeScript 词法本身无法脱离语法上下文区分 `/a/g`（正则字面量）与 `a / b / c`（除法）。

### 机制设计

1. `Lexer` 持有状态字段 `mut regex_allowed : Bool`（初始值为 `true`）。
2. **单向驱动原则**：`Lexer` 不靠局部猜规则决定下一个 `/` 是正则还是除号，而是由 `Parser` 在消费完一个语法单元后显式设置 `regex_allowed`（或通过 `next_token(allow_regex~ : Bool)` 传入）：
   - **允许正则（`true`）**：语句起始、块起始 `{`、表达式起始 `(`、`[`、`,`、`;`、`:`、`?`、二元/一元运算符（`=`、`+`、`&&`、`??`、`!`、`~`、`typeof`、`void`、`delete`、`in`、`instanceof`）、控制关键字（`return`、`throw`、`case`、`yield`、`await`、`of`）、`=>`、模板插值 `${` 之后。
   - **禁止正则 / 解析为除号（`false`）**：标识符、数字/字符串/布尔/`null`/`this`/`super`/正则字面量、`)`（注意区分 `if (cond) /re/` vs `(a + b) / 2`！）、`]`、`}`（区分块结束 `{} /re/` vs 对象字面量 `({a:1}) / 2`）、后缀 `++`/`--`、**以及 TS 类型断言 `as Type` / `satisfies Type` / 非空断言 `!` 之后**。
3. **关键边界用例（Phase 1 & Phase 3 必测）**：
   - `return /abc/gi` → 正则（不擦除，原样保留）
   - `return\n/abc/g` → ASI 断句后下一语句以正则起始（原样保留）
   - `if (a) /foo/.test(b)` → `if (...)` 条件括号后是语句位置，允许正则！
   - `(x as number) / 2` → 擦除 `as number` 后仍是除法，`/` 绝不可被误判为正则起始！
   - `x! / 2` → 非空断言 `!` 之后为除号，`/` 绝不可被误判为正则起始！
   - `const r = /a[/]b/g` → 正则字符类 `[...]` 内的 `/` 不结束正则，必须跟踪 `in_char_class : Bool` 与反斜杠转义 `\`。

---

## 2. 模板字符串嵌套栈（Template Literal Brace Stack）

模板字符串允许在 `${ ... }` 内部任意嵌套对象字面量、块语句、函数体甚至多层嵌套模板字符串（例如 `` `a ${ { k: `b ${ c as number }` } } d` ``）。

### 机制设计

`Lexer` 维护 `template_brace_stack : Array[Int]`：

1. 扫描到反引号 `` ` `` 时，解析模板文本段直到遇到结束反引号 `` ` ``（产出 `TemplateNoSub`）或遇到 `${`（产出 `TemplateHead`，并向栈中 `push(0)`，表示当前模板插值层内未闭合的 `{` 计数为 `0`）。
2. 在普通词法扫描期间：
   - 每次遇到 `{` 且栈非空，将栈顶元素 `+ 1`。
   - 每次遇到 `}` 且栈非空：
     - 若栈顶元素 `> 0`，将栈顶元素 `- 1`，正常产出 `RBrace` Token；
     - 若栈顶元素 `== 0`，说明该 `}` 闭合的是模板插值 `${`！此时 `pop()` 栈顶，并**立刻切回模板扫描模式**继续扫描后续模板文本，产出 `TemplateMiddle`（遇下一个 `${` 并重新 `push(0)`）或 `TemplateTail`（遇结束 `` ` ``）。
3. **快照兼容**：由于回溯可能跨越模板内表达式，回溯快照需妥善处理栈状态（或规定回溯仅在尖括号泛型试探内生效，且试探失败前不破坏外层 `template_brace_stack` 深度，快照保存 `template_stack_len` 与栈顶值或按需恢复）。

---

## 3. 尖括号 `<` 歧义与轻量级游标快照回溯

在表达式位置遇到 `<` 时，存在三路歧义：
1. **比较运算符**：`a < b`、`a < b && c > d`
2. **泛型实参调用/实例化/模板标签**：`fn<T>(x)`、`new Map<string, number>()`、`tag<T>\`hi\``、`foo<A, B>`（ES 实例化表达式 `const f = id<number>;`）
3. **泛型箭头函数**：`<T>(x: T) => x`、`<T,>(x: T): T => x`、`<const T extends Foo>(x: T) => x`、`async <T>(x: T) => x`
4. **旧式尖括号类型断言（非 TSX 模式）**：`<Foo>expr`（注：需与泛型箭头函数和 `<` 比较仔细区分）

### 轻量快照设计（零堆分配）

```moonbit
///|
struct Snapshot {
  pos : Int
  token_start : Int
  token_end : Int
  token_kind : TokenKind
  has_line_terminator_before : Bool
  regex_allowed : Bool
  edits_len : Int
  template_stack_len : Int
  template_stack_top : Int
}
```

- **保存快照**：O(1) 值拷贝结构体，**零堆分配**。
- **回滚快照**：将 `Lexer` 游标与状态还原，并将 `edits` 截断回 `snapshot.edits_len`（通过 `edits.truncate(snapshot.edits_len)`，零内存重分配）。
- **试探顺序（表达式中遇到 `expr<`）**：
  1. 保存快照 `snap`。
  2. 尝试用 `type_skip` 解析 `<TypeArg1, TypeArg2, ...>`（注意处理 `>>` / `>>>` / `>=` 拆分）。
  3. 成功闭合 `>` 后，**向前看下一个 Token（Lookahead）**：
     - 若后接 `(`、`` ` ``（模板标签）、`.`、`?.`、`;`、`,`、`)`、`]`、`}`、换行（ASI）等合法实例化/调用后继，则确认是泛型实参，保留擦除 `[lt_start, gt_end)`！
     - 若后接标识符、数字、字符串、`true`/`false` 等明显属于二元运算右侧的 Token（例如 `a < b > c` 解析为 `(a < b) > c`），则**立即回滚快照**，按普通 `<` 小于运算符继续扫描！
- **试探顺序（表达式起始遇到 `<`）**：
  1. 先试探泛型箭头函数 `<T, U extends V = W>(...) =>`：保存快照 → 解析类型参数列表 `<...>` → 解析参数列表 `(...)`（含可选返回类型 `: Ret`）→ 必须紧跟 `=>`（中间不得有换行）。成功则保留擦除区间；否则回滚。
  2. 非 TSX 模式下，若回滚后仍处于前缀表达式位置（不可能是二元 `<`），再按旧式尖括号类型断言 `<Type>expr` 处理（并检查 ASI 安全，见第 5 节）。

---

## 4. 专用类型表达式跳过器（`type_skip.mbt`）与 `>>` 拆分

类型语法中存在深度嵌套泛型（如 `Map<string, Array<Record<K, V>>>`），其中词法扫描器默认可能把 `>>` 扫成右移运算符 `GtGt` 或 `>>>` 扫成 `GtGtGt`、把 `>=` 扫成 `GtEq`。

### 强制规则

1. **在类型上下文中，Lexer 绝不将多个 `>` 合并**：提供 `next_type_token()` 或在 `type_skip` 中按单字节消费 `>`：
   - 遇到 `>` 字符只消费 1 个字节，产出单个 `Gt`。
   - 这样 `Array<Array<number>>` 自然消费两个 `Gt`，`x: Foo<Bar<Baz>> = 1` 也不会误吃后面的 `=`（即使紧贴写成 `type A = Foo<Bar>=1` 或 `fn<T>=` 边界也能准确切分）。
2. **必须完整覆盖的 TS 类型结构**（不可漏跳导致提前截断）：
   - 原始与字面量类型：`string`、`number`、`boolean`、`bigint`、`symbol`、`void`、`never`、`unknown`、`any`、`undefined`、`null`、数字/负数字面量（`-1`）、字符串/模板字面量类型（`` `prefix_${T}` ``）、`true`/`false`。
   - 复合运算：联合 `A | B`（含前导 `|`）、交叉 `A & B`（含前导 `&`）、条件类型 `T extends U ? X : Y`（含右侧 `infer R extends C`）。
   - 前缀类型操作符：`keyof T`、`typeof x.y`（支持 `typeof import("mod").Foo`）、`readonly T`、`unique symbol`、`asserts x is T`、`x is T`、`infer T`。
   - 结构类型：对象类型 `{ [K in keyof T as P]-?: T[K]; readonly a?: number; (x: number): void; new (): Foo }`、元组 `[first: string, ...rest: number[], opt?: boolean]`、函数与构造类型 `<T>(a: T) => R`、`abstract new <T>(a: T) => R`、括号类型 `(T)`。
   - 后缀类型：数组 `T[]`、索引访问 `T[K]`、`T["a"]`。
   - `import("pkg").Type<T>` 类型查询。
3. **深度防护**：类型嵌套深度达到安全上限（如 `max_depth = 512`）时 `raise UnexpectedToken` 防止畸形输入导致栈溢出。

---

## 5. 结构修补（逗号清理、ASI 防断句与上下文关键字）

绝大多数 TS 语法仅需 `EditKind::Blank`（将区间内非 `\n`/`\r` 字节替换为 `0x20`），但以下三类场景需要精细处理才能确保产出 100% 合法 JS：

### 5.1 内联 `import` / `export` 的 `type` 修饰符与逗号清理

| 输入 TS | 擦除策略 | 合法 JS 输出 |
| :--- | :--- | :--- |
| `import { type A, b } from 'm'` | 连带 `type A` 后的 `,` 一同 `Blank` | `import {          b } from 'm'` |
| `import { a, type B } from 'm'` | `Blank` 区间覆盖 `type B`（保留 `a,` 尾逗号在 ES2015+ 合法，或连带前 `,` 一起 `Blank`） | `import { a,        } from 'm'` |
| `import { type A, type B } from 'm'` | 两个条目及其间逗号均 `Blank`，保留 `import { } from 'm'` 维持模块副作用！ | `import {                } from 'm'` |
| `import type { A } from 'm'` | 整条声明 `Blank`（纯类型导入无副作用） | 全空格（保留换行） |
| `export { type A, b }` | 同 `import`，`type A,` 一起 `Blank` | `export {          b }` |
| `export type { A } from 'm'` | 整条声明 `Blank` | 全空格（保留换行） |

### 5.2 显式 `this: Type` 参数与逗号清理

| 输入 TS | 擦除策略 | 合法 JS 输出 |
| :--- | :--- | :--- |
| `function f(this: Foo) {}` | `Blank` 整个 `this: Foo` | `function f(         ) {}` |
| `function f(this: Foo, a: number) {}` | `Blank` 整个 `this: Foo,`（必须吃掉紧随逗号，避免产出 `(, a)` 语法错） | `function f(           a        ) {}` |

### 5.3 旧式尖括号断言与 ASI 防断句

在 `.ts` 模式中，若遇到跨行旧式尖括号断言或导致行首语义改变的结构，例如：

```ts
function f() {
  return <number>
    42;
}
```

如果单纯把 `<number>` 变成空格，输出为 `return         \n    42;`，JS 的自动分号插入（ASI）会在 `return` 后立刻插分号，把返回值悄悄改成 `undefined`！
- **处理策略**（对齐 `ts-blank-space`）：在检测到 `return` / `throw` / `yield` 后紧跟跨行待擦除前缀 `<Type>\nexpr` 时，通过 `EditKind::ReplaceByte` 在不改变行号的前提下插入安全括号或按规则拒绝/修补（在 `syntax-matrix.md` 中冻结具体行为，并配专项测试）。
- 同理，若两句之间原本由被擦除的语句隔开导致行首 `(`、`[`、`` ` ``、`/`、`+`、`-` 粘连到上一句（如 `const a = 1\ntype T = number\n(foo())`），需确认是否需要保留/替换一个 `;`（用 `ReplaceByte(pos, b';')` 替换原类型声明起始字节而非全部改为空格！）。
  - **关键技巧**：将整句擦除的声明（如 `type T = number;` / `interface A {}`）若原本前面上一条语句缺少分号且后一条语句以 `(` / `[` / `` ` `` / `/` / `+` / `-` 开头时，用 `;` 替换或保留原结尾 `;` 可彻底消除 ASI 误合并，且保持 100% 等长、100% 行号守恒！

### 5.4 上下文关键字纯 JS 守恒

以下词在 JS 中均不是保留字，在作为普通变量/属性/函数/参数名使用时，Parser **绝不能**误触 TS 语法分支：

- `type`：`const type = 1; type + 2;`、`type = foo();`（仅当 `type` 后同行紧跟标识符且其后为 `<` 或 `=` 时才是类型别名！）
- `interface`：`const interface = 1;`（非严格模式）或 `obj.interface`（仅当 `interface` 后同行紧跟标识符且后接 `<` / `extends` / `{` 时才是接口声明）
- `declare`：`declare();`、`const declare = 1;`（仅当 `declare` 后同行紧跟合法声明关键字或 `global`/`module`/`namespace` 时才是环境声明）
- `abstract` / `override` / `readonly` / `public` / `private` / `protected`：作为类属性/方法名出现时（如 `class C { readonly = 1; public() {} }`）必须识别为成员名而非修饰符！
- `as` / `satisfies`：`const as = 1; const satisfies = 2;`、`a\nas\nb`（`as` 和 `satisfies` 前不得有换行符 `[no LineTerminator here]`！）
- `namespace` / `module`：`namespace();`、`const module = {}; module.exports = 1;`（`module.exports` 是海量 CJS 纯 JS 代码，绝不能误判为 `UnsupportedSyntax`！仅当 `namespace`/`module` 后同行紧跟标识符/字符串且接 `{` 时才触发 TS namespace/module 判定）。
