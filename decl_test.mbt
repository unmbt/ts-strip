///|
test "decl: interface and type alias single-line and multi-line" {
  let s1 = "interface Foo<T> extends Bar<T> {\n  a: number;\n}\nconst x = 1;"
  let o1 = @ts_strip.strip(s1)
  inspect(
    o1,
    content="                                 \n            \n \nconst x = 1;",
  )
  let s2 = "type Deep<T> = T extends Array<infer U> ? U : never;\nconst y = 2;"
  let o2 = @ts_strip.strip(s2)
  inspect(
    o2,
    content="                                                    \nconst y = 2;",
  )
}

///|
test "decl: preserve directive prologue use strict after leading interface" {
  let s = "interface I {}\n\"use strict\";\n"
  let o = @ts_strip.strip(s)
  inspect(o, content="              \n\"use strict\";\n")
}

///|
test "decl: ASI semicolon protection between un-semicoloned statements" {
  let s = "const a = 1\ntype T = number\n(foo())"
  let o = @ts_strip.strip(s)
  inspect(o, content="const a = 1\n;              \n(foo())")
}

///|
test "decl: declare ambient declarations (var, fn, class, enum, namespace, module, global)" {
  let s =
    #|declare const x: number;
    #|declare function f<T>(a: T): T;
    #|declare abstract class C { foo(): void; }
    #|declare enum E { A, B }
    #|declare const enum CE { X = 1 }
    #|declare namespace N.M { export const z: number; }
    #|declare module "pkg" { export const p: string; }
    #|declare module "shorthand";
    #|declare global { interface Window { x: number } }
    #|const ok = 1;
  let o = @ts_strip.strip(s)
  inspect(o.has_suffix("\nconst ok = 1;"), content="true")
  inspect(o.length() == s.length(), content="true")
  // Verify lines 1-9 are blanked (only spaces and newlines)
  let lines = o.split("\n").collect()
  inspect(lines.length(), content="10")
  inspect(lines[9], content="const ok = 1;")
}

///|
test "decl: empty and type-only namespace erased; instantiated namespace rejected" {
  let ok_ns = "namespace Empty {}\nnamespace A.B { export type T = 1; export interface I {} }\nconst x = 1;"
  let o = @ts_strip.strip(ok_ns)
  inspect(o.has_suffix("\nconst x = 1;"), content="true")

  try ignore(@ts_strip.strip("namespace Bad { export const x = 1; }")) catch {
    UnsupportedSyntax(line~, col~, ..) =>
      debug_inspect((line, col), content="(1, 1)")
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected UnsupportedSyntax")
  }
}

///|
test "decl: identifier module rejected (even declare module M); module.exports preserved" {
  let js = "const module = {}; module.exports = { a: 1 };"
  inspect(@ts_strip.strip(js) == js, content="true")

  try ignore(@ts_strip.strip("declare module M {}")) catch {
    UnsupportedSyntax(line~, col~, ..) =>
      debug_inspect((line, col), content="(1, 9)")
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected UnsupportedSyntax")
  }

  try ignore(@ts_strip.strip("module M { export type A = 1; }")) catch {
    UnsupportedSyntax(line~, col~, ..) =>
      debug_inspect((line, col), content="(1, 1)")
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected UnsupportedSyntax")
  }
}

///|
test "esm: import type, export type, inline type specifiers and comma cleanup" {
  inspect(
    @ts_strip.strip("import type { A, B } from \"m\";"),
    content="                              ",
  )
  inspect(
    @ts_strip.strip("import type Foo from \"m\";"),
    content="                         ",
  )
  inspect(
    @ts_strip.strip("import type * as Ns from \"m\";"),
    content="                             ",
  )
  inspect(
    @ts_strip.strip("export type { A, B } from \"m\";"),
    content="                              ",
  )
  inspect(
    @ts_strip.strip("export type * as Ns from \"m\";"),
    content="                             ",
  )
  inspect(
    @ts_strip.strip("import { type A/**/, B } from \"m\";"),
    content="import {             B } from \"m\";",
  )
  inspect(
    @ts_strip.strip("import { A, type B, C } from \"m\";"),
    content="import { A,         C } from \"m\";",
  )
  inspect(
    @ts_strip.strip("import { A, type B } from \"m\";"),
    content="import { A,        } from \"m\";",
  )
  inspect(
    @ts_strip.strip("import { type A, type B } from \"m\";"),
    content="import {                } from \"m\";",
  )
  inspect(
    @ts_strip.strip("export { type A, b, type as, type as as c, type as d };"),
    content="export {         b,                        type as d };",
  )
}

///|
test "esm: pure JS contextual keyword guards preserved byte-for-byte" {
  let js_cases = [
    "import type from \"m\";", "import type, { a } from \"m\";", "import { type } from \"m\";",
    "import { type as foo } from \"m\";", "import data from \"./a.json\" with { type: \"json\" };",
    "const type = 1; type = 2;", "const interface = 1;", "declare(); const declare = 1;",
    "const namespace = 1; namespace();",
  ]
  for js in js_cases {
    inspect(@ts_strip.strip(js) == js, content="true")
  }
}

///|
test "decl: function overloads erased while impl kept" {
  let s =
    #|function f(x: string): string;
    #|function f(x: number): number;
    #|function f(x) { return x; }
  let o = @ts_strip.strip(s)
  inspect(
    o,
    content=(
      #|                              
      #|                              
      #|function f(x) { return x; }
    ),
  )
}

///|
test "decl: enum, const enum, import =, export = rejected" {
  for
    bad in [
      "enum E { A }", "export const enum F { A = 1 }", "import fs = require(\"fs\");",
      "import type fs = require(\"fs\");", "import X = A.B;", "export = foo;",
    ] {
    try ignore(@ts_strip.strip(bad)) catch {
      UnsupportedSyntax(..) => ()
      err => fail("unexpected error for \{bad}: \{err}")
    } noraise {
      _ => fail("expected UnsupportedSyntax for \{bad}")
    }
  }
}
