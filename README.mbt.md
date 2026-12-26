# `unmbt/ts-strip` Tested Examples

This file contains executable MoonBit documentation tests verified across all targets by `moon test`.

```mbt check
///|
test "quickstart: strip TypeScript string and UTF-8 bytes" {
  let source =
    #|interface User {
    #|  id: number
    #|  name: string
    #|}
    #|
    #|export const greet = <T extends User>(u: T): string => {
    #|  return `Hello, ${u.name as string}!`
    #|}
  let js = @ts_strip.strip(source)
  assert_eq(js.length(), source.length())
  assert_true(js.contains("export const greet ="))
  assert_true(js.contains("return `Hello, ${u.name          }!`"))

  // Pure JS UTF-8 fast path returns exact byte-for-byte identity
  let pure_js = b"export const answer = 42;\n"
  assert_eq(@ts_strip.strip_utf8(pure_js), pure_js)
}

///|
test "quickstart: unsupported syntax reports line and column" {
  let bad = "const ok = 1;\nenum Color { Red }"
  try @ts_strip.strip(bad) catch {
    UnsupportedSyntax(line~, col~, ..) => {
      assert_eq(line, 2)
      assert_eq(col, 1)
    }
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected UnsupportedSyntax")
  }
}
```
