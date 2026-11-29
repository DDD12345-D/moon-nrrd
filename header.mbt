///| Minimal NRRD header parser for the G1 probe.
///| Field names are matched case-insensitively with spaces removed
///| (`data file` == `datafile`), per the NRRD format specification
///| (https://teem.sourceforge.net/nrrd/format.html).
///| Magic policy (spec §1.1): the first line must be exactly `NRRD0005`
///| (v1 supports that version only; other versions/suffixes/garbage are
///| rejected). Field-specification uniqueness (spec §1.2): every
///| `field: desc` line may appear at most once (alias/case folded);
///| `key:=value` custom pairs may repeat.

///| Skip counts default to zero. The corresponding
///| `*_skip_zero_explicit` flag controls emission when that count is zero.
pub(all) struct NrrdHeader {
  dimension : Int
  sizes : Array[Int]
  type_name : String
  encoding : String
  endian : String?
  data_file : String?
  space : String?
  space_dimension : Int?
  space_origin : Array[Double]?
  space_directions : Array[Array[Double]?]
  space_units : Array[String]?
  labels : Array[String]?
  kinds : Array[String]?
  content : String?
  line_skip : Int
  byte_skip : Int
  line_skip_zero_explicit : Bool
  byte_skip_zero_explicit : Bool
  list_filenames : Array[String]?
  data_file_subdim : Int?
  block_size : Int?
  centers : Array[String]?
  sample_units : String?
  measurement_frame : Array[Array[Double]]?
  keyvals : Array[(String, String)]?
  comments : Array[String]?
  metadata : NrrdMetadata?
}

///| Header text length budget (G2 v2 §7.2). Enforced both at the
///| split_header_body entry AND in parse_header itself so direct
///| callers cannot bypass it. 1 MiB is far above real headers
///| (typically < 64 KiB) and bounds malformed input.
fn max_header_bytes() -> Int {
  1048576
}

///| Dimension cap (G2 v2 §7.2).
fn max_dimension() -> Int {
  16
}

///|
fn char_at(s : String, i : Int) -> Char {
  match s.get_char(i) {
    Some(c) => c
    None => panic()
  }
}

///| Bytes -> String treating every byte as an ASCII code point.
///| (`Bytes::to_string` decodes UTF-16 on this toolchain and garbles
///| real file bytes; NRRD headers are ASCII by specification.)
pub fn bytes_to_ascii(b : Bytes) -> String {
  String::from_array(Array::makei(b.length(), i => b[i].to_int().unsafe_to_char()))
}

///| String -> Bytes treating every code unit as an ASCII code point.
///| v1 encoding contract: writable strings are ASCII only (NRRD
///| headers are ASCII by specification). Any code point outside
///| U+0000..U+007F is REJECTED with NrrdError — never silently
///| truncated to its low byte (U+010A would become 0x0A and inject
///| a newline into the header) and never panic on supplementary-plane
///| UTF-16 traversal (missing code units raise instead).
pub fn ascii_to_bytes(s : String) -> Bytes raise NrrdError {
  let n = s.length()
  let out : Array[Byte] = []
  let mut i = 0
  while i < n {
    match s.get_char(i) {
      Some(c) => {
        let v = c.to_int()
        if v > 127 {
          raise NrrdError(
            "ascii_to_bytes: non-ASCII code point \{v.to_string()} is not representable",
          )
        }
        out.push(v.to_byte())
      }
      None => raise NrrdError(
        "ascii_to_bytes: invalid UTF-16 code unit at index \{i.to_string()}",
      )
    }
    i = i + 1
  }
  Bytes::from_array(out)
}

///| `s[a:b]` slice as an owned String.
fn slice_str(s : String, a : Int, b : Int) -> String {
  s[a:b].to_owned()
}

///|
fn is_ws(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\r' || c == '\n' || c.to_int() == 11 || c.to_int() == 12
}

