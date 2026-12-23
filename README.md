# ts-strip

English | [简体中文](./README.zh.md)

A lightweight, zero-dependency, single-pass TypeScript type-stripping library written in pure MoonBit.

`ts-strip` strips erasable TypeScript syntax into valid JavaScript by replacing type annotations with equal-length ASCII whitespace, preserving exact line and column numbers with zero SourceMap overhead.

## Features

- **Zero Dependencies & All Backends**: Pure MoonBit implementation targeting `native`, `wasm`, `wasm-gc`, and `js`.
- **Single-Pass, AST-Free Architecture**: Inspired by Sucrase and `ts-blank-space`—scans source bytes without allocating a full AST, collecting erase spans and performing a single linear rewrite.
- **Line & Column Preservation**: Retains all `\n` and `\r` characters so runtime stack traces map 1:1 back to original `.ts` files.
- **Strict `erasableSyntaxOnly` Spec**: Aligns with Node.js `amaro` and TypeScript's `erasableSyntaxOnly` standard. Rejects syntax that requires runtime code generation rather than silently emitting broken JS.
- **UTF-8 Fast Path**: Provides `strip_utf8(Bytes)` for zero-transcoding integration with native JS engines like V8.

## Installation

```bash
moon add unmbt/ts-strip
```

Add the dependency to your `moon.pkg`:

```json
{
  "import": [
    "unmbt/ts-strip"
  ]
}
```

## Quick Start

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
    let js = @ts-strip.strip(source)
    println(js)
  } catch {
    @ts-strip.UnsupportedSyntax(message~, line~, col~, ..) =>
      println("Unsupported syntax at \{line}:\{col} - \{message}")
    @ts-strip.UnexpectedToken(message~, line~, col~, ..) =>
      println("Parse error at \{line}:\{col} - \{message}")
  }
}
```

For native runtime pipelines (e.g., feeding directly into V8), use the byte-level API:

```moonbit
let js_bytes : Bytes = @ts-strip.strip_utf8(ts_bytes)
```

## Supported & Unsupported Syntax

### Supported (Stripped to Whitespace)
- Type annotations on variables, parameters, return types, and destructuring patterns
- `interface`, `type` aliases, and `declare` statements
- `import type`, `export type`, and inline `import { type Foo, bar }` (with safe comma cleanup)
- Generics (`<T>`, `fn<T>(x)`, generic arrow functions `<T>(x: T) => x`)
- Type assertions (`as Type`, `satisfies Type`) and non-null assertions (`x!`)
- Class modifiers (`public`, `private`, `protected`, `readonly`, `override`, `abstract`, `implements`)
- Function overload signatures and explicit `this: Type` parameters

### Explicitly Rejected (`UnsupportedSyntax`)
Features requiring runtime emission are intentionally out of scope:
- `enum` and `const enum`
- Non-ambient `namespace` / `module` blocks with runtime bodies
- Parameter properties (`constructor(public x: number)`)
- Legacy `import x = require(...)` and experimental decorators
- JSX / TSX (planned for a future `StripMode::Tsx` mode)

## API Overview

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

## Development

```bash
moon check
moon test --target native
moon test --target js
```

## License

Apache-2.0
