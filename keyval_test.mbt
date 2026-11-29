///| Custom key:=value full-file round-trip regression (11/23 复核追加).
///| Per review: attached raw file with fixed fields
///|   NRRD0005 / type: uint8 / dimension: 1 / sizes: 1 / encoding: raw
///| then ONE custom key:=value line, blank line, single byte 0x41.
///| Pipeline: split_header_body -> parse_header -> decode_data ->
///| assemble_attached -> re-read -> compare standard fields, key and
///| value, and payload byte.
///|
///| Cases:
///|   1. source:=demo        -> key "source"
///|   2. source :=demo       -> key "source " (trailing space is part
///|      of the key per spec §1.2, preserved on write-back)
///|   3. type:=demo          -> key "type" coexisting with the
///|      standard field `type: uint8` (distinct namespaces)
///|   4./5. spec-escaped keys (§1.2) round-trip: backslash and
///|      newline escapes in the KEY as well as the value.
///| Illegal-input guards (empty key, ':=' in key, '#' start, real
///| CR in strings) are kept.

// ── helpers ──────────────────────────────────────────────────────

///| Full attached file for one keyval line: fixed fields + the
///| keyval line + blank line + payload byte 0x41.
fn kv_file(kv_line : String) -> Bytes raise @moon-nrrd.NrrdError {
  let head = "NRRD0005\ntype: uint8\ndimension: 1\nsizes: 1\nencoding: raw\n" +
    kv_line + "\n\n"
  let out = Array::make(@moon-nrrd.ascii_to_bytes(head).length() + 1, b'\x00')
  let hb = @moon-nrrd.ascii_to_bytes(head)
  for i = 0; i < hb.length(); i = i + 1 {
    out[i] = hb[i]
  }
  out[hb.length()] = b'\x41'
  Bytes::from_array(out)
}

///| Read -> write back -> read again. Returns "" when every compared
///| item matches (standard fields, single key/value pair, payload
///| byte); otherwise a description of the first mismatch.
fn kv_roundtrip_err(
  kv_line : String,
  want_key : String,
  want_val : String,
) -> String {
  try {
    let (hb, body) = @moon-nrrd.split_header_body(kv_file(kv_line))
    let h = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(hb))
    let vals = @moon-nrrd.decode_data(body, h)
    // first read expectations
    if h.type_name != "uint8" || h.dimension != 1 || h.sizes[0] != 1 {
      return "first read: standard fields mismatch"
    }
    if vals.length() != 1 || vals[0] != 65.0 {
      return "first read: payload value != 65"
    }
    match h.keyvals {
      Some(kvs) => {
        if kvs.length() != 1 {
          return "first read: expected 1 keyval, got \{kvs.length()}"
        }
        if kvs[0].0 != want_key {
          return "first read: key '\{kvs[0].0}' != '\{want_key}'"
        }
        if kvs[0].1 != want_val {
          return "first read: value '\{kvs[0].1}' != '\{want_val}'"
        }
      }
      None => return "first read: keyvals missing"
    }
    // write back and re-read
    let out = @moon-nrrd.assemble_attached(h, vals)
    let (hb2, body2) = @moon-nrrd.split_header_body(out)
    let h2 = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(hb2))
    let vals2 = @moon-nrrd.decode_data(body2, h2)
    if h2.type_name != "uint8" || h2.dimension != 1 || h2.sizes[0] != 1 {
      return "re-read: standard fields mismatch"
    }
    if vals2.length() != 1 || vals2[0] != 65.0 {
      return "re-read: payload value != 65"
    }
    if body2.length() != 1 || body2[0] != b'\x41' {
      return "re-read: payload byte != 0x41"
    }
    match h2.keyvals {
      Some(kvs) => {
        if kvs.length() != 1 {
          return "re-read: expected 1 keyval, got \{kvs.length()}"
        }
        if kvs[0].0 != want_key {
          return "re-read: key '\{kvs[0].0}' != '\{want_key}'"
        }
        if kvs[0].1 != want_val {
          return "re-read: value '\{kvs[0].1}' != '\{want_val}'"
        }
      }
      None => return "re-read: keyvals missing"
    }
    ""
  } catch {
    @moon-nrrd.NrrdError(m) => "raised: \{m}"
  }
}

// ── three review cases, full-file round trip ─────────────────────

test "keyval round trip: source:=demo" {
  let m = kv_roundtrip_err("source:=demo", "source", "demo")
  assert_true(m == "", msg=m)
}