///| Parse a decimal integer into Int64 with overflow checks.
///| Accumulates as a non-positive Int64 so the asymmetry of the
///| range is handled naturally: -2^63 is representable while +2^63
///| is not. Rejects BEFORE wraparound; handles '+'/'-' and the
///| Int64 minimum correctly; returns None on empty input, stray
///| characters, or out-of-range values. Used for data values that
///| must cover the full uint32 range (2^32-1 does not fit Int).
fn parse_int64_str(s : String) -> Int64? {
  let n = s.length()
  let mut i = 0
  let mut neg = false
  if n == 0 {
    return None
  }
  let c0 = char_at(s, 0)
  if c0 == '-' {
    neg = true
    i = 1
  } else if c0 == '+' {
    i = 1
  }
  let min_int64 = -9223372036854775807L - 1L
  let mut acc = 0L // running magnitude, stored negated (acc <= 0)
  let mut any = false
  while i < n {
    let c = char_at(s, i)
    if c.is_ascii_digit() {
      let d = (c.to_int() - 48).to_int64()
      // need acc * 10 - d >= min_int64 (truncating division rounds
      // toward zero on a negative numerator = ceil, which is safe)
      if acc < (min_int64 + d) / 10L {
        return None
      }
      acc = acc * 10L - d
      any = true
      i = i + 1
    } else {
      return None
    }
  }
  if !any {
    return None
  }
  if neg {
    Some(acc)
  } else {
    // positive magnitude must fit in Int64 max (= |min| - 1)
    if acc < -9223372036854775807L {
      return None
    }
    Some(0L - acc)
  }
}

///| Parse a decimal integer with overflow checks into Int (32-bit).
///| Accumulates in Int64 and rejects BEFORE wraparound
///| (regression: ASCII "4294967297" used to wrap to 1 and be
///| silently accepted — audit-overflow-int16.nrrd). Handles sign
///| and the Int minimum -2147483648 correctly; returns None on
///| empty input, stray characters, or values outside Int range.
fn parse_int_str(s : String) -> Int? {
  match parse_int64_str(s) {
    Some(v) =>
      if v >= -2147483648L && v <= 2147483647L {
        Some(v.to_int())
      } else {
        None
      }
    None => None
  }
}

///| NRRD §2 recognizes specials by substring, in this order.
fn parse_float_special(token : String) -> Double? {
  let lower = token.to_lower()
  if lower.contains("nan") {
    Some(@double.not_a_number)
  } else if lower.contains("-inf") {
    Some(@double.neg_infinity)
  } else if lower.contains("inf") {
    Some(@double.infinity)
  } else {
    None
  }
}

///| Parse a decimal double using the core conversion (correctly
///| rounded, bounded work). The hand-rolled parser was replaced
///| after review: its exponent accumulated in Int without bounds
///| and scaled by a linear loop. Returns None on malformed input.
fn parse_decimal_double(s : String) -> Double? {
  try {
    Some(@string.parse_double(s))
  } catch {
    _ => None
  }
}

///|
fn parse_double_str(s : String) -> Double? {
  match parse_float_special(s) {
    Some(value) => Some(value)
    None => parse_decimal_double(s)
  }
}

///|
fn split_ws_tokens(s : String) -> Array[String] {
  let out : Array[String] = []
  let n = s.length()
  let mut i = 0
  while i < n {
    while i < n && (s.get_char(i) is Some(c) && is_ws(c)) {
      i = i + 1
    }
    let start = i
    while i < n && !(s.get_char(i) is Some(c) && is_ws(c)) {
      i = i + 1
    }
    if i > start {
      out.push(slice_str(s, start, i))
    }
  }
  out
}

///| Tokens of quoted strings (`"a" "b"`) or bare words (kinds).
///| Inside double quotes the ONLY escape is `\"` (spec §1.6: "double
///| quotes may be included by escaping them (`\"`), but no other form
///| of escaping is supported") — a backslash before anything else is
///| a literal backslash. NOTE: pynrrd lexes quoted lists with POSIX
///| shlex rules, where `\\` collapses to one backslash; files whose
///| labels contain backslashes may therefore differ between readers.
fn parse_quoted_tokens(s : String, require_quotes~ : Bool = false) -> Array[String] raise NrrdError {
  let out : Array[String] = []
  let n = s.length()
  let mut i = 0
  while i < n {
    while i < n && is_ws(char_at(s, i)) {
      i = i + 1
    }
    if i >= n {
      break
    }
    if char_at(s, i) == '"' {
      i = i + 1
      let buf = StringBuilder()
      let mut closed = false
      while i < n && !closed {
        let c = char_at(s, i)
        if c == '\\' && i + 1 < n && char_at(s, i + 1) == '"' {
          buf.write_char('"')
          i = i + 2
        } else if c == '"' {
          closed = true
          i = i + 1
        } else {
          buf.write_char(c)
          i = i + 1
        }
      }
      if require_quotes && (!closed || (i < n && !is_ws(char_at(s, i)))) {
        raise NrrdError("units: expected a closed quoted string followed by whitespace or end")
      }
      out.push(buf.to_string())
    } else {
      if require_quotes {
        raise NrrdError("units: expected a quoted string")
      }
      let start = i
      while i < n && !is_ws(char_at(s, i)) {
        i = i + 1
      }
      out.push(slice_str(s, start, i))
    }
  }
  out
}

