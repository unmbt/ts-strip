# TypeScript Type-Stripping Behavioral Specification (`STRIP_RULES.md`)

> **Purpose**: Authoritative, implementation-independent behavioral specification for `unmbt/ts-strip`.  
> Every rule is defined purely as an **observable input -> output / error contract** so the library can be implemented clean-room without inspecting reference implementations.

---

## 1. Reference Baseline Metadata

| Reference | Commit SHA | Date | License | Role |
| :--- | :--- | :--- | :--- | :--- |
| `bloomberg/ts-blank-space` | `85accf4b25c6e583b44b1118bd701bb9ba173323` | 2026-12-19 | Apache-2.0 | Primary behavioral baseline for fixed-width blanking, ASI protection, arrow parenthesis shifting, and precedence/optional-chain safety rules |
| `nodejs/amaro` | `4b2dd464b7b9094bf5ab9c8bbc1155db54c05e48` | 2026-12-11 | MIT (package) / Apache-2.0 (Rust core; `swc_next_type_strip = 0.10.0`) | Node.js `--experimental-strip-types` & TypeScript 5.8 `erasableSyntaxOnly` alignment baseline |

Where `ts-blank-space` and `amaro` differ in observable behavior, both behaviors are explicitly documented alongside the target contract for `unmbt/ts-strip`.

---

## 2. Core Blanking Invariants

### 2.1 Fixed-Width Edit Primitives

Every transformation is expressed exclusively as a sequence of non-overlapping, fixed-width byte edits over the original input, ensuring `output.length == input.length` (byte-for-byte in UTF-8):

1. **Blank `[start, end)`**: Every byte in `[start, end)` is replaced with ASCII space (`0x20`), **except** `\n` (`0x0A`) and `\r` (`0x0D`), which are preserved verbatim.
2. **Blank starting with `;` on `[start, end)`**: Byte `start` is replaced with `;` (`0x3B`), and `[start + 1, end)` is blanked per Rule 1. (Precondition: byte at `start` is never `\n` or `\r`.)
3. **Blank starting with `(` on `[start, end)`**: Byte `start` is replaced with `(` (`0x28`), and `[start + 1, end)` is blanked per Rule 1. (Precondition: byte at `start` is `<`.)
4. **Blank ending with `)` on `[start, end)`**: `[start, end - 1)` is blanked per Rule 1, and byte `end - 1` is replaced with `)` (`0x29`). (Precondition: byte at `end - 1` is never `\n` or `\r`.)

### 2.2 Whitespace, Line Terminators, and Encoding

- **Preserved line terminators inside blanked spans**: Only `\n` (`0x0A`) and `\r` (`0x0D`, including lone `\r` and `\r\n`) are preserved. Unicode line separators `U+2028` and `U+2029` inside a blanked span are blanked to spaces (`0x20`).
- **Tabs (`\t`)**:
  - Leading indentation *before* a blanked statement/token is outside the blanked range and is always preserved verbatim.
  - Inside a multi-line blanked range: `ts-blank-space` replaces `\t` with space (`0x20`); `amaro` preserves `\t`.
  - **`unmbt/ts-strip` rule**: Follow `ts-blank-space` and `docs/spec/api-and-contracts.md` — replace every non-`\n`/non-`\r` byte inside `[start, end)` with `0x20`.
- **Multi-byte UTF-8 characters inside blanked spans**:
  - Each byte of a multi-byte UTF-8 sequence (e.g., `type 姓名 = "😀";` or non-ASCII type identifiers) is replaced with `0x20`.
  - Output remains 100% valid UTF-8 with identical UTF-8 byte length and identical line numbers.
  - *(Note: `ts-blank-space` and `amaro` operate on UTF-16 code units, replacing a 4-byte UTF-8 / 2-code-unit emoji with 2 spaces; `unmbt/ts-strip` operates on UTF-8 `Bytes` and replaces each byte with 1 space per `docs/spec/api-and-contracts.md`.)*
- **Pure JS Identity**: When no edits are required, the output is byte-for-byte identical to the input (zero-copy fast path).

### 2.3 Comments, BOM, and Hashbang

- **Comments outside blanked spans**: Preserved verbatim. This includes:
  - Leading comments/JSDoc immediately before a blanked declaration: `/** @doc */\ninterface I {}` -> `/** @doc */\n              `.
  - Inline comments immediately before a blanked declaration or generic: `/**/declare enum E {}` -> `/**/                 `; `foo/**/<T>()` -> `foo/**/   ()`.
  - Trailing comments immediately after a blanked type annotation or assertion: `let x /**/: number/**/ = 1!;` -> `let x /**/        /**/ = 1 ;`; `foo as string/*trailing*/` -> `foo;         /*trailing*/`.
- **Comments inside blanked spans**: Blanked along with the enclosing span (preserving `\n`/`\r`). Examples:
  - `foo</*<*/boolean/*>*/>()` -> `foo                   ()`.
  - `import { type A /**/, b } from "m"` -> `import {              b } from "m"` (the comment lies between `A` and the erased comma `,`).
  - `(a: T/*c1*/)/*c2*/:\n any => 1` -> `(a   /*c1*/         \n   ) => 1` (`/*c1*/` precedes `)` so it is preserved; `/*c2*/` is between `)` and `:` so it is blanked during paren shifting).
- **Comments and string/template literals**: TS-like keywords inside comments, strings, regexes, or non-interpolated template text are never modified.
- **UTF-8 BOM (`0xEF 0xBB 0xBF`)**:
  - `amaro` strips a leading BOM (so `#!` after BOM stays valid JS).
  - **`unmbt/ts-strip` rule** (per `docs/spec/api-and-contracts.md`): Preserve the 3 leading BOM bytes untouched to maintain strict byte-length identity, and begin lexing at byte offset `3`.
- **Hashbang (`#!...`)**: At byte `0` (or immediately following a leading BOM), skip from `#!` through the end of the first line (exclusive of `\n`/`\r`), preserving it verbatim.

---

## 3. Statement & Declaration Blanking

For every blanked statement/declaration below, the blanked span starts at the first byte of the statement (including leading `export` / `default` / `declare` / decorators on ambient declarations, **excluding** leading whitespace and leading comments) and ends at the last byte of the statement (**including** its own trailing `;` if present, **excluding** any separate following empty statement `;`).

Whether the first byte of the blanked span is replaced with `;` instead of space is governed by **Section 5.1 (Statement ASI Protection)**.

### 3.1 `interface` Declarations

- Forms:
  - `interface Foo { ... }`
  - `interface Foo<T extends U = V> extends Bar<T>, Baz { ... }`
  - `export interface Foo { ... }`
  - `export default interface Foo { ... }`
  - `declare interface Foo { ... }` / `export declare interface Foo { ... }`
- Behavior: Blank entire declaration from first keyword through closing `}`.
- **Pure JS guards (MUST NOT blank)**:
  - `interface` as variable, parameter, property, or expression (`const interface = 1`, `obj.interface`, `interface()`).
  - `interface` followed by a line terminator before the identifier (`interface\nFoo` is NOT an interface declaration; `[no LineTerminator here]` applies after `interface`).
  - `interface` followed by an identifier that is NOT followed by `<`, `extends`, or `{`.

### 3.2 `type` Alias Declarations

- Forms:
  - `type Name = Type;`
  - `type Name<T> = Type` (with or without `;`)
  - `export type Name<T> = Type;`
  - `declare type Name<T> = Type;` / `export declare type Name<T> = Type;`