test "keyval round trip: key keeps the space before the delimiter" {
  // `source :=demo` -> key "source " (one trailing space), value "demo"
  let m = kv_roundtrip_err("source :=demo", "source ", "demo")
  assert_true(m == "", msg=m)
}

test "keyval round trip: standard field and same-name key coexist" {
  // `type:=demo` beside `type: uint8`: both must survive the round trip
  let m = kv_roundtrip_err("type:=demo", "type", "demo")
  assert_true(m == "", msg=m)
}

///|
test "standard field values can contain the key-value delimiter" {
  let (head, body) = @moon-nrrd.split_header_body(
    kv_file("content: x:=y\nlabels: \"x:=y\"\nsample units: x:=y"),
  )
  let h = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(head))
  let (written, data) = @moon-nrrd.split_header_body(
    @moon-nrrd.assemble_attached(h, @moon-nrrd.read_data(body, h)),
  )
  let reread = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(written))
  for header in [h, reread] {
    assert_eq(header.content, Some("x:=y"))
    assert_eq(header.labels, Some(["x:=y"]))
    assert_eq(header.sample_units, Some("x:=y"))
    assert_true(header.keyvals is None)
  }
  assert_eq(data, body)
}

///|
test "a detached filename can contain the key-value delimiter" {
  let h = @moon-nrrd.parse_header(
    "NRRD0005\ntype: uint8\ndimension: 1\nsizes: 1\nencoding: raw\ndata file: x:=y.raw\n",
  )
  let reread = @moon-nrrd.parse_header(@moon-nrrd.format_header(h))
  for header in [h, reread] {
    assert_eq(header.data_file, Some("x:=y.raw"))
    assert_true(header.keyvals is None)
    assert_eq(@moon-nrrd.read_data(b"\x2a", header), [42.0])
  }
}

///|
test "custom keys keep colons and values keep a second delimiter" {
  for (line, key) in [
    ("custom: detail:=x:=y", "custom: detail"),
    ("content:tag:=x:=y", "content:tag"),
    ("content:=x:=y", "content"),
  ] {
    let m = kv_roundtrip_err(line, key, "x:=y")
    assert_true(m == "", msg=m)
  }
}

///|
test "custom key writer rejects a key that starts like a standard field" {
  let result = Ok(@moon-nrrd.format_keyval_line("content: detail", "value")) catch {
    error => Err(error)
  }
  assert_true(result is Err(@moon-nrrd.NrrdError(message)) && message.contains("standard field"))
}

// ── spec-escaped keys (§1.2) round trip ──────────────────────────

test "keyval round trip: backslash escape in key" {
  // raw line `a\\b:=v` -> key "a\b"; write-back regenerates `a\\b:=v`
  let m = kv_roundtrip_err("a\\\\b:=v", "a\\b", "v")
  assert_true(m == "", msg=m)
}

test "keyval round trip: newline escape in key" {
  // raw line `a\nb:=v` -> key with a real newline; write-back escapes it
  let m = kv_roundtrip_err("a\\nb:=v", "a\nb", "v")
  assert_true(m == "", msg=m)
}

test "keyval round trip: escapes in value" {
  let m = kv_roundtrip_err("k:=a\\\\b\\nc", "k", "a\\b\nc")
  assert_true(m == "", msg=m)
}

// ── guards kept (illegal input / real-newline protection) ────────

test "keyval write guards still reject illegal keys and values" {
  let mut msg = ""
  try {
    let _unused = @moon-nrrd.format_keyval_line("a:=b", "x")
  } catch {
    @moon-nrrd.NrrdError(e) => msg = e
  }
  assert_true(msg.contains("':='"), msg="':=' in key: \{msg}")
  msg = ""
  try {
    let _unused = @moon-nrrd.format_keyval_line("#c", "x")
  } catch {
    @moon-nrrd.NrrdError(e) => msg = e
  }
  assert_true(msg.contains("#"), msg="'#' key: \{msg}")
  msg = ""
  try {
    let _unused = @moon-nrrd.format_keyval_line("", "x")
  } catch {
    @moon-nrrd.NrrdError(e) => msg = e
  }
  assert_true(msg.contains("empty"), msg="empty key: \{msg}")
  msg = ""
  try {
    let _unused = @moon-nrrd.format_keyval_line("k", "a\rb")
  } catch {
    @moon-nrrd.NrrdError(e) => msg = e
  }
  assert_true(msg.contains("control"), msg="CR in value: \{msg}")
}