///| Parse `(1.5,0,0)` style vector.
fn parse_paren_vec(s : String, field : String) -> Array[Double] raise NrrdError {
  let n = s.length()
  let mut l = -1
  let mut r = -1
  let mut i = 0
  while i < n {
    if char_at(s, i) == '(' && l < 0 {
      l = i
    }
    if char_at(s, i) == ')' {
      r = i
    }
    i = i + 1
  }
  if l < 0 || r <= l {
    raise NrrdError("\{field}: cannot parse vector '\{s}'")
  }
  let inner = slice_str(s, l + 1, r)
  let parts = split_ws_tokens(inner.replace_all(old=",", new=" "))
  let out : Array[Double] = []
  for p in parts {
    match parse_double_str(p) {
      Some(v) => out.push(v)
      None => raise NrrdError("\{field}: cannot parse number '\{p}'")
    }
  }
  out
}

///| Parse `space directions` value: `none (1,0,0) (0,2,0)` etc.
fn parse_directions(s : String) -> Array[Array[Double]?] raise NrrdError {
  let out : Array[Array[Double]?] = []
  let n = s.length()
  let mut i = 0
  while i < n {
    let c = char_at(s, i)
    if is_ws(c) {
      i += 1
    } else if c == '(' {
      let mut r = i
      while r < n && char_at(s, r) != ')' {
        r = r + 1
      }
      if r >= n {
        raise NrrdError("space directions: unbalanced paren")
      }
      out.push(Some(parse_paren_vec(slice_str(s, i, r + 1), "space directions")))
      i = r + 1
    } else {
      let start = i
      while i < n && !is_ws(char_at(s, i)) {
        i += 1
      }
      let token = slice_str(s, start, i)
      if token != "none" {
        raise NrrdError("space directions: expected 'none' or a vector, got '\{token}'")
      }
      out.push(None)
    }
  }
  out
}

///| Parse `measurement frame` value: a plain list of vectors, one
///| per column of the spaceDim-by-spaceDim matrix (spec §4). Unlike
///| `space directions`, `none` entries are NOT allowed — every
///| column must be an explicit vector.
fn parse_measurement_frame(s : String) -> Array[Array[Double]] raise NrrdError {
  let compact = s.replace_all(old=" ", new="").replace_all(old="\t", new="")
  let out : Array[Array[Double]] = []
  let n = compact.length()
  let mut i = 0
  while i < n {
    let c = char_at(compact, i)
    if c == '(' {
      let mut r = i
      while r < n && char_at(compact, r) != ')' {
        r = r + 1
      }
      if r >= n {
        raise NrrdError("measurement frame: unbalanced paren")
      }
      out.push(parse_paren_vec(slice_str(compact, i, r + 1), "measurement frame"))
      i = r + 1
    } else {
      raise NrrdError(
        "measurement frame: unexpected char '\{c}' ('none' is not allowed here)",
      )
    }
  }
  out
}

///| Spec §1.2 minimal escaping, read side: `\n` -> newline,
///| `\\` -> backslash. Any other backslash sequence is kept
///| verbatim (backslash + char) — the spec defines no other escape.
///| Applied to both key and value of key:=value pairs.
fn unescape_keyval(s : String) -> String {
  let out = StringBuilder()
  let n = s.length()
  let mut i = 0
  while i < n {
    let c = char_at(s, i)
    if c == '\\' && i + 1 < n {
      let d = char_at(s, i + 1)
      if d == 'n' {
        out.write_char('\n')
        i = i + 2
        continue
      } else if d == '\\' {
        out.write_char('\\')
        i = i + 2
        continue
      }
    }
    out.write_char(c)
    i = i + 1
  }
  out.to_string()
}

///| Field name normalization: lowercase with spaces removed.
fn normalize_field_name(s : String) -> String {
  let sb = StringBuilder()
  let n = s.length()
  let mut i = 0
  while i < n {
    let c = char_at(s, i)
    if c != ' ' && c != '\t' {
      sb.write_char(if c.to_int() >= 65 && c.to_int() <= 90 {
        (c.to_int() + 32).unsafe_to_char()
      } else {
        c
      })
    }
    i = i + 1
  }
  sb.to_string()
}