- Behavior: Blank entire declaration from first keyword through end of `Type` and optional trailing `;`.
- **Pure JS guards (MUST NOT blank)**:
  - `type` followed by a line terminator before the alias name (`type\nFoo = 1` is NOT a type alias; `[no LineTerminator here]` applies after `type`).
  - `const type = 1;`, `type = 2;`, `type();`, `type + 1;`, `obj.type`.
  - Valid trigger: `type` in statement position (or after `export` / `declare`), followed on the **same line** by an identifier (note: contextual keywords like `type type = 1`, `type async = 1`, `type from = 1` are valid alias names), followed by `<` (type params then `=`) or `=`.

### 3.3 `declare` Ambient Declarations

- Forms (all optionally prefixed with `export` and/or `default`, and for `declare class` optionally prefixed with decorators like `@(fn as any) declare class D {}`):
  - `declare var/let/const ...;` (and `declare using` / `declare await using`)
  - `declare function ...;` / `declare async function ...;`
  - `declare class ... { ... }` / `declare abstract class ... { ... }`
  - `declare enum E { ... }` / `declare const enum E { ... }`
  - `declare namespace N { ... }` / `declare namespace A.B.C { ... }`
  - `declare module "string-literal" { ... }` (ambient module declaration / augmentation)
  - `declare module "string-literal";` (shorthand ambient module without braces)
  - `declare global { ... }`
  - `declare interface ... { ... }` / `declare type ... = ...;`
- Behavior: Blank the **entire** declaration (including any decorators attached to `declare class`, any nested `import =` or `export =` inside `declare module "pkg" { ... }` / `declare namespace N { ... }`, and optional trailing `;`).
- **Rejected form**:
  - `declare module Identifier { ... }` and `export declare module Identifier { ... }` (identifier-named `module`, NOT a string literal): **REJECT (`UnsupportedSyntax`)**! Both `ts-blank-space` and `amaro` reject deprecated identifier-named `module` declarations even when prefixed with `declare`.
- **Pure JS guards (MUST NOT blank)**:
  - `declare` followed by a line terminator before the next keyword (`declare\nconst x = 1` is NOT an ambient declaration; `[no LineTerminator here]` applies after `declare`).
  - `declare()`, `const declare = 1`, `declare = 2`, `obj.declare`.

### 3.4 Non-`declare` `namespace` Declarations

- **Instantiated namespaces** (contain any runtime value, statement, or non-erased construct): **REJECT (`UnsupportedSyntax`)**. Examples:
  - `namespace A { 1; }`
  - `namespace B { globalThis; }`
  - `namespace C { export let x = 1; }`
  - `namespace D { declare let x; }` (rejected by `ts-blank-space` because `declare` inside a non-ambient namespace is treated as instantiated)
  - `namespace E { export type T = any; 2; }`
  - `namespace F { export namespace Inner { 3; } }`
  - `namespace G.H { 4; }`
  - `namespace I { export import X = E.T; }`
  - `namespace J { {} }` / `namespace K { ; }`
