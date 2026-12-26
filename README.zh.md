# ts-strip

[![CI](https://github.com/unmbt/ts-strip/actions/workflows/ci.yml/badge.svg)](https://github.com/unmbt/ts-strip/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](./LICENSE)

[English](./README.md) | 简体中文

一个纯 MoonBit 编写的轻量级、零依赖、单趟流式 TypeScript 类型擦除（Type Stripping）库。

`ts-strip` 通过将可擦除的 TypeScript 类型语法替换为等长 ASCII 空格来输出合法 JavaScript，在无需生成和解析 SourceMap 的前提下，100% 保持原始行列号与报错堆栈对齐。

## 核心特性

- **零外部依赖、全后端支持**：纯 MoonBit 实现，同时支持 `native`、`wasm`、`wasm-gc` 与 `js` 全部四个编译目标。
- **无 AST 单趟架构**：不构造完整 AST 与全量 Token 数组，单趟递归下降扫描收集等长编辑区间并执行一次线性覆写，吞吐高、延迟极低。
- **行列号严格守恒**：擦除时 100% 保留所有 `\n`、`\r`、U+2028 与 U+2029 换行符，配合 ASI 分号防护与多行泛型箭头括号移位，V8 报错堆栈与原 `.ts` 行号 1:1 精确对齐。
- **对齐 `erasableSyntaxOnly` 标准**：严格对齐 Node.js `amaro`（`--experimental-strip-types`）、Bloomberg `ts-blank-space` 及 TypeScript 5.8 `erasableSyntaxOnly`；遇到需要生成运行时代码的语法立即显式抛出带 `(offset, line, col)` 的错误。
- **UTF-8 直通接口**：提供 `strip_utf8(Bytes)`，纯 JS 路径零拷贝直返原 `Bytes`，适合直接接入 V8 等 Native JS 引擎管线。

## 安装

```bash
moon add unmbt/ts-strip
```

在你的 `moon.pkg` 中引入：

```moonbit
import {
  "unmbt/ts-strip" @ts_strip,
}
```

## 快速上手

```moonbit
///|
fn main {
  let source =
    #|interface User {
    #|  id: number
    #|  name: string
    #|}
    #|
    #|export const greet = <T extends User>(u: T): string => {
    #|  return `Hello, ${u.name as string}!`
    #|}

  try {
    let js = @ts_strip.strip(source)
    println(js)
  } catch {
    @ts_strip.StripError::UnsupportedSyntax(message~, line~, col~, ..) =>
      println("不支持的语法（第 \{line} 行第 \{col} 列）: \{message}")
    @ts_strip.StripError::UnexpectedToken(message~, line~, col~, ..) =>
      println("解析错误（第 \{line} 行第 \{col} 列）: \{message}")
  }
}
```

在 Native JS 引擎加载管线中，推荐使用字节级接口：

```moonbit
let js_bytes : Bytes = @ts_strip.strip_utf8(ts_bytes)
```

## 语法支持范围

### 支持擦除的语法
- 变量（`var`/`let`/`const`/`using`/`await using`）、函数参数、返回值、`for`、`catch` 及解构赋值中的类型注解
- `interface`、`type` 类型别名、`declare` 环境声明（`var`/`let`/`const`/`function`/`class`/`enum`/`namespace`/`module "..."`/`global`）及空/纯类型 `namespace`
- `import type`、`export type` 及内联 `import { type Foo, bar }` / `export { type Foo, bar }`（自动清理多余逗号并保留模块副作用）
- 泛型参数与实参（`<T>`、`fn<T>(x)`、`new C<T>()`、`fn?.<T>()`、`tag<T>\`...\``、泛型箭头函数 `<T>(x: T) => x` 及 `<<`/`>>` 拆分）
- 类型断言（`as Type`、`as const`、`satisfies Type`）与非空断言（`x!`）
- 类修饰符（`public`、`private`、`protected`、`readonly`、`override`、`abstract`、`implements`）、索引签名，以及 Stage 3 `accessor` 与类/成员装饰器保留
- 函数与类方法重载签名（含私有 `#method` 重载）及显式 `this: Type` 参数
- 完整 ASI 防护（语句间 `;` 修补、尾随 `as`/`satisfies`、无初始化器 `get`/`set`/`static` 字段、多行泛型箭头括号移位）

### 显式拒绝的语法（抛出 `StripError::UnsupportedSyntax`）
需要生成运行时代码或等长擦除会破坏语义的语法将立即显式报错：
- `enum` 与 `const enum`
- 含运行时语句的非 `declare` `namespace` 以及标识符命名的 `module` 声明（含 `declare module M {}`）
- 类构造函数参数属性（`constructor(public x: number) {}`）
- `import x = require(...)`、`import x = A.B` 与 `export = ...`
- 旧式尖括号类型断言（`<T>expr`，请改用 `expr as T`）
- 旧版参数装饰器（`method(@dec x: number) {}`）
- 会改变二元运算符优先级或造成 `??` 与 `&&`/`||` 混用的 `as`/`satisfies`，以及结束可选链的实例化表达式（`a?.b<T>.c`）
- JSX / TSX（`StripMode::Ts` 不包含 JSX）

## API 概览

```moonbit
pub(all) enum StripMode {
  Ts
}

pub(all) suberror StripError {
  UnsupportedSyntax(message~ : String, offset~ : Int32, line~ : Int32, col~ : Int32)
  UnexpectedToken(message~ : String, offset~ : Int32, line~ : Int32, col~ : Int32)
}

pub fn strip(source : String, mode? : StripMode = Ts) -> String raise StripError
pub fn strip_utf8(source : Bytes, mode? : StripMode = Ts) -> Bytes raise StripError
```

## 开发与测试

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
moon bench --target native --release
```

## 开源协议

[MIT](./LICENSE)。第三方依赖与参考项目许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