///| Alias collapse for field identifiers whose equivalent spelled forms
///| differ beyond whitespace/case (spec §1.2: "centers" is the same field
///| as "centerings"). All other documented aliases unify through
///| normalize_field_name's space-stripping ("data file" == "datafile",
///| "line skip" == "lineskip", ...).
fn canonical_field_id(s : String) -> String {
  match s {
    "centers" => "centerings"
    _ => s
  }
}

///|
fn first_header_colon(line : String) -> Int {
  for at in 0..<line.length() {
    if char_at(line, at) == ':' {
      return at
    }
  }
  -1
}

///| A known field with a colon and whitespace takes precedence over
///| a later custom delimiter. This also leaves `type:=value` as a key.
fn is_standard_field_separator(line : String, colon : Int, field : String) -> Bool {
  if !(line.get_char(colon + 1) is Some(c) && is_ws(c)) {
    return false
  }
  match field {
    "dimension" | "sizes" | "type" | "encoding" | "endian" | "datafile"
    | "space" | "spacedimension" | "spaceorigin" | "spacedirections" | "spaceunits"
    | "min" | "max" | "oldmin" | "oldmax" | "spacings" | "thicknesses"
    | "axismins" | "axismaxs" | "units" | "labels" | "kinds" | "centerings"
    | "sampleunits" | "measurementframe" | "content" | "blocksize"
    | "lineskip" | "byteskip" | "number" => true
    _ => false
  }
}

///| Normalize a type descriptor to its canonical short name.
pub fn normalize_type(t : String) -> String raise NrrdError {
  let x = normalize_field_name(t)
  match x {
    "signedchar" | "int8" | "int8_t" => "int8"
    "uchar" | "unsignedchar" | "uint8" | "uint8_t" => "uint8"
    "short" | "shortint" | "signedshort" | "signedshortint" | "int16" | "int16_t" => "int16"
    "ushort" | "unsignedshort" | "unsignedshortint" | "uint16" | "uint16_t" => "uint16"
    "int" | "signedint" | "int32" | "int32_t" => "int32"
    "uint" | "unsignedint" | "uint32" | "uint32_t" => "uint32"
    "longlong"
    | "longlongint"
    | "signedlonglong"
    | "signedlonglongint"
    | "int64"
    | "int64_t" => "int64"
    "ulonglong"
    | "unsignedlonglong"
    | "unsignedlonglongint"
    | "uint64"
    | "uint64_t" => "uint64"
    "float" => "float"
    "double" => "double"
    "block" => "block"
    _ => raise NrrdError("unknown type '\{t}'")
  }
}

///| Normalize an encoding descriptor to its canonical short name.
pub fn normalize_encoding(e : String) -> String raise NrrdError {
  let x = normalize_field_name(e)
  match x {
    "raw" => "raw"
    "txt" | "text" | "ascii" => "ascii"
    "hex" => "hex"
    "gz" | "gzip" => "gzip"
    "bz2" | "bzip2" => "bzip2"
    _ => raise NrrdError("unknown encoding '\{e}'")
  }
}

///| Split file bytes into header text and body (attached data) at the
///| single blank line. Handles `\n`, `\r\n` and mixed terminators.
///| Enforces the header-length budget before returning (G2 v2 §7.2).
///| When no blank line is found the entire input is returned as the
///| header with an empty body (spec §5: "the header is considered
///| finished at the EOF, or at the blank line following the last
///| field, whichever comes first"). Detached headers — including
///| LIST headers whose filenames run to EOF — legitimately have no
///| body; for attached data the caller will fail later at decode
///| time when the body is empty but values are expected.
pub fn split_header_body(data : Bytes) -> (Bytes, Bytes) raise NrrdError {
  let n = data.length()
  let mut line_start = 0
  let mut i = 0
  while i < n {
    if data[i] == b'\n' {
      let mut end = i
      if end > line_start && data[end - 1] == b'\r' {
        end = end - 1
      }
      if end == line_start {
        // blank line: header ends at line_start, body after the newline
        if line_start > max_header_bytes() {
          raise NrrdError("header too large: \{line_start} bytes")
        }
        let header = Bytes::from_array(Array::makei(line_start, k => data[k]))
        let body = Bytes::from_array(Array::makei(n - (i + 1), k => data[i + 1 + k]))
        return (header, body)
      }
      line_start = i + 1
    }
    i = i + 1
  }
  // No blank line: header ends at EOF, body empty (spec §5).
  if n > max_header_bytes() {
    raise NrrdError("header too large: \{n} bytes")
  }
  (data, Bytes::new(0))
}