- **Non-instantiated (empty or type-only) namespaces**:
  - Examples:
    - `namespace Empty {}`
    - `namespace TypeOnly { type A = string; export type B = A | number; export interface I {} export namespace Inner { export type C = B; } }`
    - `namespace My.Internal.Types { export type Foo = number; }`
  - **Both `ts-blank-space` and `amaro` ACCEPT and BLANK** empty / type-only `namespace` declarations (recursive over nested `namespace`, containing only `type` aliases, `interface` declarations, and nested non-instantiated `namespace` declarations).
  - **Reference divergence on unexported `import X = A.B` inside a non-instantiated namespace**:
    - `ts-blank-space`: accepts and blanks `namespace With.Imports { import Types = My.Internal.Types; export type Foo = Types.Foo; }` (only rejects `export import`).
    - `amaro`: **rejects** `import Types = My.Internal.Types;` inside a non-`declare` namespace with `UnsupportedSyntax` (matching `tsc --erasableSyntaxOnly`).
  - **`unmbt/ts-strip` rule**:
    - Blank empty and strictly type-only `namespace` declarations (`type`, `interface`, nested type-only `namespace`).
    - Reject any non-`declare` `namespace` containing runtime statements, `;`, `export import =`, `declare ...`, or value declarations. (To pass `amaro` tests and `erasableSyntaxOnly`, reject `import X = A.B` inside non-`declare` namespaces; note `ts-blank-space`'s `namespaces.ts` fixture has one test with unexported `import X = A.B` inside a namespace — document/align in test suite as needed.)
- **Pure JS guards (MUST NOT trigger)**:
  - `const namespace = 1`, `namespace()`, `namespace\nFoo {}` (`[no LineTerminator here]` after `namespace`), `obj.namespace`.

### 3.5 Function Overload Signatures

- Forms: `[export] [default] [async] function [*] [name][<TypeParams>](Params)[: ReturnType];` (no `{` body; terminated by `;` or ASI).
- Behavior: Blank entire signature from first keyword through `;` (or end of return type / `)` if ASI-terminated).
- Note on statement ASI: In `ts-blank-space`, non-`declare` function overload signatures are blanked cleanly without forcing a leading `;` (since in valid TS they are immediately followed by another `function` overload or the `function` implementation). Ambient `declare function f()` **does** receive leading `;` if `semicolon_needed` is true (e.g., `foo\ndeclare function f()\n(1);` -> `foo\n;                   \n(1);`).

### 3.6 Ambient, Abstract, Overload, and Index Class Members

Inside a `class` body, the following members are blanked **in full** (with leading `;` if `semicolon_needed` is true, because the next class member may start with `[computed]` or `*generator`):

- **Abstract property**: `abstract prop?: T;`, `public abstract readonly prop: T;`
- **Ambient property**: `declare prop: T;`, `declare static prop: T;`
- **Abstract method / getter / setter**: `abstract method<T>(x: T): R;`, `abstract get x(): T;`, `abstract set x(v: T);`
- **Method / constructor / private-method overload signature** (no `{` body):
  - `method(x: string): string;`
  - `public async method(x: number): Promise<number>;`
  - `constructor(x: string);`
  - `#foo(bar: string): string;`
- **Index signature**:
  - `[key: string]: any;`
  - `readonly [key: number]: string;`
  - `static [key: string]: unknown;`

---

## 4. ESM Import / Export Rules & Empty ESM Marker Rules

### 4.1 Whole-Statement Type-Only Imports & Exports

Blanked in full (with leading `;` if `semicolon_needed` is true):

| Form | Behavior |
| :--- | :--- |
| `import type Foo from "m";` | Blank entire statement (including import attributes `with { ... }` / `assert { ... }` and `;`) |
| `import type { A, B as C } from "m";` | Blank entire statement |
| `import type * as Ns from "m";` | Blank entire statement |
| `export type { A, B };` | Blank entire statement |
| `export type { A, B } from "m";` | Blank entire statement (including import attributes and `;`) |
| `export type * from "m";` | Blank entire statement |
| `export type * as Ns from "m";` | Blank entire statement |
| `export type Alias<T> = ...;` | Blank entire statement |
| `export interface I { ... }` | Blank entire statement |
| `export default interface I { ... }` | Blank entire statement |
| `export declare ...` / `export default declare ...` | Blank entire statement |

**Pure JS guards for `import type` (MUST NOT blank)**:
- `import type from "m";` — default import of binding named `type`!
- `import type, { a } from "m";` — default import of `type` plus named import `a`!
- `import type, * as ns from "m";` — default import of `type` plus namespace `ns`!
- **Disambiguation rule**: After `import type`, it is a type-only import IFF the next token is:
  - `{` (`import type { ... }`)
  - `*` (`import type * as ...`)
  - An identifier (not `from`) followed by `from` (`import type Foo from "..."`)
  - *(If followed by `<ident> =`, it is `import type X = ...` -> **REJECT** per Section 4.4.)*

### 4.2 Inline `type` Specifiers in Named Imports/Exports & Comma Cleanup

Inside `import { ... } from "m"`, `export { ... }`, and `export { ... } from "m"`:

- **Type-only specifier forms**:
  - `type A`
  - `type A as B`
  - `type "string-name" as B` (imports & re-exports)
  - `type A as "string-name"` (exports)
  - `type "a" as "b"` (re-exports)
  - `type type` / `type type as B` / `type as` / `type as as B`
- **Pure JS guards inside `{ ... }` (MUST NOT blank)**:
  - `{ type }` — value import/export of identifier `type`.
  - `{ type as foo }` — value import/export of `type` aliased to `foo`.
  - `{ type as "foo" }` — value export of `type` aliased to `"foo"`.
  - **Exact disambiguation rule**: A leading `type` token in a specifier is a type-only modifier IFF:
    1. The token immediately after `type` is NOT `,` and NOT `}`, AND
    2. If the token immediately after `type` is `as`, then the token after `as` IS `,`, `}`, or another `as` (`type as`, `type as as foo`). Otherwise (`type as foo`), `type` is the imported/exported value name!
  - **Import attributes guard**: `import data from "./a.json" with { type: "json" };` and `assert { type: "json" }` — `type` inside import attributes is an attribute key, NEVER blanked.
- **Exact comma cleanup rule**:
  - For each type-only specifier `e`, scan forward from `e.end` (skipping whitespace and comments) to check if the next token is `,`.
  - If the next token IS `,`: blank `[e.start, comma.end)` (inclusive of the comma and any intervening whitespace/comments).
  - If the next token is NOT `,` (i.e., `}` follows): blank `[e.start, e.end)`.
- **Observable examples**:
  - Leading: `import { type A/**/, B } from "m"` -> `import {             B } from "m"`
  - Middle: `import { A, type B, C } from "m"` -> `import { A,         C } from "m"`
  - Trailing (no trailing comma): `import { A, type B } from "m"` -> `import { A,        } from "m"` (trailing comma after `A` is valid ES2015+)
  - Trailing (with trailing comma): `import { A, type B, } from "m"` -> `import { A,         } from "m"`
  - **All specifiers type-only**: `import { type A, type B } from "m"` -> `import {                } from "m"` — **MUST preserve `import { } from "m"`** so module side effects still execute!
  - Default + type-only named: `import Def, { type A } from "m"` -> `import Def, {        } from "m"` (valid ES2015+)
  - Exports: `export { C, type T, C as "🙂" }` -> `export { C,         C as "🙂" }`; `export { type T }` -> `export {        }`

### 4.3 Empty ESM Marker Rule (`export {};`)

- **Neither `ts-blank-space` nor `amaro` injects `export {};`** when all `import`/`export` statements in a file are erased (e.g., `import type { A } from "./m";\nexport type { A };` produces only whitespace / ASI `;` — NO synthesized `export {};`).
- Synthesizing `export {};` would violate fixed-width / byte-offset conservation.
- *(Note: `export { type A };` naturally leaves `export {        };`, which remains an ESM syntax marker without injecting any characters.)*

### 4.4 CJS / Namespace `import =` and `export =` / `export as namespace`

- `import x = require("...")` -> **REJECT (`UnsupportedSyntax`)**
- `import type x = require("...")` -> **REJECT (`UnsupportedSyntax`)** *(both `ts-blank-space`, `amaro`, and `tsc --erasableSyntaxOnly` reject this outside ambient blocks)*
- `export import x = ...` / `export import type x = ...` -> **REJECT (`UnsupportedSyntax`)**
- `import x = A.B` / `import type x = A.B` (outside ambient `declare` blocks) -> **REJECT (`UnsupportedSyntax`)** *(see Section 3.4 for the minor `ts-blank-space` vs `amaro` nuance inside type-only namespaces)*
- `export = expr` -> **REJECT (`UnsupportedSyntax`)**
- `export default expr` -> **KEEP** `export default` and strip types inside `expr`.
- `export as namespace Foo;` (ambient UMD global export): ambient-only declaration with no runtime emit -> blank statement (or reject if unsupported; blanking as an ambient declaration is safe and matches `.d.ts` / TS semantics).

---

## 5. ASI Protection, Parenthesis Shifting, Precedence & Optional-Chain Rules

This section captures **every** structural repair and safety rejection required so that fixed-width blanking never silently alters JavaScript runtime semantics or produces a `SyntaxError`.

### 5.1 Statement-Level ASI Semicolon Insertion (`semicolon_needed`)

When a statement/declaration is blanked between two runtime statements, erasing it can cause the following line's leading `(`, `[`, `` ` ``, `/`, `+`, `-`, `*` to attach to the preceding un-semicoloned statement (e.g. `foo\ntype x = 1;\n(1);` -> `foo\n\n(1);` = `foo(1)`!).

**State machine**:
- Maintain a boolean `semicolon_needed` per statement list (top-level script/module, block `{ ... }`, switch case body, class member list):
  - Initialize `semicolon_needed = false` at file start and **reset `semicolon_needed = false` upon entering any function / method / constructor / getter / setter / arrow block body** (restore outer value on exit).
  - After processing a **non-blanked (runtime JS)** statement or class member ending at byte `end`: set `semicolon_needed = (input[end - 1] != ';')`.
  - When a statement/declaration is **blanked**:
    - If `semicolon_needed == true`: **Blank starting with `;`** (`;          `).
    - If `semicolon_needed == false`: **Pure blank** (`           `).
- **Control-flow single-statement body rule**:
  - When a blanked statement is the sole body of `if (...)`, `else`, `for (...)`, `while (...)`, `do`, `with (...)`, or a labeled statement (e.g. `if (true)\n type foo = [];\n console.log('f3');`):
    - It **MUST** be blanked **starting with `;`** (`;             `) so it becomes an `EmptyStatement` `;` and does NOT swallow `console.log('f3')` into the `if`!
- **Directive prologue preservation (`"use strict"`)**:
  - Because `semicolon_needed` starts `false` at file start and at function-body start, a type declaration *preceding* `"use strict"` (e.g. `interface I {}\n"use strict"`) is blanked to **pure spaces** (no `;`), preserving `"use strict"` as a valid directive prologue!
  - *(Difference: `amaro` emits a leading `;` even at file start on `type`/`interface`/`import type`, whereas `ts-blank-space` only emits `;` when `semicolon_needed` is true, thereby preserving `"use strict"` after a leading type declaration. `unmbt/ts-strip` follows `ts-blank-space`.)*
- **Directive prologue change hazard (`'use strict' as any;`)**:
  - In TS, `'use strict' as any;` at directive prologue position is NOT a directive; blanking `as any` would turn it into a `"use strict"` directive!
  - `amaro` rejects `'use strict' as any;` (as `InvalidSyntax` / `DirectivePrologueChange`). `ts-blank-space` does not error on it.
  - **`unmbt/ts-strip` rule**: Documented edge case — check if a string literal expression statement in directive prologue position has a direct `as`/`satisfies` assertion; rejecting it (or matching `amaro`) prevents silent strict-mode activation.

### 5.2 Trailing `as T` / `satisfies T` ASI Hazard

When an `as T` or `satisfies T` assertion ends a statement or class field initializer that has **no** explicit trailing `;`, blanking it can fuse the next line's `(`, `[`, `` ` ``, etc. onto the asserted expression:

```ts
foo as string/*trailing*/
(1);
// MUST become:
foo;         /*trailing*/
(1);

foo satisfies string/*trailing*/
[0];
// MUST become:
foo;                /*trailing*/
[0];

let car = 1 as number/*trailing*/
(1);
// MUST become:
let car = 1;         /*trailing*/
(1);

class C {
    f = 1 as number/*trailing*/
    ["method"]() {}
}
// MUST become:
class C {
    f = 1;         /*trailing*/
    ["method"]() {}
}
```

Contrast with non-statement-ending continuation (NO `;` inserted):
```ts
foo satisfies string/*trailing*/
+ "";
// MUST become:
foo                 /*trailing*/
+ "";
```

- **Exact rule**: When blanking an `as T` / `satisfies T` span `[expr.end, assertion.end)`:
  - If `assertion.end == enclosing_statement.end` AND the byte at `assertion.end` is NOT `;` (statement terminated by ASI, not explicit `;`):
    - **Blank starting with `;`** on `[expr.end, assertion.end)`.
    - Note: Because `as` and `satisfies` forbid a preceding line terminator (`[no LineTerminator here]`), `input[expr.end]` is guaranteed not to be `\n` or `\r`.
  - Otherwise: **Pure blank** on `[expr.end, assertion.end)`.

### 5.3 Class Member Modifiers & Contextual Field Name ASI Hazards

#### 5.3.1 Erasing Leading Modifiers Before `[`, `*`, `in`, `instanceof`

When a class member is preceded by an un-semicoloned member (`semicolon_needed == true`), erasing leading TS modifiers (`public`, `private`, `protected`, `readonly`, `override`) can expose a token that attaches to the previous field's initializer:

```ts
class C {
    g = 2
    public ["computed-field"] = 1       // -> ;      ["computed-field"] = 1
    h = 3
    public ["computed-method"]() {}     // -> ;      ["computed-method"]() {}
    i = 4
    private *generator() {}             // -> ;       *generator() {}
    k = 6
    private in = 1                      // -> ;       in = 1
    l = 7
    readonly instanceof: number         // -> ;        instanceof        
    m = 8
    public in() {}                      // -> ;      in() {}
    n = 9
    protected instanceof() {}           // -> ;         instanceof() {}
}
```

- **Exact rule**:
  - Applies when `semicolon_needed == true`, AND the **very first** modifier of the member is an erased TS modifier (NOT `static`, `async`, `accessor`, or `@decorator`, since those remain in output and already block ASI — e.g. `f = 1\nstatic readonly ["x"] = 1` -> `f = 1\nstatic          ["x"] = 1`, NO `;`!), AND the member is:
    1. A computed property/method `[expr]`, OR
    2. A generator method `*name()`, OR
    3. A property/method whose unquoted identifier name is `in` or `instanceof`.
  - Replace the first byte of that first erased modifier with `;` and blank the rest of that modifier.
  - When the previous member ended with `;` (`semicolon_needed == false`), pure blank (no `;`).

#### 5.3.2 Uninitialized Class Fields Named `get`, `set`, or `static`

When a class field has **no initializer** (`= expr`), its name is an **unquoted identifier** `get`, `set`, or `static`, and it has a postfix `?`, `!`, or `: Type` being erased, blanking the annotation would turn the field into a modifier for the next member!

```ts
class C {
    get?                    // -> get;
    a() {}
    set!: number            // -> set;        
    b(v) {}
    static: number          // -> static;       
    c() {}
    static get?: number     // -> static get;        
    d() {}
}
```

- **Exact rule**:
  - If a class property has NO `= initializer`, its name is unquoted identifier `get`, `set`, or `static`, and it has `?`, `!`, or `: Type`:
    - Blank the **first** erased postfix span (`?`, `!`, or `: Type`) **starting with `;`** (replacing `?`, `!`, or `:` with `;`), and pure-blank any remaining `: Type`.
  - **Non-trigger cases** (no `;` needed):
    - Has an initializer: `get = 1 as number\na() {}` (handled by Section 5.2 if applicable, not this rule).
    - Quoted name: `"set"?: number\nc() {}` -> `"set"         \nc() {}`.
    - `async?: number\nb() {}` -> `async         \nb() {}` (in JS, `async` cannot have a line terminator before a method name).

### 5.4 Arrow Function & Generic Function Parenthesis Shifting Rules

#### 5.4.1 Multi-Line Type Parameters `<...>` Before `(` (Shift `(` to `<`)

ECMAScript forbids a line terminator after `async` before arrow parameters (`async [no LineTerminator here] (...) =>`), and triggers ASI after `return`, `throw`, `yield` before a newline (`return\n(...) => ...`).

```ts
const b = async <
    T
>/**/(/**/v: T) => {};
// MUST become:
const b = async (
     
 /**/ /**/v   ) => {};

function f() {
    return <T>
        (v: T) => v;
}
// MUST become:
function f() {
    return (  
         v   ) => v;
}

function* g() {
    yield <T>
        (v: T) => v;
    throw <T>
        (v: T) => v;
}
// MUST become:
function* g() {
    yield (  
         v   ) => v;
    throw (  
         v   ) => v;
}
```

- **Exact rule**:
  - On any function-like construct (arrow function, function declaration/expression, method) that has type parameters `<...>`:
  - Check whether there is **any** `\n` (`0x0A`) or `\r` (`0x0D`) anywhere between the `<` byte and the opening `(` byte of the parameter list.
  - If **yes**:
    1. **Blank starting with `(`** on `[lt_pos, gt_end)` (replaces `<` with `(`, blanks everything through `>`).
    2. **Pure blank** on `[open_paren_pos, open_paren_pos + 1)` (blanks the original `(`).
  - If **no** (single-line `<T>(`):
    1. **Pure blank** on `[lt_pos, gt_end)`.
    2. Keep the original `(` in place.

#### 5.4.2 Multi-Line Arrow Function Return Type Before `=>` (Shift `)` to End of Return Type)

ECMAScript forbids any line terminator between `)` and `=>` in an arrow function (`ArrowParameters [no LineTerminator here] =>`).

```ts
const g = (a: string): Array<
    string
> => [a];
// MUST become:
const g = (a                 
          
) => [a];

()
: any => 1
// MUST become:
( 
    ) => 1

(a, b, c: D = [] as any/*c1*/)/*c2*/:
any => 1
// MUST become:
(a, b, c    = []       /*c1*/        
  ) => 1
```

- **Exact rule**:
  - On an **arrow function** with a return type `: ReturnType`:
  - Check whether there is **any** `\n` (`0x0A`) or `\r` (`0x0D`) between the end of the parameter list (before/at `)`) and the `=>` token.
  - If **yes**:
    - **Blank ending with `)`** on `[close_paren_pos, return_type_end)`:
      - Blanks the original `)`, any whitespace/comments between `)` and `:`, the `:`, and `ReturnType` up to `return_type_end - 1` (preserving `\n`/`\r`).
      - Replaces byte `return_type_end - 1` with `)`.
  - If **no** (single-line `): ReturnType =>`):
    - **Pure blank** on `[colon_pos, return_type_end)`.

### 5.5 Legacy Prefix Angle-Bracket Type Assertions (`<T>expr`)

- **BOTH `ts-blank-space` AND `amaro` REJECT all legacy prefix type assertions `<T>expr` as `UnsupportedSyntax`** (e.g., `let x = <string>"test";`, `return <const>\n[];`, `() => <any>{};`, `(() => <any>{ p: null }.p ?? 1);`).
- Reason: Fixed-width erasure cannot universally repair cases like `() => <any>{ p: a }.p ?? b` (where `{}` becomes a block body) or `return <const>\n[]` without injecting non-whitespace JavaScript or shifting offsets.
- **`unmbt/ts-strip` rule**: **REJECT (`UnsupportedSyntax`)** with message suggesting `expr as T` instead.
- **Disambiguation**: `<T>(x: T) => x` (and `<T,>(x: T) => x`, `<const T>(x: T) => x`) is a **generic arrow function**, NOT a prefix type assertion — erase `<T>` per Section 5.4.1 / Section 6.4! Only when `<...>` in prefix expression position is NOT followed by `(...) [: Ret] =>` is it a legacy prefix type assertion -> reject!

### 5.6 Binary Operator Precedence & `??` Mixing Hazards on `as` / `satisfies`

Erasing `as T` or `satisfies T` (or chained assertions `expr as A as B` / `expr satisfies A as B`) can silently alter operator grouping or produce invalid JavaScript when no parentheses surround the asserted binary expression.

#### Precedence Table (Highest to Lowest)

| Level | Operators | Associativity |
| :---: | :--- | :--- |
| 15 | `**` | **Right-associative** |
| 14 | `*`, `/`, `%` | Left |
| 13 | `+`, `-` | Left |
| 12 | `<<`, `>>`, `>>>` | Left |
| 11 | `<`, `<=`, `>`, `>=`, `instanceof`, `in` | Left |
| 10 | `==`, `!=`, `===`, `!==` | Left |
| 9 | `&` | Left |
| 8 | `^` | Left |
| 7 | `\|` | Left |
| 6 | `&&` | Left |
| 5 | `\|\|` | Left |
| 4 | `??` | Left |

#### Rule A — Higher-Precedence or Right-Associative Next Operator

Given an assertion chain `baseExpr as T1 ... as Tn` (or `satisfies`), where unwrapping all nested `as`/`satisfies` yields an unparenthesized binary expression `left OP1 right`, and the next non-trivia token immediately after the assertion chain is a binary operator `OP2`:

- If `prec(OP2) > prec(OP1)`: **REJECT (`UnsupportedSyntax`)**.
  - Examples: `1 + 1 as number / 2`, `1 + 1 as any as number * 2`, `1 + 1 satisfies number * 2`, `1 >> 1 as number + 2`, `1 + 1 as unknown /* comment */ / 2`, `a < b as unknown << c`, `1 + 2 as T * 3 + 4`.
- If `prec(OP2) == prec(OP1)` AND (`OP1 == "**"` OR `OP2 == "**"`): **REJECT (`UnsupportedSyntax`)**.
  - Example: `1 ** 1 as unknown ** 2`.
- Otherwise (`prec(OP2) < prec(OP1)`, equal-precedence left-associative, parenthesized `(1 + 1 as number) * 2`, or non-binary base `1 as number * 2`): **SAFE TO ERASE**.
  - Examples: `1 * 1 as number + 2`, `1 + 1 as number + 2`, `1 + 1 as number === 2`, `1 + 1 as number >> 2`, `a & b as any & T` (`& T` is part of the type, not `OP2`), `a | b as unknown | T` (`| T` is part of the type, not `OP2`).

#### Rule B — Unparenthesized `??` Mixed with `&&` or `||`

JavaScript forbids mixing `??` with `&&` or `||` without parentheses. If an `as`/`satisfies` assertion chain separates `??` from `&&` or `||` without enclosing parentheses, erasing it produces a `SyntaxError` -> **REJECT (`UnsupportedSyntax`)**:

- `a ?? b as any || 2` -> REJECT
- `a ?? b as any && 2` -> REJECT
- `a || b as any ?? 2` -> REJECT
- `a && b as any ?? 2` -> REJECT
- `a ?? b satisfies any || 2` -> REJECT
- `a ?? b as any as unknown && 2` -> REJECT
- `a ?? b as T && c || d` -> REJECT
- Contrast (safe): `a ?? b as unknown ?? c`, `a && b as unknown || c`, `a || b as unknown && c` -> SAFE TO ERASE.

### 5.7 Instantiation Expression Ending an Optional Chain

In TypeScript, a type argument list on a non-call expression (`a?.b<T>`) **ends** the optional chain, meaning `a?.b<T>.c` evaluates as `(a?.b).c` (throwing when `a` is nullish) rather than `a?.b.c` (short-circuiting to `undefined`). Erasing `<T>` alone would silently change semantics or produce invalid JS (`a?.b<T>.c = 1`, `` a?.b<T>.c`` ``).

- **REJECT (`UnsupportedSyntax`)** whenever a non-optional `.prop`, `.#priv`, or `[elem]` access immediately follows an instantiation expression `base<T>` whose `base` (after unwrapping any postfix `!` non-null assertions) is an optional chain (`a?.b`, `a?.[0]`, `a?.(0)`, `a?.b.c`):
  - Rejected: `a?.b<T>.c;`, `a?.b<T>\n[c];`, `a?.b<T>.c();`, `a?.[0]<T>.c;`, `a?.(0)<T>.c;`, `a?.b.c<T>.d;`, `a?.b!<T>.c;`, `a?.b<T>.c = 1;`, `` a?.b<T>.c``; ``, `a?.b<T>.#c;`.
- **SAFE TO ERASE `<T>`** in all other cases:
  - `a?.b<T>;` (not followed by `.`/`[`)
  - `a?.b<T>?.c;` / `a?.b<T>?.();` (followed by `?.`, starting a new optional chain)
  - `(a?.b<T>).c;` / `(a?.b)<T>.c;` (already parenthesized)
  - `a.b<T>.c;` (not an optional chain)
  - `class C extends a?.b<T> {}` (not followed by `.`/`[`)
  - `a?.b<T>()` (call with type arguments, not an instantiation expression followed by `.`/`[`)

### 5.8 Post-Erasure Expression & Lexer Context Rules

- **Regex vs Division after erased postfix TS syntax**:
  - After erasing `as T`, `satisfies T`, `!` (non-null assertion), or `<T>` (instantiation expression type args), the parser has just finished an expression -> the next `/` MUST be lexed as **division** (`regex_allowed = false`), NEVER a regex literal!
  - Examples: `(x as number) / 2`, `x as number / 2`, `x! / 2`, `fn<T>() / 2`.
- **Non-null assertion `!` boundaries**:
  - `[no LineTerminator here]` before `!`: `a\n!b` is `a;` followed by unary `!b` (MUST NOT erase `!`).
  - Never match `!=`, `!==`, or prefix unary `!x`.
  - Valid after any postfix/primary expression: `x!.y`, `x!?.y`, `x![0]`, `fn()!`, `new (Map!)<K, V>([]!)`, `(foo!)<any>([]!)`, `x! / 2`, `x! in obj`, `x! instanceof C`, `x!` followed by `;`, `,`, `)`, `]`, `}`, newline, or EOF.
- **Type arguments in expressions & `<` disambiguation**:
  - `fn<T>(x)`, `fn?.<T>(x)` (optional call with type args), `new Map<K, V>()`, `tag<T>\`hi\``, `const f = id<number>;`, `class C extends Base<T> {}`, `foo<<T>(x: T) => number>(fn)`, `new Wrapper<<T>(x: T) => Promise<T>>(fn)`.
  - **`<<` splitting**: In `foo<<T>(x: T) => number>(fn)`, the opening `<<` MUST be scanned as two `<` tokens (outer type argument list `<`, followed by inner generic function type `<T>`), NEVER as a single left-shift `<<` token!
  - **Comparison vs generic backtrack**: `a < b && c > d` and `a < b > c` must backtrack cleanly to `<` less-than comparison when the token following the closing `>` is not a valid generic/instantiation successor (valid successors: `(`, `` ` ``, `.`, `?.`, `;`, `,`, `)`, `]`, `}`, `\n` with ASI, EOF, or comparison/equality/logical/assignment/ternary operators ONLY in unambiguous instantiation contexts — note `a < b > c` has an expression token `c` right after `>`, so it is `(a < b) > c`, NOT an instantiation expression!).

---

## 6. Class, Function, Parameter, Destructuring & Variable Rules

### 6.1 Classes (Declarations & Expressions)

- **Class-level modifiers**:
  - `abstract` -> blank (`abstract class A {}` -> `         class A {}`).
  - `declare` -> blank entire class including any leading decorators (Section 3.3).
  - `export`, `default` -> keep (unless `declare`).
  - `@decorator` -> **Stage 3 decorators**: preserve `@decorator` syntax and strip any TS syntax inside the decorator expression (`@(Object.freeze as any) class A {}` -> `@(Object.freeze       ) class A {}`, `@Object.freeze<any> export class B {}` -> `@Object.freeze     export class B {}`). *(See Section 7 for legacy vs Stage 3 decorator notes.)*
- **Type parameters**: `class C<T extends U = V>` -> blank `<...>`.
- **Heritage clauses**:
  - `extends Base<T>` -> keep `extends Base`, blank `<T>`. Also strip types inside complex `extends` expressions: `class E extends (function() {} as any) {}` -> `class E extends (function() {}       ) {}`.
  - `implements I, J<T>` -> blank entire `implements ...` clause.
- **Class member modifiers**:
  - **Erased TS modifiers**: `abstract`, `declare`, `override`, `private`, `protected`, `public`, `readonly`.
  - **Preserved JS modifiers**: `static`, `async`, `accessor` (ES Stage 3 auto-accessor — NEVER erase!), `get`, `set`, `*`, `@decorator` (strip types inside decorator expression).
  - **Contextual member-name guard (MUST NOT erase)**: If `public`, `private`, `protected`, `readonly`, `override`, `abstract`, `declare` is immediately followed by `=`, `;`, `(`, `:`, `?`, `!`, `<`, or `}`, it is the **member's own name**, NOT a modifier! (Examples: `class C { public = 1; readonly() {} override?: number; private<T>() {} }` -> keep `public`, `readonly`, `override`, `private`!)
- **Class fields / properties**:
  - Computed key `[expr]`: strip types inside `expr` before blanking `?`/`!`/`: T` (source order).
  - Definite assignment `f2!: string;` -> blank `!` and `: string`.
  - Optional `f?: number;` -> blank `?` and `: number`.
  - Typed without initializer `f: number;` -> blank `: number` -> `f        ;` (valid ES2022 field).
  - Private fields `#x: number = 1;` -> blank `: number`.
  - ASI guards for `public ["x"] = 1`, `private in = 1`, `get?\na() {}`, `set!: number\nb(v) {}`, `static: number\nc() {}`: see Section 5.3.
