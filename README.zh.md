# ts_strip

[English](./README.md) | 简体中文

一个纯 MoonBit 编写的轻量级、零依赖、单趟流式 TypeScript 类型擦除（Type Stripping）库。

`ts_strip` 通过将可擦除的 TypeScript 类型语法替换为等长 ASCII 空格来输出合法 JavaScript，在无需生成和解析 SourceMap 的前提下，100% 保持原始行列号与报错堆栈对齐。

## 核心特性

- **零外部依赖、全后端支持**：纯 MoonBit 实现，同时支持 `native`、`wasm`、`wasm-gc` 与 `js` 编译目标。
- **无 AST 单趟架构**：借鉴 Sucrase 与 `ts-blank-space` 设计思路，不构造完整 AST，单趟递归下降扫描收集待擦除区间并执行一次线性覆写，延迟极低。
- **行列号严格守恒**：擦除时保留所有 `\n` 与 `\r` 换行符，V8 等引擎抛出的异常堆栈直接指向原始 `.ts` 行号。
- **对齐 `erasableSyntaxOnly` 标准**：与 Node.js `amaro` 及 TypeScript 官方可擦除语法规范保持一致；遇到需要生成运行时代码的语法会显式报错，绝不静默产出损坏的 JS。
- **UTF-8 直通接口**：提供 `strip_utf8(Bytes)`，便于直接接入 V8 等 Native 运行时管线，减少字符串转码开销。

## 安装

```bash
moon add unmbt/ts_strip
```

在你的 `moon.pkg` 中引入：

```json
{
  "import": [
    "unmbt/ts_strip"
  ]
}
```

## 快速上手

```moonbit
fn main {
  let source =
    #|interface User {
    #|  id: number
    #|  name: string
    #|}
    #|
    #|export const greet = <T User extends>(u: T): string => {
    #|  return `Hello, ${u.name as string}!`
    #|}

  try {
    let js = @ts_strip.strip(source)
    println(js)
  } catch {
    @ts_strip.UnsupportedSyntax(message~, line~, col~, ..) =>
      println("不支持的语法（第 \{line} 行第 \{col} 列）: \{message}")
    @ts_strip.UnexpectedToken(message~, line~, col~, ..) =>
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
- 变量、函数参数、返回值及解构赋值中的类型注解
- `interface`、`type` 类型别名及 `declare` 环境声明
- `import type`、`export type` 及内联 `import { type Foo, bar }`（自动清理多余逗号）
- 泛型参数与实参（`<T>`、`fn<T>(x)`、泛型箭头函数 `<T>(x: T) => x`）
- 类型断言（`as Type`、`satisfies Type`）与非空断言（`x!`）
- 类修饰符（`public`、`private`、`protected`、`readonly`、`override`、`abstract`、`implements`）
- 函数重载签名与显式 `this: Type` 参数

### 显式拒绝的语法（抛出 `UnsupportedSyntax`）
需要生成额外运行时代码的特性不在本库职责范围内：
- `enum` 与 `const enum`
- 带运行时实现体的非 `declare` `namespace` / `module`
- 类构造函数参数属性（`constructor(public x: number)`）
- 旧式 `import x = require(...)` 与实验性装饰器
- JSX / TSX（预留 `StripMode::Tsx` 后续扩展）

## API 概览

```moonbit
pub(all) enum StripMode {
  Ts
}

pub(all) suberror StripError {
  UnsupportedSyntax(message~ : String, offset~ : Int, line~ : Int, col~ : Int)
  UnexpectedToken(message~ : String, offset~ : Int, line~ : Int, col~ : Int)
}

pub fn strip(source : String, mode? : StripMode = Ts) -> String raise StripError
pub fn strip_utf8(source : Bytes, mode? : StripMode = Ts) -> Bytes raise StripError
```

## 开发与测试

```bash
moon check
moon test --target native
moon test --target js
```

## 开源协议

Apache-2.0
