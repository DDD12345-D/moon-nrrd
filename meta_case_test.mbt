///| Case 2 (11/23 初审补正): metadata round trip + crop + slice.
///| Construction (synthetic data only) — 3x2 uint8 attached raw
///| array, axis 0 fastest, values 0..5 in linear order:
///|
///|   NRRD0005
///|   # synthetic metadata round-trip case
///|   type: uint8
///|   dimension: 2
///|   sizes: 3 2
///|   encoding: raw
///|   space dimension: 2
///|   space origin: (10,20)
///|   space directions: (2,0) (0,3)
///|   labels: "i" "j"
///|   centers: node cell
///|   sample units: gray
///|   measurement frame: (1,0) (0,1)
///|   synthetic:=round-trip case
///|   # second comment
///|
///|   <00 01 02 03 04 05>
///|
///| Expectations: read -> write-back -> re-read keeps every parsed
///| field (comments compared separately, raw-line content); crop
///| from (1,0) size 2x2 gives [1,2,4,5] with origin (12,20) and
///| unchanged axis directions; slicing the cropped result on axis 0
///| at index 1 shows the removed axis's per-axis fields drop out
///| (labels/centers/directions) while world fields stay.

// ── construction ─────────────────────────────────────────────────

fn case2_header_text() -> String {
  "NRRD0005\n" +
  "# synthetic metadata round-trip case\n" +
  "type: uint8\n" +
  "dimension: 2\n" +
  "sizes: 3 2\n" +
  "encoding: raw\n" +
  "space dimension: 2\n" +
  "space origin: (10,20)\n" +
  "space directions: (2,0) (0,3)\n" +
  "labels: \"i\" \"j\"\n" +
  "centers: node cell\n" +
  "sample units: gray\n" +
  "measurement frame: (1,0) (0,1)\n" +
  "synthetic:=round-trip case\n" +
  "# second comment"
}

fn case2_payload() -> Bytes {
  Bytes::from_array([
    b'\x00',
    b'\x01',
    b'\x02',
    b'\x03',
    b'\x04',
    b'\x05',
  ])
}

