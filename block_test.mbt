///| Case 1 (11/23 初审补正): block fixed-size opaque round trip.
///| Construction (synthetic data only) — attached raw file bytes:
///|
///|   NRRD0005
///|   type: block
///|   block size: 3
///|   dimension: 1
///|   sizes: 2
///|   encoding: raw
///|
///|   <00 7F FF 10 20 30>
///|
///| Expectation: two 3-byte elements [00 7F FF] and [10 20 30];
///| write-back and re-read must preserve block size, order and all
///| six payload bytes exactly. Error cases: missing block size,
///| zero block size, negative block size, truncated payload,
///| ascii+block incompatibility. block is a STANDARD fixed-size
///| opaque element type (spec §5) — not vendor-specific.

// ── construction ─────────────────────────────────────────────────

fn case1_header_text() -> String {
  "NRRD0005\ntype: block\nblock size: 3\ndimension: 1\nsizes: 2\nencoding: raw"
}

fn case1_payload() -> Bytes {
  Bytes::from_array([
    b'\x00',
    b'\x7F',
    b'\xFF',
    b'\x10',
    b'\x20',
    b'\x30',
  ])
}

///| Full attached file: header text + blank line + payload.
fn case1_file() -> Bytes raise @moon-nrrd.NrrdError {
  let head = @moon-nrrd.ascii_to_bytes(case1_header_text() + "\n\n")
  let p = case1_payload()
  let n = head.length()
  let out = Array::make(n + p.length(), b'\x00')
  for i = 0; i < n; i = i + 1 {
    out[i] = head[i]
  }
  for i = 0; i < p.length(); i = i + 1 {
    out[n + i] = p[i]
  }
  Bytes::from_array(out)
}

// ── helpers ──────────────────────────────────────────────────────

fn b_eq(a : Bytes, b : Bytes) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

fn hex_digit(v : Int) -> Char {
  if v < 10 {
    (48 + v).unsafe_to_char()
  } else {
    (65 + v - 10).unsafe_to_char()
  }
}

fn b_hex(b : Bytes) -> String {
  let out = StringBuilder()
  for i = 0; i < b.length(); i = i + 1 {
    let v = b[i].to_int()
    out.write_char(hex_digit(v / 16))
    out.write_char(hex_digit(v % 16))
    if i + 1 < b.length() {
      out.write_char(' ')
    }
  }
  out.to_string()
}

fn parse_err(text : String) -> String {
  try {
    let _unused = @moon-nrrd.parse_header(text)
    ""
  } catch {
    @moon-nrrd.NrrdError(m) => m
  }
}

///| decode_block error message on given header text + payload.
fn decode_block_err(text : String, payload : Bytes) -> String {
  try {
    let h = @moon-nrrd.parse_header(text)
    let _unused = @moon-nrrd.decode_block(payload, h)
    ""
  } catch {
    @moon-nrrd.NrrdError(m) => m
  }
}

// ── round trip ───────────────────────────────────────────────────

test "case1 block fixed-size round trip preserves bytes and order" {
  // read: split + parse + decode
  let (hbytes, body) = @moon-nrrd.split_header_body(case1_file())
  let h = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(hbytes))
  assert_true(h.type_name == "block", msg="type_name")
  assert_true(h.block_size == Some(3), msg="block_size == Some(3)")
  assert_true(h.dimension == 1 && h.sizes.length() == 1 && h.sizes[0] == 2, msg="sizes [2]")
  assert_true(h.encoding == "raw", msg="encoding")
  assert_true(b_eq(body, case1_payload()), msg="payload bytes exact")
  let blocks = @moon-nrrd.decode_block(body, h)
  assert_true(blocks.length() == 2, msg="two elements")
  assert_true(b_hex(blocks[0]) == "00 7F FF", msg="element 0 = 00 7F FF")
  assert_true(b_hex(blocks[1]) == "10 20 30", msg="element 1 = 10 20 30")
  // write-back: header + payload reassembled as one attached file
  let out = @moon-nrrd.assemble_attached_blocks(h, blocks)
  let (hbytes2, body2) = @moon-nrrd.split_header_body(out)
  let h2 = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(hbytes2))
  assert_true(h2.block_size == Some(3), msg="write-back keeps block size")
  assert_true(b_eq(body2, case1_payload()), msg="write-back payload byte-identical: \{b_hex(body2)}")
  let blocks2 = @moon-nrrd.decode_block(body2, h2)
  assert_true(blocks2.length() == 2, msg="write-back two elements")
  assert_true(b_eq(blocks2[0], blocks[0]) && b_eq(blocks2[1], blocks[1]), msg="element order preserved")
}

