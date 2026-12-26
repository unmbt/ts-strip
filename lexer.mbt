///|
priv struct LexerSnapshot {
  pos : Int32
  token_kind : TokenKind
  token_start : Int32
  token_end : Int32
  prev_token_end : Int32
  has_line_terminator_before : Bool
  regex_allowed : Bool
  template_brace_stack : Array[Int32]?
}

///|
priv struct Lexer {
  src : Bytes
  len : Int32
  mut pos : Int32
  mut token_kind : TokenKind
  mut token_start : Int32
  mut token_end : Int32
  mut prev_token_end : Int32
  mut has_line_terminator_before : Bool
  mut regex_allowed : Bool
  template_brace_stack : Array[Int32]
}

///|
fn Lexer::new(src : Bytes) -> Lexer {
  let len = src.length()
  let mut start = 0
  // Preserve UTF-8 BOM (EF BB BF) untouched and start lexing after it.
  if len >= 3 && src[0] == b'\xEF' && src[1] == b'\xBB' && src[2] == b'\xBF' {
    start = 3
  }
  // Preserve Hashbang (#!...) on the first line (stops at any LineTerminator incl. U+2028/U+2029).
  if start + 1 < len && src[start] == b'#' && src[start + 1] == b'!' {
    start += 2
    while start < len &&
          src[start] != b'\n' &&
          src[start] != b'\r' &&
          !is_utf8_line_sep(src, start, len) {
      start += 1
    }
  }
  {
    src,
    len,
    pos: start,
    token_kind: Eof,
    token_start: start,
    token_end: start,
    prev_token_end: start,
    has_line_terminator_before: false,
    regex_allowed: true,
    template_brace_stack: [],
  }
}

///|
fn Lexer::save(self : Lexer) -> LexerSnapshot {
  let template_brace_stack = if self.template_brace_stack.is_empty() {
    None
  } else {
    Some(self.template_brace_stack.copy())
  }
  {
    pos: self.pos,
    token_kind: self.token_kind,
    token_start: self.token_start,
    token_end: self.token_end,
    prev_token_end: self.prev_token_end,
    has_line_terminator_before: self.has_line_terminator_before,
    regex_allowed: self.regex_allowed,
    template_brace_stack,
  }
}

///|
fn Lexer::restore(self : Lexer, snap : LexerSnapshot) -> Unit {
  self.pos = snap.pos
  self.token_kind = snap.token_kind
  self.token_start = snap.token_start
  self.token_end = snap.token_end
  self.prev_token_end = snap.prev_token_end
  self.has_line_terminator_before = snap.has_line_terminator_before
  self.regex_allowed = snap.regex_allowed
  self.template_brace_stack.clear()
  match snap.template_brace_stack {
    Some(saved) =>
      for v in saved {
        self.template_brace_stack.push(v)
      }
    None => ()
  }
}

///|
fn is_ascii_digit(b : Byte) -> Bool {
  b >= b'0' && b <= b'9'
}

///|
fn is_hex_digit(b : Byte) -> Bool {
  (b >= b'0' && b <= b'9') ||
  (b >= b'a' && b <= b'f') ||
  (b >= b'A' && b <= b'F')
}

///|
fn is_ascii_ident_start(b : Byte) -> Bool {
  (b >= b'a' && b <= b'z') || (b >= b'A' && b <= b'Z') || b == b'_' || b == b'$'
}

///|
fn is_ascii_ident_part(b : Byte) -> Bool {
  is_ascii_ident_start(b) || is_ascii_digit(b)
}

///|
/// Check if `src[pos..]` starts with UTF-8 U+2028 (LS) or U+2029 (PS).
fn is_utf8_line_sep(src : Bytes, pos : Int32, len : Int32) -> Bool {
  pos + 2 < len &&
  src[pos] == b'\xE2' &&
  src[pos + 1] == b'\x80' &&
  (src[pos + 2] == b'\xA8' || src[pos + 2] == b'\xA9')
}

