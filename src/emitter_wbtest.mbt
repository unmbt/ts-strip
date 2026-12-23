///|
test "error: compute_line_col handles LF, CRLF, CR, and multi-byte UTF-8" {
  let s1 = @utf8.encode("abc\ndef\r\nghi\rjkl")
  debug_inspect(compute_line_col(s1, 0), content="(1, 1)")
  debug_inspect(compute_line_col(s1, 3), content="(1, 4)")
  debug_inspect(compute_line_col(s1, 4), content="(2, 1)")
  debug_inspect(compute_line_col(s1, 9), content="(3, 1)")
  debug_inspect(compute_line_col(s1, 13), content="(4, 1)")
  debug_inspect(compute_line_col(s1, 15), content="(4, 3)")
  // Multi-byte UTF-8: "你好a" -> 你(3 bytes), 好(3 bytes), a(1 byte)
  let s2 = @utf8.encode("你好a")
  debug_inspect(compute_line_col(s2, 0), content="(1, 1)")
  debug_inspect(compute_line_col(s2, 3), content="(1, 2)")
  debug_inspect(compute_line_col(s2, 6), content="(1, 3)")
}

///|
test "emitter: empty edits returns exact input identity" {
  let src = @utf8.encode("const x = 1;\n")
  let out = apply_edits(src, [])
  inspect(out == src, content="true")
}

///|
test "emitter: preserves LF and CRLF and blanks UTF-8 bytes" {
  let src = @utf8.encode("type 姓名 = string;\r\nconst a = 1;\n")
  let edits : Array[Edit] = []
  push_blank(edits, 0, 23) // covers "type 姓名 = string;\r\n" (23 bytes)
  let out = apply_edits(src, edits)
  inspect(out.length() == src.length(), content="true")
  // '\r' at 21 and '\n' at 22 MUST be preserved
  inspect(out[21] == b'\r', content="true")
  inspect(out[22] == b'\n', content="true")
  let out_str = @utf8.decode_lossy(out)
  inspect(out_str.has_suffix("\r\nconst a = 1;\n"), content="true")
}

///|
test "emitter: blank start with ';' and '(' and end with ')'" {
  let src1 = @utf8.encode("type T = 1;")
  let e1 : Array[Edit] = []
  push_blank_start_with(e1, 0, src1.length(), b';')
  inspect(@utf8.decode_lossy(apply_edits(src1, e1)), content=";          ")

  let src2 = @utf8.encode("<T>\n(x)")
  let e2 : Array[Edit] = []
  push_blank_start_with(e2, 0, 3, b'(')
  push_blank(e2, 4, 5)
  inspect(@utf8.decode_lossy(apply_edits(src2, e2)), content="(  \n x)")

  let src3 = @utf8.encode("):\nany => 1")
  let e3 : Array[Edit] = []
  push_blank_end_with(e3, 0, 6, b')')
  inspect(@utf8.decode_lossy(apply_edits(src3, e3)), content="  \n  ) => 1")
}

///|
test "emitter: sorts out-of-order edits" {
  let src = @utf8.encode("let a: number = 1 as any;")
  let edits : Array[Edit] = []
  push_blank(edits, 17, 24) // " as any"
  push_blank(edits, 5, 13) // ": number"
  let out = @utf8.decode_lossy(apply_edits(src, edits))
  inspect(out, content="let a         = 1       ;")
}