- **Class methods, getters, setters, private methods**:
  - Optional method `optionalMethod?(v: any) {}` -> blank `?` and `: any`.
  - Generic method `[foo<string>("") ]<T>(a: T): T {}` -> strip `<string>`, `<T>`, `: T`, `: T`.
  - Getters/setters: `get g(): any { ... }` -> blank `: any`; `set g(v: any) { ... }` -> blank `: any`.
  - Private method overloads `#foo(x: string): string;` -> blank entire overload (Section 3.6).
- **Static initialization blocks**: `static { ... }` -> strip types inside block as normal statements.

### 6.2 Constructors & Parameter Properties

- Accessibility modifiers on `constructor` (`private constructor() {}`, `public constructor() {}`, `protected constructor() {}`): blank modifier.
- Constructor overload signatures (`constructor(x: string);`): blank entire overload (Section 3.6).
- **Constructor parameter properties**: ANY parameter of `constructor(...)` having `public`, `private`, `protected`, `readonly`, or `override` -> **REJECT (`UnsupportedSyntax`)**!
  - Example: `class C { constructor(public a, private b, protected c, readonly d) {} }` -> REJECT.
  - Allowed: `class C { public a; constructor(a: number) { this.a = a; } }`.

### 6.3 Parameter Lists

Applies to function declarations, function expressions, arrow functions, class methods, object methods, constructors, getters/setters:

- **Explicit `this` parameter** (`this: Type` as the **first** parameter):
  - Blank from `this` through the end of `Type` AND any immediately following `,` (including comments/whitespace between `Type` and `,`).
  - Examples:
    - `function f(this: any) {}` -> `function f(         ) {}`
    - `function f(this: any,) {}` -> `function f(          ) {}`
    - `function f(this: T,/**/ a?: string) {}` -> `function f(         /**/ a         ) {}`
- **Optional `?` parameter**: `a?: number`, `a?`, `a?: number = 1`, `{ x }?: T`, `[x]?: T` -> blank `?`.
- **Parameter type annotation**: `a: T`, `{ a, b = x as T }: U`, `[a, b]: [number, string]`, `...args: T[]` -> strip any TS syntax inside the binding pattern (computed keys, default values) first, then blank `: T`, then strip any TS syntax inside the parameter's `= defaultExpr`.

### 6.4 Arrow Functions

- Parenthesized forms: `(x: T): R => ...`, `async (x: T): R => ...`, `(): (void | string) => {}`.
- Generic forms: `<T>(x: T): R => ...`, `<T,>(x: T) => ...`, `<const T extends U = V>(x: T) => ...`, `async <T>(x: T): Promise<T> => ...`.
- **Single-parameter unparenthesized**: `x => x`, `async x => x` (cannot carry TS annotations on the parameter or return type; strip body only).
- **Multi-line parenthesis shifting**: See Section 5.4.1 (`<T>\n(` -> `(\n `) and Section 5.4.2 (`):\nT =>` -> ` \n) =>`).
- **Ternary disambiguation**: `cond ? (a) : b` is NOT an arrow function return type! Only treat `: Type` after `(...)` as an arrow return type when followed by `=>` (with no newline between end of `Type` and `=>`).