fn case2_file() -> Bytes raise @moon-nrrd.NrrdError {
  let head = @moon-nrrd.ascii_to_bytes(case2_header_text() + "\n\n")
  let p = case2_payload()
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

fn c2_beq(a : Bytes, b : Bytes) -> Bool {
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

fn c2_veq(a : Array[Double], b : Array[Double]) -> Bool {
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

fn c2_sarr(a : Array[String]?, b : Array[String]?) -> Bool {
  match (a, b) {
    (Some(x), Some(y)) => {
      if x.length() != y.length() {
        return false
      }
      for i = 0; i < x.length(); i = i + 1 {
        if x[i] != y[i] {
          return false
        }
      }
      true
    }
    (None, None) => true
    _ => false
  }
}

fn c2_kv(a : Array[(String, String)]?, b : Array[(String, String)]?) -> Bool {
  match (a, b) {
    (Some(x), Some(y)) => {
      if x.length() != y.length() {
        return false
      }
      for i = 0; i < x.length(); i = i + 1 {
        if x[i].0 != y[i].0 || x[i].1 != y[i].1 {
          return false
        }
      }
      true
    }
    (None, None) => true
    _ => false
  }
}

fn c2_dirs(a : Array[Array[Double]?], b : Array[Array[Double]?]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    match (a[i], b[i]) {
      (Some(x), Some(y)) =>
        if !c2_veq(x, y) {
          return false
        }
      (None, None) => ()
      _ => return false
    }
  }
  true
}

fn c2_frame(a : Array[Array[Double]]?, b : Array[Array[Double]]?) -> Bool {
  match (a, b) {
    (Some(x), Some(y)) => {
      if x.length() != y.length() {
        return false
      }
      for i = 0; i < x.length(); i = i + 1 {
        if !c2_veq(x[i], y[i]) {
          return false
        }
      }
      true
    }
    (None, None) => true
    _ => false
  }
}

fn c2_parse(file : Bytes) -> @moon-nrrd.NrrdData raise @moon-nrrd.NrrdError {
  let (hbytes, body) = @moon-nrrd.split_header_body(file)
  let h = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(hbytes))
  let values = @moon-nrrd.decode_data(body, h)
  @moon-nrrd.NrrdData::{ header: h, values: values }
}

// ── read + write-back + re-read ──────────────────────────────────

test "case2 parse keeps labels centers sample units frame keyvals comments" {
  let d = c2_parse(case2_file())
  let h = d.header
  assert_true(h.type_name == "uint8" && h.dimension == 2, msg="type/dim")
  assert_true(h.sizes[0] == 3 && h.sizes[1] == 2, msg="sizes 3 2")
  assert_true(h.space_dimension == Some(2), msg="space dimension 2")
  assert_true(
    h.space_origin is Some(o) && c2_veq(o, [10.0, 20.0]),
    msg="origin (10,20)",
  )
  assert_true(
    c2_dirs(h.space_directions, [Some([2.0, 0.0]), Some([0.0, 3.0])]),
    msg="directions (2,0) (0,3)",
  )
  assert_true(c2_sarr(h.labels, Some(["i", "j"])), msg="labels")
  assert_true(c2_sarr(h.centers, Some(["node", "cell"])), msg="centers")
  assert_true(h.sample_units == Some("gray"), msg="sample units")
  assert_true(
    c2_frame(h.measurement_frame, Some([[1.0, 0.0], [0.0, 1.0]])),
    msg="measurement frame identity",
  )
  assert_true(
    c2_kv(h.keyvals, Some([("synthetic", "round-trip case")])),
    msg="keyvals",
  )
  assert_true(
    c2_sarr(h.comments, Some(["# synthetic metadata round-trip case", "# second comment"])),
    msg="comments raw lines",
  )
  assert_true(d.values.length() == 6, msg="6 values")
  for i = 0; i < 6; i = i + 1 {
    assert_true(d.values[i] == i.to_double(), msg="value[\{i}] == \{i}")
  }
}

test "case2 write-back re-read compares every field (comments separate)" {
  let d = c2_parse(case2_file())
  let out = @moon-nrrd.assemble_attached(d.header, d.values)
  let d2 = c2_parse(out)
  let a = d.header
  let b = d2.header
  // structural + spatial fields
  assert_true(a.dimension == b.dimension && a.type_name == b.type_name, msg="dim/type")
  assert_true(a.encoding == b.encoding, msg="encoding")
  assert_true(a.sizes[0] == b.sizes[0] && a.sizes[1] == b.sizes[1], msg="sizes")
  assert_true(a.space_dimension == b.space_dimension, msg="space dimension")
  assert_true(
    c2_veq(a.space_origin.unwrap(), b.space_origin.unwrap()),
    msg="origin",
  )
  assert_true(c2_dirs(a.space_directions, b.space_directions), msg="directions")
  // per-axis metadata
  assert_true(c2_sarr(a.labels, b.labels), msg="labels")
  assert_true(c2_sarr(a.centers, b.centers), msg="centers")
  // basic metadata
  assert_true(a.sample_units == b.sample_units, msg="sample units")
  assert_true(c2_frame(a.measurement_frame, b.measurement_frame), msg="measurement frame")
  // custom key:=value (semantic: decoded key/value pairs)
  assert_true(c2_kv(a.keyvals, b.keyvals), msg="keyvals")
  // comments handled separately: raw-line content, order kept,
  // position within the header is NOT preserved (replayed last)
  assert_true(c2_sarr(a.comments, b.comments), msg="comments")
  // payload bytes
  let (_, body) = @moon-nrrd.split_header_body(out)
  assert_true(c2_beq(body, case2_payload()), msg="payload byte-identical")
  // values
  assert_true(d2.values.length() == 6, msg="value count")
  for i = 0; i < 6; i = i + 1 {
    assert_true(d2.values[i] == i.to_double(), msg="value[\{i}]")
  }
}

test "case2 write-back header text carries every metadata line" {
  let d = c2_parse(case2_file())
  let text = @moon-nrrd.format_header(d.header)
  assert_true(text.contains("labels: \"i\" \"j\""), msg="labels line")
  assert_true(text.contains("centers: node cell"), msg="centers line")
  assert_true(text.contains("sample units: gray"), msg="sample units line")
  assert_true(
    text.contains("measurement frame: (1.0,0.0) (0.0,1.0)"),
    msg="measurement frame line (numeric text normalized to x.0 form)",
  )
  assert_true(text.contains("synthetic:=round-trip case"), msg="keyval line")
  assert_true(text.contains("# synthetic metadata round-trip case"), msg="comment 1")
  assert_true(text.contains("# second comment"), msg="comment 2")
}

// ── crop (1,0) size 2x2 ──────────────────────────────────────────

test "case2 crop (1,0) 2x2 yields [1,2,4,5] origin (12,20) directions unchanged" {
  let d = c2_parse(case2_file())
  let c = @moon-nrrd.crop_data(d, [1, 0], [2, 2])
  assert_true(c.values.length() == 4, msg="4 values")
  assert_true(c.values[0] == 1.0 && c.values[1] == 2.0, msg="[1,2,_,_]")
  assert_true(c.values[2] == 4.0 && c.values[3] == 5.0, msg="[_,_,4,5]")
  let h = c.header
  assert_true(h.dimension == 2, msg="dimension kept")
  assert_true(h.sizes[0] == 2 && h.sizes[1] == 2, msg="sizes 2 2")
  assert_true(
    h.space_origin is Some(o) && c2_veq(o, [12.0, 20.0]),
    msg="origin (12,20) = (10,20) + 1*(2,0)",
  )
  assert_true(
    c2_dirs(h.space_directions, [Some([2.0, 0.0]), Some([0.0, 3.0])]),
    msg="directions unchanged",
  )
  // per-axis fields keep all entries (crop is dimension-preserving)
  assert_true(c2_sarr(h.labels, Some(["i", "j"])), msg="labels kept")
  assert_true(c2_sarr(h.centers, Some(["node", "cell"])), msg="centers kept")
  // basic fields untouched
  assert_true(h.sample_units == Some("gray"), msg="sample units kept")
  assert_true(
    c2_frame(h.measurement_frame, Some([[1.0, 0.0], [0.0, 1.0]])),
    msg="measurement frame kept",
  )
  assert_true(
    c2_kv(h.keyvals, Some([("synthetic", "round-trip case")])),
    msg="keyvals kept",
  )
  assert_true(h.comments is Some(_), msg="comments kept")
}

// ── slice: axis-field correspondence ─────────────────────────────

test "case2 slice axis0@1 drops per-axis fields of the removed axis" {
  let d = c2_parse(case2_file())
  let c = @moon-nrrd.crop_data(d, [1, 0], [2, 2])
  let s = @moon-nrrd.slice_data(c, 0, 1)
  // values: fixed axis 0 at index 1 -> [2, 5] along the remaining axis
  assert_true(s.values.length() == 2, msg="2 values")
  assert_true(s.values[0] == 2.0 && s.values[1] == 5.0, msg="[2,5]")
  let h = s.header
  assert_true(h.dimension == 1, msg="dimension reduced")
  assert_true(h.sizes.length() == 1 && h.sizes[0] == 2, msg="sizes [2]")
  // per-axis fields lose the axis-0 entry, keep axis-1 order
  assert_true(c2_sarr(h.labels, Some(["j"])), msg="labels -> [j]")
  assert_true(c2_sarr(h.centers, Some(["cell"])), msg="centers -> [cell]")
  assert_true(
    c2_dirs(h.space_directions, [Some([0.0, 3.0])]),
    msg="directions -> [(0,3)]",
  )
  // origin += index * direction[0] = (12,20) + 1*(2,0)
  assert_true(
    h.space_origin is Some(o) && c2_veq(o, [14.0, 20.0]),
    msg="origin (14,20)",
  )
  // world-component fields survive the dimension reduction
  assert_true(h.space_dimension == Some(2), msg="space dimension kept")
  assert_true(h.sample_units == Some("gray"), msg="sample units kept")
  assert_true(
    c2_frame(h.measurement_frame, Some([[1.0, 0.0], [0.0, 1.0]])),
    msg="measurement frame kept",
  )
  assert_true(
    c2_kv(h.keyvals, Some([("synthetic", "round-trip case")])),
    msg="keyvals kept",
  )
}

// ── guard: measurement frame needs spatial identity ──────────────

test "case2 measurement frame without space identity is rejected" {
  let text = "NRRD0005\ntype: uint8\ndimension: 2\nsizes: 3 2\nencoding: raw\n" +
    "measurement frame: (1,0) (0,1)"
  let mut msg = ""
  try {
    let _unused = @moon-nrrd.parse_header(text)
  } catch {
    @moon-nrrd.NrrdError(m) => msg = m
  }
  assert_true(
    msg.contains("orientation fields require space or space dimension"),
    msg="got '\{msg}'",
  )
}
