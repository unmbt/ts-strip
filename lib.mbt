///|
/// Type-stripping mode. MVP supports TypeScript (`Ts`).
#derive(Eq, Debug)
pub(all) enum StripMode {
  Ts
}

///|
fn strip_utf8_internal(
  source : Bytes,
  mode~ : StripMode = Ts,
) -> (Bytes, Bool) raise StripError {
  ignore(mode)
  if source.is_empty() {
    return (source, true)
  }
  let parser = Parser::new(source)
  parser.parse_program()
  if parser.edits.is_empty() {
    (source, true)
  } else {
    (apply_edits(source, parser.edits), false)
  }
}

///|
/// Strip erasable TypeScript syntax from UTF-8 `Bytes` while preserving
/// exact byte length and 100% of `\n`, `\r`, U+2028, and U+2029 line breaks.
///
/// Pure JavaScript inputs without erasable TypeScript syntax return `source`
/// untouched with zero extra copy.
///
/// # Example
/// ```mbt check
/// test {
///   let out = @ts_strip.strip_utf8(b"const x: number = 1;")
///   inspect(out == b"const x         = 1;", content="true")
/// }
/// ```
pub fn strip_utf8(
  source : Bytes,
  mode~ : StripMode = Ts,
) -> Bytes raise StripError {
  strip_utf8_internal(source, mode~).0
}

///|
/// Strip erasable TypeScript syntax from a `String`.
///
/// Pure JavaScript inputs without erasable TypeScript syntax return `source`
/// directly without decoding back from UTF-8.
///
/// # Example
/// ```mbt check
/// test {
///   let js = @ts_strip.strip(
///     "function add(a: number, b: number): number { return a + b; }",
///   )
///   inspect(
///     js,
///     content="function add(a        , b        )         { return a + b; }",
///   )
/// }
/// ```
pub fn strip(
  source : String,
  mode~ : StripMode = Ts,
) -> String raise StripError {
  if source.is_empty() {
    return source
  }
  let bytes = @utf8.encode(source)
  let (out, unchanged) = strip_utf8_internal(bytes, mode~)
  if unchanged {
    source
  } else {
    @utf8.decode_lossy(out)
  }
}
