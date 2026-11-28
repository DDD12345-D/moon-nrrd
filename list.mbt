///| NRRD LIST detached data file reassembly (spec §3).

///| The LIST form (`data file: LIST [<subdim>]`) lists one filename

///| per line after the field specification. Each file holds a chunk

///| of the full array in linear order (sizes[0] fastest). This module

///| validates the chunk layout and concatenates them into the full

///| payload. No file IO — the host reads the bytes and passes them in.

///|

///| subdim semantics (spec §3):

///| - default: each file holds one slice along the slowest axis

///|   (per-file dimension D-1);

///| - subdim = k in [1, D): each file holds the k fastest axes;

///|   file count = product of the D-k slowest axes;

///| - subdim = D: equal-sized slabs along the slowest axis; the

///|   number of slabs must divide the slowest-axis sample count.

///|
/// Overflow-safe product of a slice of sizes[lo..hi).
fn product_range(
  sizes : Array[Int32],
  lo : Int32,
  hi : Int32,
) -> Int32 raise NrrdError {
  let mut acc = 1
  for idx = lo; idx < hi; idx = idx + 1 {
    let s = sizes[idx]
    if s <= 0 {
      raise NrrdError("non-positive size \{s}")
    }
    if acc > 2147483647 / s {
      raise NrrdError("dimension product overflows")
    }
    acc = acc * s
  }
  acc
}

///| Raw item size in bytes for a canonical type name (including

///| 64-bit integer types). Mirrors decode.item_size but is public

///|
/// so the reassembly layer can pre-check chunk sizes.
pub fn nrrd_item_size(t : String) -> Int32 raise NrrdError {
  match t {
    "int8" | "uint8" => 1
    "int16" | "uint16" => 2
    "int32" | "uint32" | "float" => 4
    "int64" | "uint64" | "double" => 8
    _ => raise NrrdError("no item size for type '\{t}'")
  }
}

///|
/// True when the header uses the LIST form of `data file`.
pub fn is_list_header(h : NrrdHeader) -> Bool {
  h.list_filenames is Some(_)
}

///|
/// Effective subdim: explicit `data_file_subdim` or default D-1.
pub fn list_subdim(h : NrrdHeader) -> Int32 {
  match h.data_file_subdim {
    Some(v) => v
    None => h.dimension - 1
  }
}

///| Validate the LIST layout for `nfiles` data chunks and return the

///| number of values each chunk must contain.

///| - subdim = k < D: file count must equal product(sizes[k..D]);

///|   values per file = product(sizes[0..k]).

///| - subdim = D: nfiles must be positive and divide sizes[D-1];

///|
///   values per file = total / nfiles.
pub fn list_values_per_file(
  h : NrrdHeader,
  nfiles : Int32,
) -> Int32 raise NrrdError {
  let d = h.dimension
  if d < 1 {
    raise NrrdError("invalid dimension \{d}")
  }
  if h.sizes.length() != d {
    raise NrrdError("sizes count mismatch")
  }
  let subdim = list_subdim(h)
  if h.data_file_subdim is Some(_) && (subdim < 1 || subdim > d) {
    raise NrrdError("subdim \{subdim} out of range [1, \{d}]")
  }
  if nfiles <= 0 {
    raise NrrdError("no data files")
  }
  let total = product_count(h.sizes)
  if subdim < d {
    let expected = product_range(h.sizes, subdim, d)
    if nfiles != expected {
      raise NrrdError(
        "expected \{expected} data files for subdim \{subdim}, got \{nfiles}",
      )
    }
    product_range(h.sizes, 0, subdim)
  } else {
    // subdim == D: equal slabs along the slowest axis.
    let slowest = h.sizes[d - 1]
    if slowest % nfiles != 0 {
      raise NrrdError("\{nfiles} slabs do not divide slowest axis \{slowest}")
    }
    total / nfiles
  }
}

///|
fn check_multi_file_encoding(h : NrrdHeader) -> String raise NrrdError {
  validate_header(h)
  if h.line_skip != 0 || h.byte_skip != 0 {
    raise NrrdError(
      "line skip/byte skip are not supported (got \{h.line_skip}/\{h.byte_skip})",
    )
  }
  let encoding = normalize_encoding(h.encoding)
  check_supported_encoding(encoding)
  encoding
}

///|
fn raw_file_size(h : NrrdHeader, values : Int32) -> Int32 raise NrrdError {
  let kind = normalize_type(h.type_name)
  let width = if kind == "block" {
    let (_, width) = check_block_header(h)
    width
  } else {
    nrrd_item_size(kind)
  }
  if values > 2147483647 / width {
    raise NrrdError("per-file byte size overflow")
  }
  values * width
}

