# TypeScript `erasableSyntaxOnly` 语法处理矩阵

本矩阵作为 `ts-strip` 词法/语法扫描器的权威规范，严格对齐 **Node.js `amaro` / TypeScript `erasableSyntaxOnly` / `ts-blank-space`**。

---

## 1. 整句擦除（Statement / Declaration Blanking）

将整段区间标记为 `EditKind::Blank`（所有非 `\n`/`\r` 字节替换为 `0x20`）。

| 语法结构 | 输入示例 | 擦除行为 | 边界注意 / 反例 |
| :--- | :--- | :--- | :--- |
| `interface` 声明 | `interface Foo<T> extends Bar { a: number }` | 整句 `Blank`（含 `export interface`） | 纯 JS `const interface = 1` / `obj.interface` 不可擦除 |
| `type` 别名 | `type Id<T> = T extends string ? T : never;` | 整句 `Blank`（含 `export type A = ...`） | `const type = 1; type = 2;` 不可擦除；`type` 后需同行标识符 + `<`/`=` |
| `declare` 环境声明 | `declare const x: number;`<br>`declare function f(): void;`<br>`declare class C {}`<br>`declare enum E { A }`<br>`declare namespace N { ... }`<br>`declare module "m" { ... }`<br>`declare global { ... }` | 整句 `Blank`（含 `export declare ...`） | `declare()` 函数调用或 `const declare = 1` 不可擦除；注意 **`declare enum` 和 `declare namespace` 是合法可擦除的**！ |
| `import type` | `import type { A, B } from "./m";`<br>`import type Foo from "./m";`<br>`import type * as Ns from "./m";` | 整句 `Blank` | `import type from "./m"` 是导入名为 `type` 的默认导出（纯 JS），**不可擦除**！区分依据：`import type` 后紧跟 `{`、`*` 或标识符且再接 `from` |
| `export type` | `export type { A, B } from "./m";`<br>`export type * from "./m";`<br>`export type * as Ns from "./m";` | 整句 `Blank` | `export type A = number` 同属整句擦除 |
| 函数重载签名 | `function f(x: string): string;`<br>`function f(x: number): number;`<br>`function f(x: string \| number) { return x; }` | 无函数体 `{` 的重载签名整句 `Blank`（含 `export function f(...);` / `async function f(...);`） | 实现体 `function f(...) { ... }` 仅局部擦除类型注解 |
| 类中抽象/重载/环境成员 | `abstract foo(x: number): void;`<br>`bar(x: string): void;`<br>`declare prop: string;`<br>`[key: string]: unknown;` | 整条无函数体成员声明 `Blank` | 有方法体的重载实现保留并局部擦除 |

---

## 2. 局部擦除（Inline Span Blanking）

仅擦除类型标注、泛型或 TS 修饰符区间，完整保留运行时表达式与结构。

| 语法结构 | 输入示例 | 擦除区间 | 边界注意 |
| :--- | :--- | :--- | :--- |
| 变量与确定赋值 | `const x: number = 1;`<br>`let y!: string;` | `: number`、`!: string` | 解构 `const { a, b }: Foo = obj` 只擦除 `: Foo`，勿误把对象属性冒号 `{ a: alias }` 当作类型注解！ |
| 函数/箭头参数与返回值 | `function f<T>(a?: number, b: string = ""): boolean {}` | `<T>`、`?`、`: number`、`: string`、`: boolean` | 箭头函数 `(x: number): string => ...` 需区分对象/条件表达式 `a ? (b): c` |
| 返回类型谓词 | `function isStr(x: unknown): x is string`<br>`function assertOk(x: unknown): asserts x is Foo` | `: x is string`、`: asserts x is Foo` | `type_skip` 需完整识别 `is` 与 `asserts` |
| 泛型参数与实参 | `class Box<T = any>`<br>`fn<string, number>(x)`<br>`new Map<K, V>()`<br>`tag<T>\`hi\``<br>`const g = id<number>;` | `<T = any>`、`<string, number>`、`<K, V>`、`<T>`、`<number>` | 必须使用快照回溯区分 `a < b && c > d` 与 `a < b > c` |
| 泛型箭头函数 | `<T>(x: T) => x`<br>`<const T extends Foo,>(x: T): T => x`<br>`async <T>(x: T) => x` | `<T>`、`: T` 等 | 若 `(...)` 后不紧跟 `=>` 则回滚 |
| `as` / `satisfies` 断言 | `x as string`<br>`x as const`<br>`cfg satisfies Config` | `as string`、`as const`、`satisfies Config` | `as`/`satisfies` 前有换行时按 ASI 处理，不是类型断言；擦除后设置 `regex_allowed = false`（防止 `(x as number) / 2` 误判正则） |
| 非空断言 `!` | `x!.y`、`fn()!`、`arr[0]!` | `!` | 绝不可误伤 `!=`、`!==`、前缀逻辑非 `!x`；擦除后设置 `regex_allowed = false` |
| 类声明与成员修饰符 | `abstract class C<T> extends B<T> implements I, J`<br>`public readonly x?: number = 1;`<br>`override protected async m(): Promise<void> {}` | `abstract`、`<T>`、`implements I, J`、`public`、`readonly`、`?`、`: number`、`override`、`protected`、`: Promise<void>` | 若修饰符词后紧跟 `=`、`(`、`:`（作为字段/方法名而非修饰符，如 `class C { public = 1; readonly() {} }`），**严禁擦除**；ES Stage 3 `accessor` 字段修饰符是合法 JS，**严禁擦除** |
| 可选/确定赋值类字段 | `class C { a?: number; b!: string; }` | `?: number`、`!: string` | 注意无初始化器的普通字段 `class C { a: number; }`：擦除 `: number` 后剩 `class C { a        ; }`，仍是合法 ES2022 类字段声明（等价 `a = undefined`） |