///|
/// Return length in bytes of a non-ASCII UTF-8 whitespace sequence at `pos`, or 0.
fn utf8_space_len(src : Bytes, pos : Int32, len : Int32) -> Int32 {
  let b0 = src[pos]
  if b0 == b'\xC2' && pos + 1 < len && src[pos + 1] == b'\xA0' {
    // U+00A0 NBSP
    return 2
  }
  if b0 == b'\xE1' &&
    pos + 2 < len &&
    src[pos + 1] == b'\x9A' &&
    src[pos + 2] == b'\x80' {
    // U+1680 OGHAM SPACE MARK
    return 3
  }
  if b0 == b'\xE2' && pos + 2 < len {
    let b1 = src[pos + 1]
    let b2 = src[pos + 2]
    if b1 == b'\x80' && ((b2 >= b'\x80' && b2 <= b'\x8A') || b2 == b'\xAF') {
      // U+2000..U+200A, U+202F
      return 3
    }
    if b1 == b'\x81' && b2 == b'\x9F' {
      // U+205F
      return 3
    }
  }
  if b0 == b'\xE3' &&
    pos + 2 < len &&
    src[pos + 1] == b'\x80' &&
    src[pos + 2] == b'\x80' {
    // U+3000 IDEOGRAPHIC SPACE
    return 3
  }
  if b0 == b'\xEF' &&
    pos + 2 < len &&
    src[pos + 1] == b'\xBB' &&
    src[pos + 2] == b'\xBF' {
    // U+FEFF ZWNBSP / BOM
    return 3
  }
  0
}

///|
/// Return UTF-8 byte length of a lead byte (1..4).
fn utf8_char_len(b : Byte) -> Int32 {
  let v = b.to_int()
  if v < 0x80 {
    1
  } else if (v & 0xE0) == 0xC0 {
    2
  } else if (v & 0xF0) == 0xE0 {
    3
  } else if (v & 0xF8) == 0xF0 {
    4
  } else {
    1
  }
}

///|
/// Check whether `[start, end)` contains any line terminator (`\n`, `\r`, U+2028, or U+2029).
fn has_cr_or_lf(src : Bytes, start : Int32, end : Int32) -> Bool {
  let s = if start < 0 { 0 } else { start }
  let e = if end > src.length() { src.length() } else { end }
  for i in s..<e {
    let b = src[i]
    if b == b'\n' || b == b'\r' || is_utf8_line_sep(src, i, e) {
      return true
    }
  }
  false
}

///|
/// Skip whitespace and comments, updating `has_line_terminator_before`.
fn Lexer::skip_trivia(self : Lexer) -> Unit raise StripError {
  self.has_line_terminator_before = false
  let src = self.src
  let len = self.len
  while self.pos < len {
    let b = src[self.pos]
    if b == b' ' || b == b'\t' || b == b'\x0B' || b == b'\x0C' {
      self.pos += 1
    } else if b == b'\n' || b == b'\r' {
      self.has_line_terminator_before = true
      self.pos += 1
    } else if b == b'/' && self.pos + 1 < len {
      let next = src[self.pos + 1]
      if next == b'/' {
        self.pos += 2
        while self.pos < len {
          let c = src[self.pos]
          if c == b'\n' || c == b'\r' || is_utf8_line_sep(src, self.pos, len) {
            break
          }
          self.pos += 1
        }
      } else if next == b'*' {
        let comment_start = self.pos
        self.pos += 2
        let mut closed = false
        while self.pos + 1 < len {
          let c = src[self.pos]
          if c == b'*' && src[self.pos + 1] == b'/' {
            self.pos += 2
            closed = true
            break
          }
          if c == b'\n' || c == b'\r' {
            self.has_line_terminator_before = true
            self.pos += 1
          } else if is_utf8_line_sep(src, self.pos, len) {
            self.has_line_terminator_before = true
            self.pos += 3
          } else {
            self.pos += 1
          }
        }
        if !closed {
          raise unexpected_token(
            src, comment_start, "Unterminated block comment",
          )
        }
      } else {
        break
      }
    } else if b.to_int() >= 0x80 {
      if is_utf8_line_sep(src, self.pos, len) {
        self.has_line_terminator_before = true
        self.pos += 3
      } else {
        let sp = utf8_space_len(src, self.pos, len)
        if sp > 0 {
          self.pos += sp
        } else {
          break
        }
      }
    } else {
      break
    }
  }
}

