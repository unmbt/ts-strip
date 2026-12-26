# ts-strip

[![CI](https://github.com/unmbt/ts-strip/actions/workflows/ci.yml/badge.svg)](https://github.com/unmbt/ts-strip/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](./LICENSE)

English | [简体中文](./README.zh.md)

A lightweight, zero-dependency, single-pass TypeScript type-stripping library written in pure MoonBit.

`ts-strip` strips erasable TypeScript syntax into valid JavaScript by replacing type annotations with equal-length ASCII whitespace, preserving exact line and column numbers with zero SourceMap overhead.

## Features

- **Zero Dependencies & All Backends**: Pure MoonBit implementation targeting `native`, `wasm`, `wasm-gc`, and `js`.
- **Single-Pass, AST-Free Architecture**: Scans source bytes without allocating an AST or full token array, collecting fixed-width edit spans and performing a single linear rewrite.
- **Line & Column Preservation**: Retains all `\n`, `\r`, U+2028, and U+2029 line terminators so runtime stack traces map 1:1 back to original `.ts` files, including ASI protection and multi-line generic arrow parenthesis shifting.
- **Strict `erasableSyntaxOnly` Spec**: Aligns with Node.js `amaro` (`--experimental-strip-types`), Bloomberg `ts-blank-space`, and TypeScript 5.8 `erasableSyntaxOnly`. Rejects syntax requiring runtime emit with precise `(offset, line, col)` locations.
- **UTF-8 Fast Path**: Provides `strip_utf8(Bytes)` for zero-transcoding integration with native JS engines like V8 (pure JS inputs return the original `Bytes` with zero copy).

## Installation

```bash
moon add unmbt/ts-strip
```

Import the package in your `moon.pkg`:

```moonbit
import {
  "unmbt/ts-strip" @ts_strip,
}
```

## Quick Start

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
      println("Unsupported syntax at \{line}:\{col} - \{message}")
    @ts_strip.StripError::UnexpectedToken(message~, line~, col~, ..) =>
      println("Parse error at \{line}:\{col} - \{message}")
  }
}
```

For native runtime pipelines (e.g., feeding directly into V8), use the UTF-8 byte-level API:

```moonbit
let js_bytes : Bytes = @ts_strip.strip_utf8(ts_bytes)
```

## Supported & Unsupported Syntax

### Supported (Stripped to Equal-Width Whitespace)
- Type annotations on variables (`var`/`let`/`const`/`using`/`await using`), parameters, return types, `for`, `catch`, and destructuring patterns
- `interface`, `type` aliases, ambient `declare ...` statements (`var`/`let`/`const`/`function`/`class`/`enum`/`namespace`/`module "..."`/`global`), and empty/type-only `namespace`
- `import type`, `export type`, and inline `import { type Foo, bar }` / `export { type Foo, bar }` (with comma cleanup and side-effect preservation)
- Generics (`<T>`, `fn<T>(x)`, `new C<T>()`, `fn?.<T>()`, `tag<T>\`...\``, generic arrow functions `<T>(x: T) => x`, `<<` / `>>` splitting)
- Type assertions (`as Type`, `as const`, `satisfies Type`) and non-null assertions (`x!`)
- Class modifiers (`public`, `private`, `protected`, `readonly`, `override`, `abstract`, `implements`), index signatures, and Stage 3 `accessor` / class & member decorators
- Function & method overload signatures (including private `#method` overloads) and explicit `this: Type` parameters
- ASI protections (`;` insertion on blanked declarations, trailing `as`/`satisfies`, uninitialized `get`/`set`/`static` fields, and multi-line arrow parenthesis shifting)

### Explicitly Rejected (`StripError::UnsupportedSyntax`)
Features requiring runtime code generation or unsafe fixed-width erasure raise `UnsupportedSyntax(message~, offset~, line~, col~)`:
- `enum` and `const enum`
- Instantiated `namespace` blocks and identifier-named `module` declarations (including `declare module M {}`)
- Constructor parameter properties (`constructor(public x: number) {}`)
- `import x = require(...)`, `import x = A.B`, and `export = ...`
- Legacy prefix angle-bracket assertions (`<T>expr` — use `expr as T`)
- Legacy parameter decorators (`method(@dec x: number) {}`)
- Precedence-changing `as`/`satisfies` (`1 + 1 as number / 2`, `a ?? b as any && c`) and instantiation expressions ending an optional chain (`a?.b<T>.c`)
- JSX / TSX (out of scope for `StripMode::Ts`)

## API Overview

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

## Development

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

## License

[MIT](./LICENSE). Third-party dependency and reference licenses: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
