///|
#export_name("strip_ts")
pub fn strip_ts(source : String) -> String {
  try @ts_strip.strip(source) catch {
    @ts_strip.StripError::UnsupportedSyntax(message~, offset~, line~, col~) =>
      "ERR:UnsupportedSyntax:\{line}:\{col}:\{offset}:\{message}"
    @ts_strip.StripError::UnexpectedToken(message~, offset~, line~, col~) =>
      "ERR:UnexpectedToken:\{line}:\{col}:\{offset}:\{message}"
  } noraise {
    out => "OK:" + out
  }
}