///|
fn Lexer::scan_string(self : Lexer, quote : Byte) -> Unit raise StripError {
  let src = self.src
  let len = self.len
  let start = self.pos
  self.pos += 1
  while self.pos < len {
    let b = src[self.pos]
    if b == quote {
      self.pos += 1
      self.token_kind = String
      self.token_start = start
      self.token_end = self.pos
      return
    }
    if b == b'\\' {
      self.pos += 1
      if self.pos < len {
        if src[self.pos] == b'\r' &&
          self.pos + 1 < len &&
          src[self.pos + 1] == b'\n' {
          self.pos += 2
        } else {
          self.pos += 1
        }
      }
    } else if b == b'\n' || b == b'\r' {
      raise unexpected_token(src, start, "Unterminated string literal")
    } else {
      self.pos += 1
    }
  }
  raise unexpected_token(src, start, "Unterminated string literal")
}

///|
fn Lexer::scan_regex(self : Lexer) -> Unit raise StripError {
  let src = self.src
  let len = self.len
  let start = self.pos
  self.pos += 1 // skip opening '/'
  let mut in_char_class = false
  let mut closed = false
  while self.pos < len {
    let b = src[self.pos]
    if b == b'\\' {
      self.pos += 1
      if self.pos >= len ||
        src[self.pos] == b'\n' ||
        src[self.pos] == b'\r' ||
        is_utf8_line_sep(src, self.pos, len) {
        raise unexpected_token(
          src, start, "Unterminated regular expression literal",
        )
      }
      self.pos += 1
    } else if b == b'[' {
      in_char_class = true
      self.pos += 1
    } else if b == b']' {
      in_char_class = false
      self.pos += 1
    } else if b == b'/' && !in_char_class {
      self.pos += 1
      closed = true
      break
    } else if b == b'\n' || b == b'\r' || is_utf8_line_sep(src, self.pos, len) {
      raise unexpected_token(
        src, start, "Unterminated regular expression literal",
      )
    } else {
      self.pos += 1
    }
  }
  if !closed {
    raise unexpected_token(
      src, start, "Unterminated regular expression literal",
    )
  }
  // Scan regex flags (ASCII letters)
  while self.pos < len && is_ascii_ident_part(src[self.pos]) {
    self.pos += 1
  }
  self.token_kind = Regex
  self.token_start = start
  self.token_end = self.pos
}

///|
fn Lexer::scan_template_chunk(
  self : Lexer,
  is_head : Bool,
) -> Unit raise StripError {
  let src = self.src
  let len = self.len
  let start = self.pos
  self.pos += 1 // skip '`' (head) or '}' (continuation)
  while self.pos < len {
    let b = src[self.pos]
    if b == b'\\' {
      self.pos += 1
      if self.pos < len {
        self.pos += 1
      }
    } else if b == b'`' {
      self.pos += 1
      self.token_kind = if is_head { TemplateNoSub } else { TemplateTail }
      self.token_start = start
      self.token_end = self.pos
      return
    } else if b == b'$' && self.pos + 1 < len && src[self.pos + 1] == b'{' {
      self.pos += 2
      self.template_brace_stack.push(0)
      self.token_kind = if is_head { TemplateHead } else { TemplateMiddle }
      self.token_start = start
      self.token_end = self.pos
      return
    } else {
      self.pos += 1
    }
  }
  raise unexpected_token(src, start, "Unterminated template literal")
}