---

## 3. 结构修补（Structural Repairs）

仅在单纯空白替换会导致非法 JS 语法或改变 ASI 语义的极少数场景下，使用精确的区间扩展或 `EditKind::ReplaceByte`（保持等长与行号守恒）。

| 场景 | 输入 TS | 处理规则 | 产出 JS |
| :--- | :--- | :--- | :--- |
| 内联 `import` 前置 `type` 条目 | `import { type A, b } from "m"` | 将 `type A,`（含后续逗号）一并 `Blank` | `import {          b } from "m"` |
| 内联 `import` 末尾 `type` 条目 | `import { a, type B } from "m"` | `Blank` 覆盖 `type B`（或连带前逗号），尾逗号在 ES2015+ 合法 | `import { a,        } from "m"` |
| 内联 `import` 全部为 `type` | `import { type A, type B } from "m"` | 擦除全部条目与中间逗号，**保留 `import { } from "m"` 维持副作用加载** | `import {                } from "m"` |
| 内联 `export` `type` 条目 | `export { type A, b }` | 同内联 `import`，清理相邻多余逗号 | `export {          b }` |
| `this: T` 后接其他参数 | `function f(this: Ctx, a: number) {}` | 连带 `this: Ctx,` 后的逗号一并 `Blank` | `function f(           a        ) {}` |
| `this: T` 为唯一参数 | `function f(this: Ctx) {}` | `Blank` 覆盖 `this: Ctx` | `function f(         ) {}` |
| 旧式 `<T>expr` 与 ASI 换行 | `return <number>\n  42` | 按 ASI 安全修补（或对齐 `ts-blank-space` 括号/修补规则），绝不让 `return` 提前插分号 | 语义等价于 `return (42)` 且行号守恒 |
| 无分号语句 + 整句擦除 + 行首 `(` / `[` | `const a = 1\ntype T = number\n(foo())` | 在擦除声明处以等长 `ReplaceByte(b';')` 阻断 ASI 粘连（若原声明已有 `;` 则保留 `;`） | `const a = 1\n;              \n(foo())` |

---

## 4. 显式拒绝的语法（必须 `raise UnsupportedSyntax`）

凡是需要生成运行时代码的 TypeScript 特性，均**严禁**转译或静默跳过，必须立即抛出 `StripError::UnsupportedSyntax(message~, offset~, line~, col~)`，其中 `offset`/`line`/`col` 指向该非法语法结构的起始关键字或起始位置。

| 拒绝语法 | 示例 | 必须抛错原因 | 合法近似反例（不得误拒） |
| :--- | :--- | :--- | :--- |
| `enum` / `const enum` | `enum Color { Red, Green }`<br>`export const enum Flags { A = 1 }` | 需要生成运行时对象/双向映射或常量内联 | `declare enum Color { Red }`（环境声明，整句擦除）；`const enum_val = 1` |
| 非 `declare` `namespace` / `module` | `namespace Foo { export const x = 1 }`<br>`module Bar { export const y = 2 }` | 需要生成运行时 IIFE 作用域对象 | `declare namespace Foo {}`、`declare module "x" {}`、`module.exports = {}`、`const namespace = 1` |
| 构造函数参数属性 | `class A { constructor(public x: number) {} }`<br>`constructor(private readonly y: string) {}`<br>`constructor(override z: number) {}` | 需要向构造函数体注入 `this.x = x` 赋值语句 | 普通类字段 `public x: number`（可擦除）；普通函数参数（不支持修饰符） |
| `import x = require(...)` | `import fs = require("fs")` | 需要生成 `const fs = require("fs")` | `import type x = ...` / `import { a } from "b"` |
| `export = ...` | `export = foo` | CommonJS 导出转译 | `export default foo` |
| 旧版实验性装饰器 | `@sealed class Foo {}`（或配置明确拒绝的非标准实验性装饰器语法） | 需生成 `__decorate(...)` 运行时辅助代码 | 注释/字符串内的 `@foo` |
| `import a = Ns.B` 命名空间别名 | `import B = A.B` | 需要生成运行时 `const B = A.B` 变量绑定 | 正常 ESM `import` |