### 6.5 Variables, Destructuring, `using`, Loops, and `catch`

- `var` / `let` / `const`:
  - `let x: number = 1;` -> blank `: number`.
  - `let x!: string;` -> blank `!: string`.
  - `let x: any, y!: string, z: any;` -> strip each declarator independently.
  - Object/array destructuring: `const { a: alias, [(k as T).x]: b = def as U }: ObjType = init as V;`
    - **NEVER** mistake object property renaming `{ a: alias }` for a type annotation! Only a `:` immediately *after* the closing `}` or `]` of a destructuring pattern is a type annotation.
- **`using` / `await using` (Explicit Resource Management)**:
  - `using r: Resource = new Resource();` -> blank `: Resource`, preserve `using` verbatim (no polyfilling!).
  - `await using r: AsyncResource = new AsyncResource();` -> blank `: AsyncResource`, preserve `await using` verbatim.
- **`for` loops**:
  - `for (const x: T of arr)`, `for (let x: T in obj)`, `for (let i: number = 0; i < n; i++)` -> blank `: T` / `: number`.
- **`catch` clause**:
  - `catch (e: unknown) {}`, `catch (e: any) {}` -> blank `: unknown` / `: any`.

---

## 7. Complete Rejection Table (`UnsupportedSyntax`) & Reference Comparison

