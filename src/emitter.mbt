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
/// Apply collected fixed-width edits in a single linear pass.
/// - Returns `source` untouched (zero-copy) when `edits` is empty.
/// - Preserves every `\n` (`0x0A`) and `\r` (`0x0D`) byte unconditionally.
/// - Guarantees `output.length() == source.length()`.
fn apply_edits(source : Bytes, edits : Array[Edit]) -> Bytes {
  if edits.is_empty() {
    return source
  }
  let len = source.length()
  // Sort only if out of order (fast O(k) check when already monotonic).
  let mut sorted = true
  for i in 1..<edits.length() {
    if edits[i].start < edits[i - 1].start {
      sorted = false
      break
    }
  }
  if !sorted {
    edits.sort_by((a, b) => {
      if a.start != b.start {
        a.start - b.start
      } else {
        a.end - b.end
      }
    })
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
      Blank =>
        for i in s..<e {
          let b = out[i]
          if b != b'\n' && b != b'\r' {
            out[i] = b' '
          }
        }
      ReplaceByte(ch) =>
        if s < len {
          let b = out[s]
          if b != b'\n' && b != b'\r' {
            out[s] = ch
          }
        }
    }
  }
  Bytes::from_array(out)
}