///| Implied dimension of a named space (spec §4 table).
///| Unknown names are rejected: v1 does not pass through names
///| whose space dimension cannot be interpreted (G2 v2 decision A).
fn named_space_dimension(name : String) -> Int raise NrrdError {
  match name.to_lower() {
    "right-anterior-superior" | "ras" | "left-anterior-superior" | "las" |
    "left-posterior-superior" | "lps" | "scanner-xyz" | "3d-right-handed" |
    "3d-left-handed" => 3
    "right-anterior-superior-time" | "rast" | "left-anterior-superior-time" |
    "last" | "left-posterior-superior-time" | "lpst" | "scanner-xyz-time" |
    "3d-right-handed-time" | "3d-left-handed-time" => 4
    _ => raise NrrdError("unknown named space '\{name}'")
  }
}

///| Structural + spatial legality validation for a (possibly
///| constructed) header. Called by parse_header and, independently,
///| by decode_data — callers cannot assume parse was ever involved.
///
///| Spatial conditions (unambiguous, G2 v2 §4.3 decision A):
///| - illegal: `space` and `space dimension` both present -> reject
///| - illegal: orientation fields (origin/directions/space units/
///|   measurement frame) present but neither `space` nor
///|   `space dimension` -> reject
///| - illegal: unknown named space -> reject
///| - consistency OF PRESENT optional fields only:
///|   labels/kinds/centers count == dimension; directions rows ==
///|   dimension; space units count == space dimension; origin
///|   length == space dimension; non-none direction vectors length
///|   == space dimension; measurement frame is spaceDim x spaceDim.
///| - NOT errors: missing space units / origin / directions / labels /
///|   kinds / centers / measurement frame; absent spatial fields
///|   entirely (data ops have their own policy for incomplete
///|   spatial info — decision C).
///|
///| Block conditions (spec §5 "block size"): necessary for type
///| block and invalid for all other types; must be positive. The
///| block+ascii combination is rejected ("ascii encoding is not
///| possible with block type"). Unknown type names are deferred to
///| the type-support checks (this validator does not judge them).
pub fn validate_header(h : NrrdHeader) -> Unit raise NrrdError {
  validate_skips(h)
  if h.dimension < 1 {
    raise NrrdError("missing or invalid dimension")
  }
  if h.dimension > max_dimension() {
    raise NrrdError("dimension \{h.dimension} exceeds limit \{max_dimension()}")
  }
  if h.sizes.length() != h.dimension {
    raise NrrdError(
      "sizes count \{h.sizes.length()} does not match dimension \{h.dimension}",
    )
  }
  for s in h.sizes {
    if s <= 0 {
      raise NrrdError("sizes must be positive")
    }
  }
  // per-axis field counts (only validated when present)
  match h.labels {
    Some(ls) =>
      if ls.length() != h.dimension {
        raise NrrdError("labels count \{ls.length()} does not match dimension")
      }
    None => ()
  }
  match h.kinds {
    Some(ks) =>
      if ks.length() != h.dimension {
        raise NrrdError("kinds count \{ks.length()} does not match dimension")
      }
    None => ()
  }
  match h.centers {
    Some(cs) =>
      if cs.length() != h.dimension {
        raise NrrdError("centers count \{cs.length()} does not match dimension")
      }
    None => ()
  }
  if !h.space_directions.is_empty() && h.space_directions.length() != h.dimension {
    raise NrrdError(
      "space directions count \{h.space_directions.length()} does not match dimension",
    )
  }
  // spatial identity (decision A)
  match (h.space, h.space_dimension) {
    (Some(_), Some(_)) => raise NrrdError(
      "space and space dimension are mutually exclusive",
    )
    (None, None) => {
      let has_orient = h.space_origin is Some(_) ||
        !h.space_directions.is_empty() ||
        h.space_units is Some(_) ||
        h.measurement_frame is Some(_)
      if has_orient {
        raise NrrdError(
          "orientation fields require space or space dimension",
        )
      }
    }
    _ => ()
  }
  // effective space dimension (identity present in exactly one form)
  let sd_opt : Int? = match h.space_dimension {
    Some(sd) => {
      if sd < 1 {
        raise NrrdError("space dimension must be positive")
      }
      Some(sd)
    }
    None => match h.space {
      Some(name) => Some(named_space_dimension(name))
      None => None
    }
  }
  match sd_opt {
    Some(sd) => {
      match h.space_units {
        Some(us) =>
          if us.length() != sd {
            raise NrrdError(
              "space units count \{us.length()} does not match space dimension \{sd}",
            )
          }
        None => ()
      }
      match h.space_origin {
        Some(o) =>
          if o.length() != sd {
            raise NrrdError(
              "space origin length \{o.length()} does not match space dimension \{sd}",
            )
          }
        None => ()
      }
      for row in h.space_directions {
        match row {
          Some(v) =>
            if v.length() != sd {
              raise NrrdError(
                "space direction vector length \{v.length()} does not match space dimension \{sd}",
              )
            }
          None => ()
        }
      }
      match h.measurement_frame {
        Some(rows) => {
          if rows.length() != sd {
            raise NrrdError(
              "measurement frame has \{rows.length()} vectors, expected \{sd} (one per column)",
            )
          }
          for row in rows {
            if row.length() != sd {
              raise NrrdError(
                "measurement frame vector length \{row.length()} does not match space dimension \{sd}",
              )
            }
          }
        }
        None => ()
      }
    }
    None => ()
  }
  validate_block_fields(h)
  if h.metadata is Some(metadata) {
    validate_metadata(h, metadata)
  }
}