| # | Construct | Example | `ts-blank-space` | `amaro` | `unmbt/ts-strip` Target | Legal Counter-Example (Must NOT Reject) |
| :-: | :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | `enum` / `const enum` | `enum E { A }`, `export const enum F { A = 1 }` | **Reject** | **Reject** | **Reject (`UnsupportedSyntax`)** | `declare enum E { A }`, `declare const enum F { A = 1 }`, `const enum_x = 1` |
| 2 | Instantiated `namespace` | `namespace N { export const x = 1; }`, `namespace N { ; }`, `namespace N { declare let x; }` | **Reject** | **Reject** | **Reject (`UnsupportedSyntax`)** | `declare namespace N { export const x: number; }`, `const namespace = 1`, `namespace()` |
| 3 | Non-instantiated (type-only / empty) `namespace` | `namespace Empty {}`, `namespace N { export type T = 1; export interface I {} }` | **Erase** *(also allows unexported `import X = A.B`)* | **Erase** *(rejects `import X = A.B`)* | **Erase** empty & strictly type-only `namespace`; **Reject** `import =` inside non-`declare` `namespace` (aligns with `amaro` & `erasableSyntaxOnly`) | — |
| 4 | Identifier-named `module` (incl. `declare module M {}`) | `module M {}`, `module M { export type T = 1; }`, `declare module M {}`, `export module M {}` | **Reject** | **Reject** *(default `deprecatedTsModuleAsError: true`)* | **Reject (`UnsupportedSyntax`)** | `declare module "pkg" {}`, `declare module "pkg";`, `module.exports = {}`, `const module = 1`, `namespace module { export type A = 1 }` |
| 5 | Constructor parameter properties | `constructor(public x: number) {}`, `constructor(readonly y: string) {}`, `constructor(override z: number) {}` | **Reject** | **Reject** | **Reject (`UnsupportedSyntax`)** | Class fields `public x: number;`, `private constructor() {}`, `function f(this: T) {}` |
| 6 | `import x = require(...)` & `import x = Ns.Y` (incl. `import type x = ...`) | `import fs = require("fs");`, `import type fs = require("fs");`, `import B = A.B;`, `export import B = A.B;` | **Reject** *(all top-level `import =`)* | **Reject** *(all `import =` outside `declare` blocks)* | **Reject (`UnsupportedSyntax`)** outside ambient `declare` blocks | `import =` inside `declare module "m" { ... }` / `declare namespace N { ... }` (erased with ambient block); ESM `import type { A } from "m"` |
| 7 | `export = expr` | `export = foo;` | **Reject** | **Reject** | **Reject (`UnsupportedSyntax`)** | `export default foo;` |
| 8 | Legacy prefix type assertion `<T>expr` | `const x = <string>"hi";`, `() => <any>{};` | **Reject** | **Reject** | **Reject (`UnsupportedSyntax`)** | Generic arrow `<T>(x: T) => x`; postfix `expr as string` |
| 9 | Precedence-changing `as` / `satisfies` | `1 + 1 as number / 2`, `1 ** 1 as any ** 2`, `1 >> 1 satisfies number + 2` | **Reject** | *(SWC handles / rejects)* | **Reject (`UnsupportedSyntax`)** | `1 * 1 as number + 2`, `(1 + 1 as number) * 2`, `1 as number * 2`, `a & b as any & T` |
| 10 | Unparenthesized `??` + `&&`/`\|\|` across `as`/`satisfies` | `a ?? b as any && c`, `a \|\| b satisfies any ?? c` | **Reject** | *(Invalid/Unsupported)* | **Reject (`UnsupportedSyntax`)** | `(a ?? b as any) && c`, `a ?? b as any ?? c`, `a && b as any \|\| c` |
| 11 | Instantiation expression ending optional chain | `a?.b<T>.c`, `a?.b<T>[c]`, `a?.b!<T>.c`, `a?.b<T>.#c` | **Reject** | *(Unsupported)* | **Reject (`UnsupportedSyntax`)** | `a?.b<T>;`, `a?.b<T>?.c;`, `(a?.b<T>).c;`, `(a?.b)<T>.c;`, `a.b<T>.c;` |
| 12 | Parameter decorators (legacy `experimentalDecorators` only) | `method(@dec x: number) {}`, `constructor(@dec x: number) {}` | *(Not Stage 3)* | *(depends on option)* | **Reject (`UnsupportedSyntax`)** | Stage 3 class/member decorators `@dec class C {}`, `@dec method() {}`, `@dec accessor x` (see note below) |
| 13 | Class/member decorators (`@dec class C {}`) | `@(Object.freeze as any) class A {}`, `class E { @dec field; @dec private m() {} }` | **Preserve** (strip inner TS types; erase on `declare class`) | **Preserve** by default (`decorators: true`); reject if `decorators: false` | **Note**: Align with `ts-blank-space` & `amaro` default (preserve Stage 3 class/member decorators and strip types inside them, erase on `declare class`), while rejecting legacy parameter decorators `(@dec param)` as `UnsupportedSyntax`! *(Review against ADR-002 if strict `@` rejection is desired.)* | Comments/strings containing `@foo` |
| 14 | Directive prologue change | `'use strict' as any;` at prologue start | Blanks | **Reject (`InvalidSyntax`)** | Reject (`UnsupportedSyntax` or `UnexpectedToken`) or document — prevents silently enabling strict mode | `interface I {}\n"use strict"` (MUST preserve `"use strict"`!) |
| 15 | JSX / TSX syntax | `const el = <div />;` | Only in TSX mode | Only with `parser.tsx: true` | Out of MVP scope (`StripMode::Ts` only) | `<T>(x: T) => x` (generic arrow in `.ts`) |

---

## 8. Complete TypeScript Type Syntax Grammar Summary

The type skipper must accurately consume every valid TypeScript (through TS 5.8) type construct without error, tracking nested delimiters and respecting a recursion depth limit (e.g. `512` -> `UnexpectedToken`).

### 8.1 Lexing Rules Specific to Type Context

1. **Single-byte `>` splitting**: In type/generic context, NEVER merge `>>`, `>>>`, `>=`, `>>=`, `>>>=` into multi-character tokens; emit one `>` per byte so nested generics (`Array<Array<T>>`, `Map<K, Set<V>>=`, `Foo<Bar<Baz>>`) terminate cleanly at each nesting level.
2. **Single-byte `<` splitting**: At the start of type arguments / generic types (`foo<<T>(x: T) => number>(fn)`), NEVER merge `<<` into a left-shift token; emit one `<` per byte.
3. **Comments & whitespace**: Single-line `//...`, multi-line `/*...*/`, and JSDoc `/**...*/` comments may appear anywhere between tokens inside types and are consumed as trivia (blanked with the enclosing type, preserving `\n`/`\r`).

