///|
priv enum EditKind {
  /// Replace all non-`\n` and non-`\r` bytes in `[start, end)` with ASCII space `0x20`.
  Blank
  /// Replace a single non-`\n`/non-`\r` byte at `start` (`end == start + 1`).
  ReplaceByte(Byte)
}

///|
priv struct Edit {
  start : Int32
  end : Int32
  kind : EditKind
}

///|
/// Push a plain blanking edit for `[start, end)`.
fn push_blank(edits : Array[Edit], start : Int32, end : Int32) -> Unit {
  if start < end {
    edits.push({ start, end, kind: Blank, })
  }
}

///|
/// Push a blanking edit on `[start, end)` whose first byte is replaced with `prefix`.
fn push_blank_start_with(
  edits : Array[Edit],
  start : Int32,
  end : Int32,
  prefix : Byte,
) -> Unit {
  if start < end {
    edits.push({ start, end: start + 1, kind: ReplaceByte(prefix), })
    if start + 1 < end {
      edits.push({ start: start + 1, end, kind: Blank, })
    }
  }
}

///|
/// Push a blanking edit on `[start, end)` whose last byte (`end - 1`) is replaced with `suffix`.
fn push_blank_end_with(
  edits : Array[Edit],
  start : Int32,
  end : Int32,
  suffix : Byte,
) -> Unit {
  if start < end {
    if start < end - 1 {
      edits.push({ start, end: end - 1, kind: Blank, })
    }
    edits.push({ start: end - 1, end, kind: ReplaceByte(suffix), })
  }
}

///|
fn is_inside_utf8_line_sep(
  buf : FixedArray[Byte],
  idx : Int32,
  len : Int32,
) -> Bool {
  // Check if `idx` is byte 0, 1, or 2 of UTF-8 U+2028 (E2 80 A8) or U+2029 (E2 80 A9).
  if idx + 2 < len &&
    buf[idx] == b'\xE2' &&
    buf[idx + 1] == b'\x80' &&
    (buf[idx + 2] == b'\xA8' || buf[idx + 2] == b'\xA9') {
    return true
  }
  if idx >= 1 &&
    idx + 1 < len &&
    buf[idx - 1] == b'\xE2' &&
    buf[idx] == b'\x80' &&
    (buf[idx + 1] == b'\xA8' || buf[idx + 1] == b'\xA9') {
    return true
  }
  if idx >= 2 &&
    buf[idx - 2] == b'\xE2' &&
    buf[idx - 1] == b'\x80' &&
    (buf[idx] == b'\xA8' || buf[idx] == b'\xA9') {
    return true
  }
  false
}

///|
fn edit_compare(a : Edit, b : Edit) -> Int32 {
  if a.start != b.start {
    a.start - b.start
  } else {
    // Apply `Blank` before `ReplaceByte` at the same offset so a replacement
    // byte is never overwritten by a co-located blanking span.
    let a_rank = match a.kind {
      Blank => 0
      ReplaceByte(_) => 1
    }
    let b_rank = match b.kind {
      Blank => 0
      ReplaceByte(_) => 1
    }
    if a_rank != b_rank {
      a_rank - b_rank
    } else {
      a.end - b.end
    }
  }
}

///|
/// Apply collected fixed-width edits in a single linear pass.
/// - Returns `source` untouched (zero-copy) when `edits` is empty.
/// - Preserves every `\n` (`0x0A`), `\r` (`0x0D`), U+2028, and U+2029 unconditionally.
/// - Guarantees `output.length() == source.length()`.
fn apply_edits(source : Bytes, edits : Array[Edit]) -> Bytes {
  if edits.is_empty() {
    return source
  }
  let len = source.length()
  // Sort only if out of order (fast O(k) check when already monotonic).
  let mut sorted = true
  for i in 1..<edits.length() {
    if edit_compare(edits[i], edits[i - 1]) < 0 {
      sorted = false
      break
    }
  }
  if !sorted {
    edits.sort_by(edit_compare)
  }
  let out = source.to_fixedarray()
  for edit in edits {
    let s = if edit.start < 0 {
      0
    } else if edit.start > len {
      len
    } else {
      edit.start
    }
    let e = if edit.end < s {
      s
    } else if edit.end > len {
      len
    } else {
      edit.end
    }
    match edit.kind {
      Blank => {
        let mut i = s
        while i < e {
          let b = out[i]
          if b == b'\n' || b == b'\r' {
            i += 1
          } else if b == b'\xE2' &&
            i + 2 < e &&
            out[i + 1] == b'\x80' &&
            (out[i + 2] == b'\xA8' || out[i + 2] == b'\xA9') {
            // Preserve UTF-8 U+2028 (LS) and U+2029 (PS) line terminators.
            i += 3
          } else {
            out[i] = b' '
            i += 1
          }
        }
      }
      ReplaceByte(ch) =>
        if s < len {
          let b = out[s]
          if b != b'\n' && b != b'\r' && !is_inside_utf8_line_sep(out, s, len) {
            out[s] = ch
          }
        }
    }
  }
  // On native/wasm, `Bytes::from_array` reuses `out` in-place with zero extra copy
  // because `out` is uniquely owned here.
  Bytes::from_array(out)
}
