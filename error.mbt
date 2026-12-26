///|
/// Type stripping error with 0-based UTF-8 byte offset and 1-based line/column.
#derive(Eq, Debug)
pub(all) suberror StripError {
  UnsupportedSyntax(
    message~ : String,
    offset~ : Int32,
    line~ : Int32,
    col~ : Int32,
  )
  UnexpectedToken(
    message~ : String,
    offset~ : Int32,
    line~ : Int32,
    col~ : Int32,
  )
}

///|
pub impl Show for StripError with fn output(self, logger) {
  match self {
    UnsupportedSyntax(message~, offset~, line~, col~) =>
      logger.write_string(
        "UnsupportedSyntax(\{line}:\{col}, offset \{offset}): \{message}",
      )
    UnexpectedToken(message~, offset~, line~, col~) =>
      logger.write_string(
        "UnexpectedToken(\{line}:\{col}, offset \{offset}): \{message}",
      )
  }
}

///|
/// Compute 1-based `(line, col)` lazily on the error path from a UTF-8 byte offset.
/// - `\r\n`, lone `\n`, and lone `\r` each count as one line break.
/// - UTF-8 lead bytes (`(b & 0xC0) != 0x80`) each advance `col` by 1.
fn compute_line_col(source : Bytes, offset : Int32) -> (Int32, Int32) {
  let limit = if offset < 0 {
    0
  } else if offset > source.length() {
    source.length()
  } else {
    offset
  }
  let mut line = 1
  let mut col = 1
  let mut i = 0
  while i < limit {
    let b = source[i]
    if b == b'\r' {
      line += 1
      col = 1
      if i + 1 < limit && source[i + 1] == b'\n' {
        i += 2
      } else {
        i += 1
      }
    } else if b == b'\n' {
      line += 1
      col = 1
      i += 1
    } else if b == b'\xE2' &&
      i + 2 < limit &&
      source[i + 1] == b'\x80' &&
      (source[i + 2] == b'\xA8' || source[i + 2] == b'\xA9') {
      // UTF-8 U+2028 (LS) / U+2029 (PS)
      line += 1
      col = 1
      i += 3
    } else {
      if (b.to_int() & 0xC0) != 0x80 {
        col += 1
      }
      i += 1
    }
  }
  (line, col)
}

///|
fn unsupported_syntax(
  source : Bytes,
  offset : Int32,
  message : String,
) -> StripError {
  let clamped = if offset < 0 {
    0
  } else if offset > source.length() {
    source.length()
  } else {
    offset
  }
  let (line, col) = compute_line_col(source, clamped)
  UnsupportedSyntax(message~, offset=clamped, line~, col~)
}

///|
fn unexpected_token(
  source : Bytes,
  offset : Int32,
  message : String,
) -> StripError {
  let clamped = if offset < 0 {
    0
  } else if offset > source.length() {
    source.length()
  } else {
    offset
  }
  let (line, col) = compute_line_col(source, clamped)
  UnexpectedToken(message~, offset=clamped, line~, col~)
}