///|
fn Lexer::scan_number(self : Lexer) -> Unit {
  let src = self.src
  let len = self.len
  let start = self.pos
  if src[self.pos] == b'0' && self.pos + 1 < len {
    let next = src[self.pos + 1]
    if next == b'x' || next == b'X' {
      self.pos += 2
      while self.pos < len &&
            (is_hex_digit(src[self.pos]) || src[self.pos] == b'_') {
        self.pos += 1
      }
      if self.pos < len && src[self.pos] == b'n' {
        self.pos += 1
      }
      self.token_kind = Number
      self.token_start = start
      self.token_end = self.pos
      return
    } else if next == b'b' || next == b'B' {
      self.pos += 2
      while self.pos < len &&
            (
              src[self.pos] == b'0' ||
              src[self.pos] == b'1' ||
              src[self.pos] == b'_'
            ) {
        self.pos += 1
      }
      if self.pos < len && src[self.pos] == b'n' {
        self.pos += 1
      }
      self.token_kind = Number
      self.token_start = start
      self.token_end = self.pos
      return
    } else if next == b'o' || next == b'O' {
      self.pos += 2
      while self.pos < len &&
            (
              (src[self.pos] >= b'0' && src[self.pos] <= b'7') ||
              src[self.pos] == b'_'
            ) {
        self.pos += 1
      }
      if self.pos < len && src[self.pos] == b'n' {
        self.pos += 1
      }
      self.token_kind = Number
      self.token_start = start
      self.token_end = self.pos
      return
    }
  }
  while self.pos < len &&
        (is_ascii_digit(src[self.pos]) || src[self.pos] == b'_') {
    self.pos += 1
  }
  if self.pos < len && src[self.pos] == b'.' {
    self.pos += 1
    while self.pos < len &&
          (is_ascii_digit(src[self.pos]) || src[self.pos] == b'_') {
      self.pos += 1
    }
  }
  if self.pos < len && (src[self.pos] == b'e' || src[self.pos] == b'E') {
    self.pos += 1
    if self.pos < len && (src[self.pos] == b'+' || src[self.pos] == b'-') {
      self.pos += 1
    }
    while self.pos < len &&
          (is_ascii_digit(src[self.pos]) || src[self.pos] == b'_') {
      self.pos += 1
    }
  }
  if self.pos < len && src[self.pos] == b'n' {
    self.pos += 1
  }
  self.token_kind = Number
  self.token_start = start
  self.token_end = self.pos
}

///|
fn Lexer::scan_ident_chars(self : Lexer) -> Bool {
  let src = self.src
  let len = self.len
  let mut has_escape = false
  while self.pos < len {
    let b = src[self.pos]
    if is_ascii_ident_part(b) {
      self.pos += 1
    } else if b == b'\\' && self.pos + 1 < len && src[self.pos + 1] == b'u' {
      has_escape = true
      self.pos += 2
      if self.pos < len && src[self.pos] == b'{' {
        self.pos += 1
        while self.pos < len && src[self.pos] != b'}' {
          self.pos += 1
        }
        if self.pos < len {
          self.pos += 1
        }
      } else {
        let mut count = 0
        while self.pos < len && count < 4 && is_hex_digit(src[self.pos]) {
          self.pos += 1
          count += 1
        }
      }
    } else if b.to_int() >= 0x80 {
      if is_utf8_line_sep(src, self.pos, len) ||
        utf8_space_len(src, self.pos, len) > 0 {
        break
      }
      let clen = utf8_char_len(b)
      if self.pos + clen <= len {
        self.pos += clen
      } else {
        self.pos += 1
      }
    } else {
      break
    }
  }
  has_escape
}