///|
fn skip_ascii_space(data : Bytes, start : Int32) -> Int32 {
  let mut pos = start
  while pos < data.length() && is_ws_byte(data[pos]) {
    pos += 1
  }
  pos
}

///|
fn ascii_token_end(data : Bytes, start : Int32) -> Int32 {
  let mut pos = start
  while pos < data.length() && !is_ws_byte(data[pos]) {
    pos += 1
  }
  pos
}

///|
fn count_ascii_tokens(data : Bytes) -> Int32 {
  let mut at = skip_ascii_space(data, 0)
  let mut count = 0
  while at < data.length() {
    count += 1
    at = skip_ascii_space(data, ascii_token_end(data, at))
  }
  count
}

///|
/// LIST compatibility entry point. See reassemble_multi_file_data.
pub fn reassemble_list_data(
  chunks : Array[Bytes],
  h : NrrdHeader,
) -> Bytes raise NrrdError {
  if !is_list_header(h) {
    raise NrrdError("header is not in LIST form")
  }
  reassemble_multi_file_data(chunks, h)
}

///| Validate and join a LIST or formatted sequence in filename order.

///| Each raw shard must have its exact byte length. Each ASCII shard

///|
/// must have its exact token count and is separated by one space.
pub fn reassemble_multi_file_data(
  chunks : Array[Bytes],
  h : NrrdHeader,
) -> Bytes raise NrrdError {
  let (names, values) = match multi_file_layout(h) {
    Some(layout) => layout
    None => raise NrrdError("expected a LIST or formatted sequence")
  }
  if chunks.length() != names.length() {
    raise NrrdError(
      "expected \{names.length()} data files, got \{chunks.length()}",
    )
  }
  let raw = check_multi_file_encoding(h) == "raw"
  let expected = if raw { raw_file_size(h, values) } else { values }
  let unit_name = if raw { "bytes" } else { "values" }
  let mut total = if raw { 0L } else { (chunks.length() - 1).to_int64() }
  for i in 0..<chunks.length() {
    let chunk = chunks[i]
    let actual = if raw { chunk.length() } else { count_ascii_tokens(chunk) }
    if expected != actual {
      raise NrrdError(
        "data file '\{names[i]}': expected \{expected} \{unit_name}, got \{actual}",
      )
    }
    total += chunk.length().to_int64()
  }
  if total > 2147483647L {
    raise NrrdError("total byte size overflow")
  }
  let output = Array::make(total.to_int(), b' ')
  let mut cursor = 0
  for i in 0..<chunks.length() {
    let chunk = chunks[i]
    for byte in chunk {
      output[cursor] = byte
      cursor += 1
    }
    if !raw && i < chunks.length() - 1 {
      cursor += 1
    }
  }
  Bytes::from_array(output)
}

///| Write a LIST or formatted sequence from an already encoded payload.

///| Use the matching encode function first. Returns header bytes and

///|
/// ordered (filename, shard bytes) pairs for the host to write.
pub fn assemble_multi_file(
  h : NrrdHeader,
  payload : Bytes,
) -> (Bytes, Array[(String, Bytes)]) raise NrrdError {
  let (names, values) = match multi_file_layout(h) {
    Some(layout) => layout
    None => raise NrrdError("expected a LIST or formatted sequence")
  }
  if is_list_header(h) {
    let seen : Set[String] = Set([])
    for name in names {
      if seen.contains(name) {
        raise NrrdError("duplicate LIST output filename '\{name}'")
      }
      seen.add(name)
    }
  }
  let head = ascii_to_bytes(format_header(h))
  let raw = check_multi_file_encoding(h) == "raw"
  let files : Array[(String, Bytes)] = []
  if raw {
    let count = raw_file_size(h, values)
    let expected = count.to_int64() * names.length().to_int64()
    if payload.length().to_int64() != expected {
      raise NrrdError(
        "expected \{expected} payload bytes, got \{payload.length()}",
      )
    }
    for i in 0..<names.length() {
      let start = i * count
      files.push((names[i], payload[start:start + count].to_owned()))
    }
  } else {
    let mut cursor = skip_ascii_space(payload, 0)
    for name in names {
      let start = cursor
      let mut end = cursor
      for _ in 0..<values {
        if cursor == payload.length() {
          raise NrrdError("not enough ASCII values for data file '\{name}'")
        }
        end = ascii_token_end(payload, cursor)
        cursor = skip_ascii_space(payload, end)
      }
      files.push((name, payload[start:end].to_owned()))
    }
    if cursor != payload.length() {
      raise NrrdError("extra ASCII values after the last data file")
    }
  }
  (head, files)
}