test "case1 write-back header text is canonical and re-parsable" {
  let (hbytes, _) = @moon-nrrd.split_header_body(case1_file())
  let h = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(hbytes))
  let text = @moon-nrrd.format_header(h)
  assert_true(text.contains("type: block"), msg="type line")
  assert_true(text.contains("block size: 3"), msg="block size line")
  assert_true(!text.contains("endian"), msg="block needs no endian")
  let h2 = @moon-nrrd.parse_header(text)
  assert_true(h2.block_size == Some(3) && h2.sizes[0] == 2, msg="re-parse equal")
}

// ── error cases (public API + actual message) ────────────────────

test "case1 error: missing block size rejected at parse_header" {
  let m = parse_err(
    "NRRD0005\ntype: block\ndimension: 1\nsizes: 2\nencoding: raw",
  )
  assert_true(
    m.contains("block size is necessary"),
    msg="want 'block size is necessary', got '\{m}'",
  )
}

test "case1 error: zero block size rejected at parse_header" {
  let m = parse_err(
    "NRRD0005\ntype: block\nblock size: 0\ndimension: 1\nsizes: 2\nencoding: raw",
  )
  assert_true(
    m.contains("block size must be positive"),
    msg="want 'block size must be positive', got '\{m}'",
  )
}

test "case1 error: negative block size rejected at parse_header" {
  let m = parse_err(
    "NRRD0005\ntype: block\nblock size: -3\ndimension: 1\nsizes: 2\nencoding: raw",
  )
  assert_true(
    m.contains("block size must be positive"),
    msg="want 'block size must be positive', got '\{m}'",
  )
}

test "case1 error: truncated payload rejected at decode_block" {
  let short = Bytes::from_array([b'\x00', b'\x7F', b'\xFF', b'\x10', b'\x20'])
  let m = decode_block_err(case1_header_text(), short)
  assert_true(
    m.contains("truncated data: need 6 bytes, have 5"),
    msg="want truncated message, got '\{m}'",
  )
}

test "case1 error: ascii incompatible with block at parse_header and decode_block" {
  let m1 = parse_err(
    "NRRD0005\ntype: block\nblock size: 3\ndimension: 1\nsizes: 2\nencoding: ascii",
  )
  assert_true(
    m1.contains("ascii encoding is not possible with block type"),
    msg="parse_header: got '\{m1}'",
  )
  // constructed-header path (parse already normalized) also rejects
  let m2 = decode_block_err(
    "NRRD0005\ntype: block\nblock size: 3\ndimension: 1\nsizes: 2\nencoding: ascii",
    Bytes::new(0),
  )
  assert_true(
    m2.contains("ascii encoding is not possible with block type"),
    msg="decode_block: got '\{m2}'",
  )
}

test "case1 error: element longer/shorter than block size rejected at encode_block" {
  let (hbytes, _) = @moon-nrrd.split_header_body(case1_file())
  let h = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(hbytes))
  let bad : Array[Bytes] = [
    Bytes::from_array([b'\x01', b'\x02']),
    Bytes::from_array([b'\x10', b'\x20', b'\x30']),
  ]
  let mut msg = ""
  try {
    let _unused = @moon-nrrd.encode_block(bad, h)
  } catch {
    @moon-nrrd.NrrdError(m) => msg = m
  }
  assert_true(
    msg.contains("block element 0 has length 2, expected block size 3"),
    msg="want element length message, got '\{msg}'",
  )
}

test "case1 block size on non-block type rejected at parse_header" {
  let m = parse_err(
    "NRRD0005\ntype: uint8\nblock size: 3\ndimension: 1\nsizes: 2\nencoding: raw",
  )
  assert_true(
    m.contains("block size is invalid for non-block types"),
    msg="want 'invalid for non-block types', got '\{m}'",
  )
}