### 8.2 Type Grammar Production Summary

- **Type Parameter List** (`<...>` on declarations/signatures/arrows):
  - `< TypeParam (, TypeParam)* [,] >`
  - `TypeParam ::= [const] [in] [out] Ident [extends Type] [= Type]` (modifiers `const`, `in`, `out` may appear before `Ident`, e.g. `const T`, `in T`, `out T`, `in out T`, `const in out T`; note `const`/`in`/`out` can also be the type parameter name itself if followed by `,`, `>`, `extends`, or `=`).
- **Type Argument List** (`<...>` on references/calls/instantiations/heritage):
  - `< Type (, Type)* >`
- **Top-Level Type (`Type`)**:
  - Function type: `[<TypeParams>] ( ParamList ) => Type`
  - Constructor type: `[abstract] new [<TypeParams>] ( ParamList ) => Type`
  - Type predicate (in return-type / function-type return position):
    - `[asserts] this [is Type]`
    - `[asserts] Ident [is Type]` (note: `asserts` / `is` are contextual — `foo(): asserts` or `foo(): is` without following identifier/type are ordinary type references!)
  - Conditional type: `UnionType [extends ExtendsType ? Type : Type]`
    - Note: `ExtendsType` does not consume a top-level conditional `?` belonging to the outer conditional, though `infer R extends Constraint` may appear inside `ExtendsType`.
- **Union & Intersection Types**:
  - Optional leading `|` or `&`! E.g. `| A | B`, `& A & B`, `(| A | B)`.
  - `UnionType ::= [|] IntersectionType (| IntersectionType)*`
  - `IntersectionType ::= [&] PrefixType (& PrefixType)*`
- **Prefix Type Operators (`PrefixType`)**:
  - `keyof PrefixType`
  - `readonly PrefixType`
  - `unique symbol` (or `unique PrefixType`)
  - `infer Ident [extends PrefixType]`
  - `typeof ImportType` / `typeof QualifiedName [TypeArgs]` (supports `typeof import("mod").Foo`, `typeof a.b.c<string>`)
- **Postfix Type Operators (`PostfixType`)**:
  - `PrimaryType ( [] | [ Type ] )*` (array types `T[]`, indexed access types `T[K]`, `T["a"]`, `T[number]`, chained `T[K][][0]`)
- **Primary Types (`PrimaryType`)**:
  - **Keywords / Primitives**: `any`, `unknown`, `never`, `void`, `undefined`, `null`, `boolean`, `number`, `string`, `symbol`, `bigint`, `object`, `this`, `intrinsic`.
  - **Literals**:
    - String literal: `'...'`, `"..."`
    - Numeric / BigInt literal: `123`, `1.5`, `0xff`, `10n`, and signed `-1`, `+1`, `-10n`, `-0x1`
    - Boolean literal: `true`, `false`
    - Template literal type: `` `text${Type}text${Type}text` `` (arbitrary nested `Type` inside `${...}`)
  - **Import type**: `import ( StringLiteral [, { with: ... } | , { assert: ... } ] ) [. QualifiedName] [TypeArgs]` (supports TS 5.3+ import attributes object literal as second argument!)
  - **Type reference**: `QualifiedName [TypeArgs]` where `QualifiedName ::= Ident (. Ident)*` (identifiers after `.` may be JS keywords like `Foo.default` or `Foo.delete`).
  - **Parenthesized type**: `( Type )` (disambiguate from function type `(Params) => Ret` via lookahead / `=>` check after matching `)`!).
  - **Tuple type**: `[ [TupleElem (, TupleElem)* [,]] ]`
    - `TupleElem ::= [...] [Label [?] :] Type [?]`
    - Labels may be any identifier or keyword (e.g. `[type: string, readonly?: boolean, ...in: number[]]`).
  - **Object type literal & Mapped type (`{ ... }`)**:
    - **Mapped type**: `{ [+|-]readonly [ Ident in Type [as Type] ] [+|-]? : Type [; | ,] }` (also without `readonly`, e.g. `{ [K in keyof T]: T[K] }`).
    - **Object type members** (separated by `;`, `,`, or newline):
      - Property signature: `[readonly] PropName [?] : Type` (where `PropName` is identifier/keyword, string literal, numeric literal, or computed `[Expr]` containing an arbitrary JS expression like `[Symbol.iterator]` or `[a + b]`).
      - Method signature: `[readonly] PropName [?] [<TypeParams>] ( ParamList ) [: Type]` (and `get PropName(): Type`, `set PropName(Param)`).
      - Call signature: `[<TypeParams>] ( ParamList ) [: Type]`.
      - Construct signature: `[abstract] new [<TypeParams>] ( ParamList ) [: Type]`.
      - Index signature: `[readonly] [ Ident : Type ] : Type`.
- **Function Type Parameter List (`ParamList`)**:
  - Comma-separated parameters (optional trailing comma):
    - `this : Type`
    - `[...] BindingName [?] [: Type]` where `BindingName` is an identifier/keyword or `{ ... }` / `[ ... ]` destructuring pattern.

### 8.3 Context-Dependent Type Termination Boundaries

| Context | Stops At (at nesting depth 0) | Special Disambiguation |
| :--- | :--- | :--- |
| `type X = Type` | `;`, newline (ASI when next token cannot continue a type, e.g. not `\|`, `&`, `?`, `extends`, `[`), `}`, EOF | Multi-line unions/intersections starting next line with `\|` or `&`, or conditional `?` / `:` continue the type |
| Variable / Property `: Type` | `=`, `;`, `,`, `)`, `]`, `}`, newline (ASI when next token cannot continue type) | In `for (const x: T of arr)` / `in obj`, stops at `of` / `in`! |
| Parameter `: Type` | `=`, `,`, `)` | Default value `= expr` is a JS expression, NOT part of the type |
| Function / Method return `: Type` | `{` (function body), `;`, `,`, `)`, `}`, newline (for overload) | `{` at the **start** of the return type is an object type literal `: { a: number } { ... }`; `{` **after** a complete type is the function body! |
| Arrow return `: Type` | `=>` | Must verify `=>` follows to distinguish from ternary `cond ? (a) : b` |
| `as Type` / `satisfies Type` | Any non-type binary operator (`+`, `-`, `*`, `/`, `%`, `**`, `==`, `!=`, `===`, `!==`, `<`, `<=`, `>`, `>=`, `<<`, `>>`, `>>>`, `&&`, `\|\|`, `??`, `^`, `in`, `instanceof`, `=`, compound assign), `;`, `,`, `)`, `]`, `}`, `:`, `?` (when NOT preceded by `extends`), newline (ASI), EOF | `&` and `\|` DO continue the type (`a & b as any & T`); `?` ONLY continues if preceded by `extends` (`x as T extends U ? X : Y`), otherwise `?` starts a JS ternary (`x as T ? a : b`)! |
| Type arguments `<Type, ...>` | `,`, `>` | Single-byte `>` splitting |
| `implements I<T>, J<U>` | `{` | Comma-separated list of `QualifiedName [TypeArgs]` |
| `catch (e: Type)` | `)` | Stops at `)` |