///|
/// Advance to the next JS/TS token.
/// When `type_mode == true`:
/// - `>` is always single-byte `Gt` (never merged into `>>`, `>>>`, `>=`).
/// - `<` is always single-byte `Lt` (never merged into `<<`, `<=`).
/// - `/` is never scanned as a regex literal.
fn Lexer::next_token_internal(
  self : Lexer,
  type_mode : Bool,
) -> Unit raise StripError {
  self.prev_token_end = self.token_end
  self.skip_trivia()
  let src = self.src
  let len = self.len
  if self.pos >= len {
    self.token_kind = Eof
    self.token_start = self.pos
    self.token_end = self.pos
    return
  }
  let start = self.pos
  let b = src[start]
  match b {
    b'(' => {
      self.pos += 1
      self.token_kind = LParen
      self.token_start = start
      self.token_end = self.pos
    }
    b')' => {
      self.pos += 1
      self.token_kind = RParen
      self.token_start = start
      self.token_end = self.pos
    }
    b'[' => {
      self.pos += 1
      self.token_kind = LBracket
      self.token_start = start
      self.token_end = self.pos
    }
    b']' => {
      self.pos += 1
      self.token_kind = RBracket
      self.token_start = start
      self.token_end = self.pos
    }
    b'{' => {
      let slen = self.template_brace_stack.length()
      if slen > 0 {
        self.template_brace_stack[slen - 1] += 1
      }
      self.pos += 1
      self.token_kind = LBrace
      self.token_start = start
      self.token_end = self.pos
    }
    b'}' => {
      let slen = self.template_brace_stack.length()
      if slen > 0 {
        if self.template_brace_stack[slen - 1] == 0 {
          ignore(self.template_brace_stack.pop())
          self.scan_template_chunk(false)
          return
        } else {
          self.template_brace_stack[slen - 1] -= 1
        }
      }
      self.pos += 1
      self.token_kind = RBrace
      self.token_start = start
      self.token_end = self.pos
    }
    b';' => {
      self.pos += 1
      self.token_kind = Semicolon
      self.token_start = start
      self.token_end = self.pos
    }
    b',' => {
      self.pos += 1
      self.token_kind = Comma
      self.token_start = start
      self.token_end = self.pos
    }
    b':' => {
      self.pos += 1
      self.token_kind = Colon
      self.token_start = start
      self.token_end = self.pos
    }
    b'~' => {
      self.pos += 1
      self.token_kind = Tilde
      self.token_start = start
      self.token_end = self.pos
    }
    b'@' => {
      self.pos += 1
      self.token_kind = At
      self.token_start = start
      self.token_end = self.pos
    }
    b'\'' | b'"' => self.scan_string(b)
    b'`' => self.scan_template_chunk(true)
    b'.' =>
      if start + 2 < len && src[start + 1] == b'.' && src[start + 2] == b'.' {
        self.pos += 3
        self.token_kind = DotDotDot
        self.token_start = start
        self.token_end = self.pos
      } else if start + 1 < len && is_ascii_digit(src[start + 1]) {
        self.scan_number()
      } else {
        self.pos += 1
        self.token_kind = Dot
        self.token_start = start
        self.token_end = self.pos
      }
    b'?' =>
      if start + 1 < len {
        let next = src[start + 1]
        if next == b'.' && !(start + 2 < len && is_ascii_digit(src[start + 2])) {
          self.pos += 2
          self.token_kind = QuestionDot
        } else if next == b'?' {
          if start + 2 < len && src[start + 2] == b'=' {
            self.pos += 3
            self.token_kind = QuestionQuestionEq
          } else {
            self.pos += 2
            self.token_kind = QuestionQuestion
          }
        } else {
          self.pos += 1
          self.token_kind = Question
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Question
        self.token_start = start
        self.token_end = self.pos
      }
    b'=' =>
      if start + 1 < len {
        let next = src[start + 1]
        if next == b'>' {
          self.pos += 2
          self.token_kind = Arrow
        } else if next == b'=' {
          if start + 2 < len && src[start + 2] == b'=' {
            self.pos += 3
            self.token_kind = EqEqEq
          } else {
            self.pos += 2
            self.token_kind = EqEq
          }
        } else {
          self.pos += 1
          self.token_kind = Eq
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Eq
        self.token_start = start
        self.token_end = self.pos
      }
    b'!' =>
      if start + 1 < len && src[start + 1] == b'=' {
        if start + 2 < len && src[start + 2] == b'=' {
          self.pos += 3
          self.token_kind = BangEqEq
        } else {
          self.pos += 2
          self.token_kind = BangEq
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Bang
        self.token_start = start
        self.token_end = self.pos
      }
    b'<' =>
      if type_mode {
        self.pos += 1
        self.token_kind = Lt
        self.token_start = start
        self.token_end = self.pos
      } else if start + 1 < len {
        let next = src[start + 1]
        if next == b'=' {
          self.pos += 2
          self.token_kind = LtEq
        } else if next == b'<' {
          if start + 2 < len && src[start + 2] == b'=' {
            self.pos += 3
            self.token_kind = LtLtEq
          } else {
            self.pos += 2
            self.token_kind = LtLt
          }
        } else {
          self.pos += 1
          self.token_kind = Lt
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Lt
        self.token_start = start
        self.token_end = self.pos
      }
    b'>' =>
      if type_mode {
        self.pos += 1
        self.token_kind = Gt
        self.token_start = start
        self.token_end = self.pos
      } else if start + 1 < len {
        let next = src[start + 1]
        if next == b'=' {
          self.pos += 2
          self.token_kind = GtEq
        } else if next == b'>' {
          if start + 2 < len && src[start + 2] == b'>' {
            if start + 3 < len && src[start + 3] == b'=' {
              self.pos += 4
              self.token_kind = GtGtGtEq
            } else {
              self.pos += 3
              self.token_kind = GtGtGt
            }
          } else if start + 2 < len && src[start + 2] == b'=' {
            self.pos += 3
            self.token_kind = GtGtEq
          } else {
            self.pos += 2
            self.token_kind = GtGt
          }
        } else {
          self.pos += 1
          self.token_kind = Gt
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Gt
        self.token_start = start
        self.token_end = self.pos
      }
    b'+' =>
      if start + 1 < len {
        let next = src[start + 1]
        if next == b'+' {
          self.pos += 2
          self.token_kind = PlusPlus
        } else if next == b'=' {
          self.pos += 2
          self.token_kind = PlusEq
        } else {
          self.pos += 1
          self.token_kind = Plus
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Plus
        self.token_start = start
        self.token_end = self.pos
      }
    b'-' =>
      if start + 1 < len {
        let next = src[start + 1]
        if next == b'-' {
          self.pos += 2
          self.token_kind = MinusMinus
        } else if next == b'=' {
          self.pos += 2
          self.token_kind = MinusEq
        } else {
          self.pos += 1
          self.token_kind = Minus
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Minus
        self.token_start = start
        self.token_end = self.pos
      }
    b'*' =>
      if start + 1 < len {
        let next = src[start + 1]
        if next == b'*' {
          if start + 2 < len && src[start + 2] == b'=' {
            self.pos += 3
            self.token_kind = StarStarEq
          } else {
            self.pos += 2
            self.token_kind = StarStar
          }
        } else if next == b'=' {
          self.pos += 2
          self.token_kind = StarEq
        } else {
          self.pos += 1
          self.token_kind = Star
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Star
        self.token_start = start
        self.token_end = self.pos
      }
    b'/' =>
      if !type_mode && self.regex_allowed {
        self.scan_regex()
      } else if start + 1 < len && src[start + 1] == b'=' {
        self.pos += 2
        self.token_kind = SlashEq
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Slash
        self.token_start = start
        self.token_end = self.pos
      }
    b'%' =>
      if start + 1 < len && src[start + 1] == b'=' {
        self.pos += 2
        self.token_kind = PercentEq
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Percent
        self.token_start = start
        self.token_end = self.pos
      }
    b'&' =>
      if start + 1 < len {
        let next = src[start + 1]
        if next == b'&' {
          if start + 2 < len && src[start + 2] == b'=' {
            self.pos += 3
            self.token_kind = AmpAmpEq
          } else {
            self.pos += 2
            self.token_kind = AmpAmp
          }
        } else if next == b'=' {
          self.pos += 2
          self.token_kind = AmpEq
        } else {
          self.pos += 1
          self.token_kind = Amp
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Amp
        self.token_start = start
        self.token_end = self.pos
      }
    b'|' =>
      if start + 1 < len {
        let next = src[start + 1]
        if next == b'|' {
          if start + 2 < len && src[start + 2] == b'=' {
            self.pos += 3
            self.token_kind = PipePipeEq
          } else {
            self.pos += 2
            self.token_kind = PipePipe
          }
        } else if next == b'=' {
          self.pos += 2
          self.token_kind = PipeEq
        } else {
          self.pos += 1
          self.token_kind = Pipe
        }
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Pipe
        self.token_start = start
        self.token_end = self.pos
      }
    b'^' =>
      if start + 1 < len && src[start + 1] == b'=' {
        self.pos += 2
        self.token_kind = CaretEq
        self.token_start = start
        self.token_end = self.pos
      } else {
        self.pos += 1
        self.token_kind = Caret
        self.token_start = start
        self.token_end = self.pos
      }
    b'#' => {
      self.pos += 1
      ignore(self.scan_ident_chars())
      if self.pos == start + 1 {
        raise unexpected_token(src, start, "Unexpected '#'")
      }
      self.token_kind = PrivateIdent
      self.token_start = start
      self.token_end = self.pos
    }
    _ =>
      if is_ascii_digit(b) {
        self.scan_number()
      } else if is_ascii_ident_start(b) ||
        (b == b'\\' && start + 1 < len && src[start + 1] == b'u') ||
        b.to_int() >= 0x80 {
        let has_escape = self.scan_ident_chars()
        self.token_start = start
        self.token_end = self.pos
        self.token_kind = if has_escape {
          Ident
        } else {
          classify_ident(src, start, self.pos)
        }
      } else {
        raise unexpected_token(src, start, "Unexpected character")
      }
  }
}

///|
fn Lexer::next_token(self : Lexer) -> Unit raise StripError {
  self.next_token_internal(false)
}

///|
fn Lexer::next_type_token(self : Lexer) -> Unit raise StripError {
  self.next_token_internal(true)
}

///|
/// Re-lex the current token starting at `token_start` in type mode
/// (e.g. splitting an already-lexed `<<` into `<` or `>>` into `>`).
/// Only `<`, `>`, and `/` depend on `type_mode`; skipping all other tokens
/// avoids re-running stateful template brace stack updates on `{`, `}`, `` ` ``.
fn Lexer::relex_as_type_token(self : Lexer) -> Unit raise StripError {
  if self.token_start >= self.len {
    return
  }
  let b = self.src[self.token_start]
  if b != b'<' && b != b'>' && b != b'/' {
    return
  }
  self.pos = self.token_start
  let saved_prev = self.prev_token_end
  let saved_nl = self.has_line_terminator_before
  self.next_token_internal(true)
  self.prev_token_end = saved_prev
  self.has_line_terminator_before = saved_nl
}

///|
/// Re-lex the current token starting at `token_start` in normal JS mode
/// (e.g. after switching back from type mode to expression mode, or changing `regex_allowed`).
/// Only `<`, `>`, and `/` depend on `type_mode`/`regex_allowed`; skipping all other
/// tokens avoids double-mutating `template_brace_stack` on `{`, `}`, `` ` ``.
fn Lexer::relex_normal(
  self : Lexer,
  allow_regex~ : Bool = self.regex_allowed,
) -> Unit raise StripError {
  self.regex_allowed = allow_regex
  if self.token_start >= self.len {
    return
  }
  let b = self.src[self.token_start]
  if b != b'<' && b != b'>' && b != b'/' {
    return
  }
  self.pos = self.token_start
  let saved_prev = self.prev_token_end
  let saved_nl = self.has_line_terminator_before
  self.next_token_internal(false)
  self.prev_token_end = saved_prev
  self.has_line_terminator_before = saved_nl
}
