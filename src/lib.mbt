///|
/// Type-stripping mode. MVP supports TypeScript (`Ts`).
#derive(Eq, Debug)
pub(all) enum StripMode {
  Ts
}

///|
/// Strip erasable TypeScript syntax from UTF-8 `Bytes` while preserving
/// exact byte length and 100% of `\n` / `\r` line breaks.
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
  ignore(mode)
  if source.is_empty() {
    return source
  }
  let parser = Parser::new(source)
  parser.parse_program()
  apply_edits(source, parser.edits)
}

///|
/// Strip erasable TypeScript syntax from a `String`.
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
  let out = strip_utf8(bytes, mode~)
  @utf8.decode_lossy(out)
}