///| Block-field legality (spec §5): `block size` is necessary for
///| type block and invalid for all other types; it must be
///| positive. The block+ascii combination is impossible ("ascii
///| encoding is not possible with block type"). Type/encoding names
///| that do not normalize are left to the caller's support checks.
fn validate_block_fields(h : NrrdHeader) -> Unit raise NrrdError {
  let t : String? = try {
    Some(normalize_type(h.type_name))
  } catch {
    NrrdError(_) => None
  }
  let e : String? = try {
    Some(normalize_encoding(h.encoding))
  } catch {
    NrrdError(_) => None
  }
  match t {
    Some("block") => {
      match h.block_size {
        Some(bs) =>
          if bs <= 0 {
            raise NrrdError("block size must be positive, got \{bs}")
          }
        None => raise NrrdError(
          "block size is necessary for type 'block' (spec §5)",
        )
      }
      if e is Some("ascii") {
        raise NrrdError(
          "ascii encoding is not possible with block type (spec §5)",
        )
      }
    }
    Some(_) => match h.block_size {
      Some(_) => raise NrrdError(
        "block size is invalid for non-block types (spec §5)",
      )
      None => ()
    }
    None => () // unknown type name: judged by the type-support checks
  }
}

///| Parse an NRRD header text (without the data payload).
///| Enforces the header-length budget directly (G2 v2 §7.2: not
///| only at the split_header_body entry).
///| Detect the LIST form of the `data file` descriptor (spec §3):
///| the descriptor is exactly "LIST" or starts with "LIST" and whitespace
///| by an optional subdim integer. A single detached file that
///| happens to be named "LIST" is spelled "./LIST" and does NOT
///| match.
fn is_list_desc(desc : String) -> Bool {
  desc == "LIST" || desc.has_prefix("LIST ") || desc.has_prefix("LIST\t")
}

