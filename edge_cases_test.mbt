///|
test "backtracking: nested paren assignments do not cause exponential blowup" {
  // 45 nested `(a = (b = ... = 1))` would hang without failed-offset memoization.
  let sb = StringBuilder()
  for i in 0..<45 {
    sb.write_string("(x\{i} = ")
  }
  sb.write_string("1")
  for _ in 0..<45 {
    sb.write_char(')')
  }
  sb.write_char(';')
  let src = sb.to_string()
  let out = @ts_strip.strip(src)
  inspect(out == src, content="true")
}

///|
test "backtracking: deeply nested parenthesized object types avoid quadratic blowup" {
  let sb = StringBuilder()
  sb.write_string("type T = ")
  for _ in 0..<60 {
    sb.write_string("({ a: ")
  }
  sb.write_string("number")
  for _ in 0..<60 {
    sb.write_string(" })")
  }
  sb.write_string(";\nconst ok = 1;")
  let src = sb.to_string()
  let out = @ts_strip.strip(src)
  inspect(out.length() == src.length(), content="true")
  inspect(out.has_suffix("\nconst ok = 1;"), content="true")
}

///|
test "backtracking: chained less-than comparisons avoid quadratic retries and depth overflow" {
  // 500 chained `<` comparisons (flat JS depth 1) must succeed in linear time without depth overflow.
  let sb = StringBuilder()
  sb.write_string("const r = a")
  for i in 0..<500 {
    sb.write_string(" < v\{i}")
  }
  sb.write_char(';')
  let src = sb.to_string()
  let out = @ts_strip.strip(src)
  inspect(out == src, content="true")
}

///|
test "backtracking: depth overflow fails fast without exponential hang or unstripped TS" {
  // 200 nested `(x = ...)` must fail fast with Maximum nesting depth exceeded (never hang or overflow Wasm stack)
  let sb = StringBuilder()
  for i in 0..<200 {
    sb.write_string("(x\{i} = ")
  }
  sb.write_string("1")
  for _ in 0..<200 {
    sb.write_char(')')
  }
  sb.write_char(';')
  try @ts_strip.strip(sb.to_string()) catch {
    UnexpectedToken(message~, ..) =>
      inspect(message.contains("Maximum nesting depth"), content="true")
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected depth overflow to raise UnexpectedToken")
  }

  // Across the entire depth boundary (n = 155..165), `(z: number) => z` must
  // EITHER be stripped properly OR raise Maximum nesting depth exceeded — NEVER leave `: number` unstripped.
  let mut saw_arrow_overflow = false
  for n in 155..<=165 {
    let sb2 = StringBuilder()
    for i in 0..<n {
      sb2.write_string("(x\{i} = ")
    }
    sb2.write_string("(z: number) => z")
    for _ in 0..<n {
      sb2.write_char(')')
    }
    sb2.write_char(';')
    try @ts_strip.strip(sb2.to_string()) catch {
      UnexpectedToken(message~, ..) => {
        inspect(message.contains("Maximum nesting depth"), content="true")
        saw_arrow_overflow = true
      }
      err => fail("unexpected error at n=\{n}: \{err}")
    } noraise {
      out => assert_false(out.contains(": number"))
    }
  }
  assert_true(saw_arrow_overflow)

  // Across the entire depth boundary (n = 155..165), `fn<number>(1);` must
  // EITHER be stripped properly OR raise Maximum nesting depth exceeded — NEVER leave `<number>` unstripped.
  let mut saw_generic_overflow = false
  for n in 155..<=165 {
    let sb3 = StringBuilder()
    for _ in 0..<n {
      sb3.write_char('{')
    }
    sb3.write_string("fn<number>(1);")
    for _ in 0..<n {
      sb3.write_char('}')
    }
    try @ts_strip.strip(sb3.to_string()) catch {
      UnexpectedToken(message~, ..) => {
        inspect(message.contains("Maximum nesting depth"), content="true")
        saw_generic_overflow = true
      }
      err => fail("unexpected error at n=\{n}: \{err}")
    } noraise {
      out => assert_false(out.contains("<number>"))
    }
  }
  assert_true(saw_generic_overflow)

  // Nested speculative catch chains: inner `skip_type` depth overflow must NEVER be swallowed by outer catch
  let mut saw_nested_arrow_overflow = false
  for n in 155..<=165 {
    let sba = StringBuilder()
    for i in 0..<n {
      sba.write_string("(x\{i} = ")
    }
    sba.write_string("(a): ((b: number) => string) => a")
    for _ in 0..<n {
      sba.write_char(')')
    }
    sba.write_char(';')
    try @ts_strip.strip(sba.to_string()) catch {
      UnexpectedToken(message~, ..) => {
        inspect(message.contains("Maximum nesting depth"), content="true")
        saw_nested_arrow_overflow = true
      }
      err => fail("unexpected error at n=\{n}: \{err}")
    } noraise {
      out => assert_false(out.contains("=> string"))
    }
  }
  assert_true(saw_nested_arrow_overflow)

  let mut saw_nested_generic_overflow = false
  for n in 155..<=165 {
    let sbg = StringBuilder()
    for _ in 0..<n {
      sbg.write_char('{')
    }
    sbg.write_string("const x = fn<((b: number) => string)>(1);")
    for _ in 0..<n {
      sbg.write_char('}')
    }
    try @ts_strip.strip(sbg.to_string()) catch {
      UnexpectedToken(message~, ..) => {
        inspect(message.contains("Maximum nesting depth"), content="true")
        saw_nested_generic_overflow = true
      }
      err => fail("unexpected error at n=\{n}: \{err}")
    } noraise {
      out => assert_false(out.contains("=> string"))
    }
  }
  assert_true(saw_nested_generic_overflow)

  // Conditional type error-recovery must restore self.depth without leaking across statements
  let sb4 = StringBuilder()
  for _ in 0..<60 {
    sb4.write_string("type A = T extends ((((((((((?))))))))));\n")
  }
  sb4.write_string("const ok: number = 1;")
  let out4 = @ts_strip.strip(sb4.to_string())
  inspect(out4.has_suffix("\nconst ok         = 1;"), content="true")
}

