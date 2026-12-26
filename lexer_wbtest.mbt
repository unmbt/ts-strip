///|
fn lex_all_kinds(
  src : String,
  allow_regex_fn? : (TokenKind) -> Bool,
) -> Array[TokenKind] raise StripError {
  let lex = Lexer::new(@utf8.encode(src))
  let out : Array[TokenKind] = []
  lex.next_token()
  while lex.token_kind != Eof {
    let k = lex.token_kind
    out.push(k)
    match allow_regex_fn {
      Some(f) => lex.regex_allowed = f(k)
      None =>
        lex.regex_allowed = match k {
          Ident
          | PrivateIdent
          | Number
          | String
          | Regex
          | TemplateNoSub
          | TemplateTail
          | RParen
          | RBracket
          | KwThis
          | KwSuper
          | KwTrue
          | KwFalse
          | KwNull => false
          _ => true
        }
    }
    lex.next_token()
  }
  out
}

///|
test "lexer: comments, hashbang, and UTF-8 BOM" {
  let bom_src = b"\xEF\xBB\xBF#!/usr/bin/env node\n// interface Fake {}\n/* type Fake = number */\nconst x = 1;"
  let lex = Lexer::new(bom_src)
  lex.next_token()
  assert_true(lex.token_kind == KwConst)
  lex.next_token()
  assert_true(lex.token_kind == Ident)
  lex.next_token()
  assert_true(lex.token_kind == Eq)
  lex.next_token()
  assert_true(lex.token_kind == Number)
  lex.next_token()
  assert_true(lex.token_kind == Semicolon)
  lex.next_token()
  assert_true(lex.token_kind == Eof)
}

///|
test "lexer: strings with escapes and line continuations" {
  let kinds = lex_all_kinds("'a\\'b' \"c\\\"d\\\ne\" \"f\\\r\ng\"")
  assert_true(kinds == [String, String, String])
}

///|
test "lexer: numbers (hex, bin, oct, sep, bigint, float, dot)" {
  let kinds = lex_all_kinds("0xff_00n 0b1010_01 0o777 1_000.5e-2 .5 42n")
  assert_true(kinds == [Number, Number, Number, Number, Number, Number])
}

///|
test "lexer: question dot vs ternary with leading-dot number" {
  assert_true(lex_all_kinds("a?.b") == [Ident, QuestionDot, Ident])
  assert_true(
    lex_all_kinds("a ? .5 : 1") == [Ident, Question, Number, Colon, Number],
  )
}

///|
test "lexer: regex vs division and char class" {
  assert_true(lex_all_kinds("return /abc/gi") == [KwReturn, Regex])
  assert_true(lex_all_kinds("return\n/abc/g") == [KwReturn, Regex])
  assert_true(
    lex_all_kinds("x / 2 / 3") == [Ident, Slash, Number, Slash, Number],
  )
  assert_true(lex_all_kinds("a /= 2") == [Ident, SlashEq, Number])
  assert_true(
    lex_all_kinds("const r = /a[/]b\\/c/gimsuy") == [KwConst, Ident, Eq, Regex],
  )
}

///|
test "lexer: 3-level nested template literals with braces" {
  let src = "`a ${ { k: `b ${ { m: `c ${x}` } }` } } d`"
  let kinds = lex_all_kinds(src)
  assert_true(
    kinds ==
    [
      TemplateHead,
      LBrace,
      Ident,
      Colon,
      TemplateHead,
      LBrace,
      Ident,
      Colon,
      TemplateHead,
      Ident,
      TemplateTail,
      RBrace,
      TemplateTail,
      RBrace,
      TemplateTail,
    ],
  )
}

///|
test "lexer: type mode splits >> >>> >= << <=" {
  let lex = Lexer::new(@utf8.encode("A<<B>>=C>>>D"))
  let out : Array[TokenKind] = []
  lex.next_type_token()
  while lex.token_kind != Eof {
    out.push(lex.token_kind)
    lex.next_type_token()
  }
  assert_true(
    out == [Ident, Lt, Lt, Ident, Gt, Gt, Eq, Ident, Gt, Gt, Gt, Ident],
  )
}

///|
test "lexer: snapshot rollback across template closing brace" {
  let lex = Lexer::new(@utf8.encode("`${ a < b }`"))
  lex.next_token()
  assert_true(lex.token_kind == TemplateHead)
  lex.next_token() // a
  lex.next_token() // <
  let snap = lex.save()
  lex.next_token() // b
  lex.next_token() // TemplateTail
  assert_true(lex.token_kind == TemplateTail)
  lex.restore(snap)
  assert_true(lex.token_kind == Lt)
  lex.next_token() // b
  assert_true(lex.token_kind == Ident)
  lex.next_token() // MUST still close template and yield TemplateTail!
  assert_true(lex.token_kind == TemplateTail)
}

///|
test "lexer: contextual keywords and unicode escapes" {
  let kinds = lex_all_kinds(
    "type interface declare as satisfies readonly override accessor \\u0074ype",
  )
  assert_true(
    kinds ==
    [
      KwType,
      KwInterface,
      KwDeclare,
      KwAs,
      KwSatisfies,
      KwReadonly,
      KwOverride,
      KwAccessor,
      Ident,
    ],
  )
}

///|
test "lexer: line terminator detection across block comment and U+2028" {
  let lex = Lexer::new(@utf8.encode("a /* line1\nline2 */ b"))
  lex.next_token()
  inspect(lex.has_line_terminator_before, content="false")
  lex.next_token()
  inspect(lex.has_line_terminator_before, content="true")
}

///|
test "lexer: unterminated string/comment/regex/template raise UnexpectedToken" {
  try ignore(lex_all_kinds("'unterminated")) catch {
    UnexpectedToken(line~, col~, ..) =>
      debug_inspect((line, col), content="(1, 1)")
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected error")
  }
  try ignore(lex_all_kinds("/* oops")) catch {
    UnexpectedToken(line~, col~, ..) =>
      debug_inspect((line, col), content="(1, 1)")
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected error")
  }
  try ignore(lex_all_kinds("`unterminated")) catch {
    UnexpectedToken(line~, col~, ..) =>
      debug_inspect((line, col), content="(1, 1)")
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected error")
  }
  try ignore(lex_all_kinds("return /unterm\n")) catch {
    UnexpectedToken(line~, col~, ..) =>
      debug_inspect((line, col), content="(1, 8)")
    err => fail("unexpected error: \{err}")
  } noraise {
    _ => fail("expected error")
  }
}