///| Parse header text (NRRD0005). Handles the LIST form of
///| `data file:` by collecting subsequent bare filename lines into
///| `list_filenames` (spec §3: one filename per line after the
///| LIST field specification, until EOF or a blank line). The LIST
///| field specification must be the last field in the header.
pub fn parse_header(text : String) -> NrrdHeader raise NrrdError {
  if text.length() > max_header_bytes() {
    raise NrrdError("header too large: \{text.length()} bytes")
  }
  let mut dimension = 0
  let mut sizes : Array[Int] = []
  let mut type_name = ""
  let mut encoding = ""
  let mut endian : String? = None
  let mut data_file : String? = None
  let mut space : String? = None
  let mut space_dimension : Int? = None
  let mut space_origin : Array[Double]? = None
  let mut space_directions : Array[Array[Double]?] = []
  let mut space_units : Array[String]? = None
  let mut labels : Array[String]? = None
  let mut kinds : Array[String]? = None
  let mut content : String? = None
  let mut line_skip : Int? = None
  let mut byte_skip : Int? = None
  let mut list_filenames : Array[String]? = None
  let mut data_file_subdim : Int? = None
  let mut block_size : Int? = None
  let mut centers : Array[String]? = None
  let mut sample_units : String? = None
  let mut measurement_frame : Array[Array[Double]]? = None
  let mut keyvals : Array[(String, String)]? = None
  let mut comments : Array[String]? = None
  let mut metadata = NrrdMetadata::empty()
  let n = text.length()
  let mut i = 0
  let mut first = true
  let seen_fields : Array[String] = []
  let mut collecting_list = false
  while i <= n {
    let mut j = i
    while j < n && char_at(text, j) != '\n' {
      j = j + 1
    }
    let mut line = slice_str(text, i, j)
    if line.length() > 0 && char_at(line, line.length() - 1) == '\r' {
      line = slice_str(line, 0, line.length() - 1)
    }
    i = j + 1
    if first {
      first = false
      // Magic (spec §1.1: "The very first line contains nothing but the
      // NRRD magic"). Strict whole-line comparison: v1 supports NRRD0005
      // only. Unknown versions (NRRD0001-0004, NRRD00.01), suffixes
      // ("NRRD0005x", "NRRD0005 extra") and garbage ("NRRDgarbage") are
      // explicitly rejected.
      if line != "NRRD0005" {
        if line.has_prefix("NRRD") {
          raise NrrdError(
            "unsupported NRRD magic '\{line}': this reader supports NRRD0005 only",
          )
        } else {
          raise NrrdError("invalid NRRD magic in first line: '\{line}'")
        }
      }
      continue
    }
    if line.is_empty() {
      break
    }
    if collecting_list {
      // Once LIST begins, only the line ending is removed.
      if list_filenames is Some(names) {
        names.push(line)
      }
      continue
    }
    if line.has_prefix("#") {
      // Comment line (spec §1.2): the comment string starts at the
      // first character that is not '#' or a space; zero-length
      // comment strings are ignored ("should be ignored"). Non-empty
      // comments are stored as the RAW line (without the line
      // terminator) so write-back preserves the original bytes of the
      // comment text; the position within the header is not recorded.
      let mut c = 0
      let m_line = line.length()
      while c < m_line && (char_at(line, c) == '#' || char_at(line, c) == ' ') {
        c = c + 1
      }
      if c < m_line {
        match comments {
          Some(arr) => arr.push(line)
          None => comments = Some([line])
        }
      }
      continue
    }
    let colon = first_header_colon(line)
    if colon < 0 {
      raise NrrdError("header line without ':': '\{line}'")
    }
    let fname = canonical_field_id(normalize_field_name(slice_str(line, 0, colon)))
    // Check the standard-field delimiter before looking for the first
    // ":=" in a custom line. The custom key may contain other colons.
    let n_line = line.length()
    let mut kv_at = -1
    if !is_standard_field_separator(line, colon, fname) {
      for k in colon..<(n_line - 1) {
        if char_at(line, k) == ':' && char_at(line, k + 1) == '=' {
          kv_at = k
          break
        }
      }
    }
    if kv_at >= 0 {
      // custom key:=value pair (spec §1.2): repeats are
      // allowed and "the value in the last key/value pair is the
      // only one stored"; minimal escaping is interpreted on read.
      let raw_key = slice_str(line, 0, kv_at)
      let raw_val = slice_str(line, kv_at + 2, n_line)
      if raw_key.is_empty() {
        raise NrrdError("key:=value: empty key")
      }
      let key = unescape_keyval(raw_key)
      let value = unescape_keyval(raw_val)
      match keyvals {
        Some(arr) => {
          let mut replaced = false
          let mut idx = 0
          while idx < arr.length() {
            if arr[idx].0 == key {
              arr[idx] = (key, value) // last value wins, first position kept
              replaced = true
              idx = arr.length()
            } else {
              idx = idx + 1
            }
          }
          if !replaced {
            arr.push((key, value))
          }
        }
        None => keyvals = Some([(key, value)])
      }
      continue
    }
    // Field-specification uniqueness (spec §1.2: "Each field specification
    // may appear no more than once in the nrrd header"). Enforced after
    // case-folding, space-stripping and alias normalization; a repeated
    // field is rejected even when its content is identical. Applies to
    // every `field: desc` line (standard fields and unknown fields alike);
    // `key:=value` custom pairs are exempt (handled above).
    for s in seen_fields {
      if s == fname {
        raise NrrdError(
          "duplicate field '\{fname}': field specifications may appear at most once",
        )
      }
    }
    seen_fields.push(fname)
    let desc = slice_str(line, colon + 1, line.length()).trim().to_owned()
    match fname {
      "dimension" => match parse_int_str(desc) {
        Some(v) => dimension = v
        None => raise NrrdError("dimension: cannot parse '\{desc}'")
      }
      "sizes" => {
        sizes = []
        for t in split_ws_tokens(desc) {
          match parse_int_str(t) {
            Some(v) => sizes.push(v)
            None => raise NrrdError("sizes: cannot parse '\{t}'")
          }
        }
      }
      "type" => type_name = desc
      "encoding" => encoding = desc
      "endian" => endian = Some(desc.to_lower())
      "datafile" => {
        data_file = Some(desc)
        if is_list_desc(desc) {
          // LIST form: parse optional subdim, then collect filenames
          // from the remaining lines (spec §3).
          let rest = slice_str(desc, 4, desc.length()).trim().to_owned()
          if !rest.is_empty() {
            match parse_int_str(rest) {
              Some(v) if v > 0 => data_file_subdim = Some(v)
              Some(_) => raise NrrdError("data file LIST: explicit subdim must be positive")
              None => raise NrrdError("data file LIST: cannot parse subdim '\{rest}'")
            }
          }
          list_filenames = Some([])
          collecting_list = true
        }
      }
      "space" => space = Some(desc)
      "spacedimension" => match parse_int_str(desc) {
        Some(v) => space_dimension = Some(v)
        None => raise NrrdError("space dimension: cannot parse '\{desc}'")
      }
      "spaceorigin" => space_origin = Some(parse_paren_vec(desc, "space origin"))
      "spacedirections" => space_directions = parse_directions(desc)
      "spaceunits" => space_units = Some(parse_quoted_tokens(desc))
      "min" => metadata = { ..metadata, min: parse_metadata_number(desc, "min") }
      "max" => metadata = { ..metadata, max: parse_metadata_number(desc, "max") }
      "oldmin" => metadata = { ..metadata, old_min: parse_metadata_number(desc, "old min") }
      "oldmax" => metadata = { ..metadata, old_max: parse_metadata_number(desc, "old max") }
      "spacings" => metadata = { ..metadata, spacings: Some(parse_axis_numbers(desc, "spacings")) }
      "thicknesses" => metadata = { ..metadata, thicknesses: Some(parse_axis_numbers(desc, "thicknesses")) }
      "axismins" => metadata = { ..metadata, axis_mins: Some(parse_axis_numbers(desc, "axis mins")) }
      "axismaxs" => metadata = { ..metadata, axis_maxs: Some(parse_axis_numbers(desc, "axis maxs")) }
      "units" => metadata = { ..metadata, units: Some(parse_quoted_tokens(desc, require_quotes=true)) }
      "labels" => labels = Some(parse_quoted_tokens(desc))
      "kinds" => kinds = Some(parse_quoted_tokens(desc))
      "centerings" => centers = Some(parse_quoted_tokens(desc))
      "sampleunits" => sample_units = Some(desc)
      "measurementframe" => measurement_frame = Some(parse_measurement_frame(desc))
      "content" => content = Some(desc)
      "blocksize" => match parse_int_str(desc) {
        Some(v) => block_size = Some(v)
        None => raise NrrdError("block size: cannot parse '\{desc}'")
      }
      "lineskip" => match parse_int_str(desc) {
        Some(v) => line_skip = Some(v)
        None => raise NrrdError("line skip: cannot parse '\{desc}'")
      }
      "byteskip" => match parse_int_str(desc) {
        Some(v) => byte_skip = Some(v)
        None => raise NrrdError("byte skip: cannot parse '\{desc}'")
      }
      _ => continue // unknown/harmless fields are ignored
    }
  }
  if type_name.is_empty() || encoding.is_empty() {
    raise NrrdError("missing type or encoding")
  }
  let h = {
    dimension,
    sizes,
    type_name: normalize_type(type_name),
    encoding: normalize_encoding(encoding),
    endian,
    data_file,
    space,
    space_dimension,
    space_origin,
    space_directions,
    space_units,
    labels,
    kinds,
    content,
    line_skip: line_skip.unwrap_or(0),
    byte_skip: byte_skip.unwrap_or(0),
    line_skip_zero_explicit: line_skip == Some(0),
    byte_skip_zero_explicit: byte_skip == Some(0),
    list_filenames,
    data_file_subdim,
    block_size,
    centers,
    sample_units,
    measurement_frame,
    keyvals,
    comments,
    metadata: metadata_if_present(metadata),
  }
  validate_header(h)
  if file_sequence_for_header(h) is Some(sequence) {
    ignore(sequence.values_per_file(h))
  }
  h
}