///|
test "template: nested template literal rollback and type-assertion relex preserve brace stack" {
  // Multi-level template expressions with object literals and speculative
  // paren-arrow / generic-arg rollbacks inside.
  let cases = [
    "`a${{ k: `b${(x = 1)}` }}`;", "`outer${{ a: `mid${{ b: `in${(y = 2)}` }}` }}`;",
    "const s: string = `a${{ k: `b${(x = 1) as number}` }}`;", "const t = `a${{ k: `b${f < g}` }}`;",
  ]
  for src in cases {
    let out = @ts_strip.strip(src)
    inspect(out.length() == src.length(), content="true")
  }
  inspect(
    @ts_strip.strip("const s: string = `a${{ k: `b${(x = 1) as number}` }}`;"),
    content="const s         = `a${{ k: `b${(x = 1)          }` }}`;",
  )
  inspect(
    @ts_strip.strip("const u = `${x as number}`;\nconst v = 1;"),
    content="const u = `${x          }`;\nconst v = 1;",
  )
  // Template literal type and object type inside JS template literal
  inspect(
    @ts_strip.strip("const a = `${x as `p${string}`}`;\nconst b = 1;"),
    content="const a = `${x                }`;\nconst b = 1;",
  )
  inspect(
    @ts_strip.strip("const c = `${x as { a: number }}`;\nconst d = 1;"),
    content="const c = `${x                 }`;\nconst d = 1;",
  )
}

