///|
test "golden: strip_utf8 zero-copy identity, BOM, and hashbang" {
  let empty = @ts_strip.strip_utf8(b"")
  assert_true(empty == b"")
  let js = b"\xEF\xBB\xBF#!/usr/bin/env node\nconst x = 1;\nexport default x;\n"
  let out = @ts_strip.strip_utf8(js)
  assert_true(out == js)
  let ts_bom = b"\xEF\xBB\xBF#!/usr/bin/env node\nconst x: number = 1;\n"
  let out2 = @ts_strip.strip_utf8(ts_bom)
  assert_true(out2.length() == ts_bom.length())
  assert_true(out2[0] == b'\xEF' && out2[1] == b'\xBB' && out2[2] == b'\xBF')
  assert_true(
    out2 == b"\xEF\xBB\xBF#!/usr/bin/env node\nconst x         = 1;\n",
  )
}

///|
test "golden: parenthesized arrow return types and comments between ? and :" {
  inspect(
    @ts_strip.strip(
      "var t = (): (void) => { }\nvar t1 = (): (void | string) => { }",
    ),
    content="var t = ()         => { }\nvar t1 = ()                  => { }",
  )
  inspect(
    @ts_strip.strip(
      "class C { public method<T>(this: T,/**/ a? /*c*/: string/**/): void {} }",
    ),
    content="class C {        method   (        /**/ a  /*c*/        /**/)       {} }",
  )
}

///|
test "golden: lone CR line breaks in arrow paren shifting" {
  let ts_in = "function f() {\r    return <T>\r    (a: T) => a;\r}\rconst g = (a: string): Array<\r    string\r> => [a];\r"
  let expected = "function f() {\r    return (  \r     a   ) => a;\r}\rconst g = (a                 \r          \r) => [a];\r"
  inspect(@ts_strip.strip(ts_in) == expected, content="true")
}

///|
test "golden: return/throw/yield multi-line generic arrows and << splitting" {
  inspect(
    @ts_strip.strip("function mk() {\n  return <\n    T\n  >(x: T) => x;\n}"),
    content="function mk() {\n  return (\n     \n    x   ) => x;\n}",
  )
  inspect(
    @ts_strip.strip(
      "function* g() {\n  yield <\n    T\n  >(x: T) => x;\n  throw <\n    T\n  >(x: T) => x;\n}",
    ),
    content="function* g() {\n  yield (\n     \n    x   ) => x;\n  throw (\n     \n    x   ) => x;\n}",
  )
  inspect(
    @ts_strip.strip("const w = new Wrapper<<T>(x: T) => Promise<T>>(fn);"),
    content="const w = new Wrapper                         (fn);",
  )
}

///|
test "golden: Stage 3 decorators on export and class members" {
  inspect(
    @ts_strip.strip(
      "@Object.freeze<any>export class B {}\nexport\n@Object.freeze<any>\nclass C {}",
    ),
    content="@Object.freeze     export class B {}\nexport\n@Object.freeze     \nclass C {}",
  )
  inspect(
    @ts_strip.strip(
      "class E {\n  @Object.freeze<any>\n  private method() {}\n  @(null as any)\n  accessor x;\n}",
    ),
    content="class E {\n  @Object.freeze     \n          method() {}\n  @(null       )\n  accessor x;\n}",
  )
}

///|
test "golden: private method overloads and class member ASI semicolons" {
  let src =
    #|class Private {
    #|  #foo(bar: string): string;
    #|  #foo(bar: number): number;
    #|  #foo(bar: string | number): string | number {
    #|    return bar;
    #|  }
    #|}
  let out = @ts_strip.strip(src)
  inspect(out.length() == src.length(), content="true")
  let lines = out.split("\n").collect()
  inspect(lines.length(), content="7")
  inspect(
    lines[3],
    content=(
      #|  #foo(bar                 )                  {
    ),
  )
}

///|
test "golden: regex vs division after function/class expressions vs declarations" {
  let pure_js = [
    "if (a) /foo/g.test(b);", "while (a) /foo/g.test(b);", "for (let i = 0; i < 1; i++) /foo/g.test(b);",
    "{} /foo/g.test(b);", "const x = ({ a: 1 }) / 2;", "const y = function() {} / 2;",
    "function f() {}\n/foo/g.test(b);", "class C {} /foo/g.test(b);", "const v = class {} / 2;",
  ]
  for js in pure_js {
    inspect(@ts_strip.strip(js) == js, content="true")
  }
}

///|
test "golden: deeply nested 185+ parens expression does not exceed depth limit" {
  let sb = StringBuilder()
  sb.write_string("var data = \"\";\nif (!(")
  for _ in 0..<185 {
    sb.write_char('(')
  }
  sb.write_string("data === \"A\"")
  for _ in 0..<184 {
    sb.write_string(") || (data === \"B\")")
  }
  sb.write_string("))) { console.log(\"ok\"); }")
  let src = sb.to_string()
  inspect(@ts_strip.strip(src) == src, content="true")
}

///|
test "golden: exhaustive binary precedence matrix on as/satisfies" {
  let pairs = [
    ("<", "<<"),
    ("<=", "<<"),
    (">", "<<"),
    (">=", "<<"),
    ("instanceof", "<<"),
    ("in", "<<"),
    ("<<", "+"),
    (">>", "+"),
    (">>>", "+"),
    ("+", "*"),
    ("-", "*"),
    ("*", "**"),
    ("/", "**"),
    ("%", "**"),
    ("**", "**"),
  ]
  for pair in pairs {
    let (op1, op2) = pair
    let bad = "a \{op1} a as unknown \{op2} a"
    try ignore(@ts_strip.strip(bad)) catch {
      UnsupportedSyntax(..) => ()
      err => fail("unexpected error for \{bad}: \{err}")
    } noraise {
      _ => fail("expected UnsupportedSyntax for \{bad}")
    }
  }
}

///|
test "golden: nested directive prologue preserved after blanked interface" {
  let src = "function foo() {\n  interface I {}\n  \"use strict\"\n  return 1;\n}"
  inspect(
    @ts_strip.strip(src),
    content="function foo() {\n                \n  \"use strict\"\n  return 1;\n}",
  )
}