///|
test "line_terminators: U+2028 and U+2029 preserved in blanked spans and regex escapes rejected" {
  // U+2028 (LS) and U+2029 (PS) inside erased multi-line type annotation
  let ls = "\u{2028}"
  let ps = "\u{2029}"
  let src = "type Foo = {\{ls}  a: number;\{ps}  b: string;\{ls}};\nconst x: number = 1;"
  let src_bytes = @utf8.encode(src)
  let out_bytes = @ts_strip.strip_utf8(src_bytes)
  inspect(out_bytes.length() == src_bytes.length(), content="true")
  let out = @utf8.decode_lossy(out_bytes)
  // Both LS and PS must remain intact at identical positions
  let mut ls_count = 0
  let mut ps_count = 0
  for ch in out {
    if ch == '\u{2028}' {
      ls_count += 1
    } else if ch == '\u{2029}' {
      ps_count += 1
    }
  }
  inspect(ls_count, content="2")
  inspect(ps_count, content="1")
  inspect(out.has_suffix("\nconst x         = 1;"), content="true")

  // Escaped LS / PS inside regex literal must fail with UnexpectedToken
  try @ts_strip.strip("const r = /a\\\{ls}b/;") catch {
    UnexpectedToken(message~, ..) =>
      inspect(
        message.contains("Unterminated regular expression"),
        content="true",
      )
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected regex with escaped U+2028 to fail")
  }

  // Error line number after LS/PS must account for LS/PS as line breaks
  try @ts_strip.strip("const a = 1;\{ls}const b = 2;\{ps}enum E {}") catch {
    UnsupportedSyntax(line~, col~, ..) => {
      inspect(line, content="3")
      inspect(col, content="1")
    }
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected enum to raise UnsupportedSyntax")
  }

  // Hashbang terminates at U+2028/U+2029 so subsequent TS is properly stripped
  inspect(
    @ts_strip.strip("#!/usr/bin/env node\{ls}const x: number = 1;"),
    content="#!/usr/bin/env node\{ls}const x         = 1;",
  )
  // Multi-line generic arrow parenthesis shifting with U+2028
  inspect(
    @ts_strip.strip("function f() { return <T>\{ls}(x: T) => x; }"),
    content="function f() { return (  \{ls} x   ) => x; }",
  )
}

///|
test "expr: satisfies const is rejected while as const still works" {
  inspect(
    @ts_strip.strip("const x = [1, 2] as const;"),
    content="const x = [1, 2]         ;",
  )
  inspect(
    @ts_strip.strip("const y = { a: 1 } satisfies Record<string, number>;"),
    content="const y = { a: 1 }                                 ;",
  )
  try @ts_strip.strip("const z = [1, 2] satisfies const;") catch {
    UnexpectedToken(..) => ()
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected 'satisfies const' to raise UnexpectedToken")
  }
}

///|
test "class: ambient and abstract computed property keys allow division" {
  let src1 = "abstract class A { abstract [a / b]: number; }"
  let out1 = @ts_strip.strip(src1)
  inspect(out1.length() == src1.length(), content="true")
  inspect(out1, content="         class A { ;                         }")

  let src2 = "declare class B { [x / y / z](): void; }"
  let out2 = @ts_strip.strip(src2)
  inspect(out2.length() == src2.length(), content="true")
  inspect(out2.trim().is_empty(), content="true")

  let src3 = "abstract class C { abstract [obj.val / 2 + /re/.source.length]: string; }"
  let out3 = @ts_strip.strip(src3)
  inspect(out3.length() == src3.length(), content="true")

  // Regex after await/yield, postfix `!`, `as const`, `as void`, class-body `declare`, and raw ambient skips
  let extra_cases = [
    "abstract class C { abstract [await /a'b/.source]: string; }", "abstract class C { abstract [await /a]b/.source]: string; }",
    "abstract class C { abstract [(function*() { yield /a'b/.source })().next().value]: string; }",
    "abstract class C { abstract [x! / 2]: number; }", "abstract class C { abstract [a as const / 2]: number; }",
    "abstract class C { abstract [a as void / 2]: number; }", "class B { declare [x / y / z]: number; }",
    "declare class B { [type / 2]: number; }", "declare class B { [a++ / 2]: number; }",
    "declare function f(x = type / 2): void;",
  ]
  for src in extra_cases {
    let out = @ts_strip.strip(src)
    inspect(out.length() == src.length(), content="true")
  }
}

///|
test "for_loop: non-strict for (let in obj), division, and typed for-in/for-of declarations" {
  let js_cases = [
    "for (let in obj) {}", "for (let\nin obj) {}", "for (let = 0; let < 3; let++) {}",
    "for (let.x in obj) {}", "for (let; ; ) break;", "for (let / 2; ; ) break;",
    "for (let /= 2; ; ) break;", "for (using / 2; ; ) break;", "let / 2;", "for (let [a] in obj) {}",
    "for (let await in obj) {}", "for (let of of arr) {}",
  ]
  for js in js_cases {
    inspect(@ts_strip.strip(js) == js, content="true")
  }
  inspect(
    @ts_strip.strip("for (let x: number in obj) {}"),
    content="for (let x         in obj) {}",
  )
  inspect(
    @ts_strip.strip("for (let { a }: { a: number } of arr) {}"),
    content="for (let { a }                of arr) {}",
  )
  inspect(
    @ts_strip.strip("for (let of = 0; of < 3; of++) {}"),
    content="for (let of = 0; of < 3; of++) {}",
  )
}
