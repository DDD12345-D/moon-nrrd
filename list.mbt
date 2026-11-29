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
fn count_ascii_tokens(data : Bytes, start : Int32) -> Int32 {
  let mut at = skip_ascii_space(data, start)
  let mut count = 0
  while at < data.length() {
    count += 1
    at = skip_ascii_space(data, ascii_token_end(data, at))
  }
  count
}

///|
fn take_ascii_values(
  data : Bytes,
  start : Int32,
  values : Int32,
  name : String,
) -> Int32 raise NrrdError {
  let mut end = start
  for _ in 0..<values {
    let token = skip_ascii_space(data, end)
    if token == data.length() {
      raise NrrdError("not enough ASCII values for data file '\{name}'")
    }
    end = ascii_token_end(data, token)
  }
  end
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

///| Apply skips per file, then validate and join in filename order.

///| Each raw shard must have its exact byte length. Each ASCII shard

///|
/// must have its exact token count. Each hex shard must contain its
/// exact number of whole bytes. Compressed shards are validated separately and
/// repacked into one compact payload of the original encoding. Text shards are joined with a space.
pub fn reassemble_multi_file_data(
  chunks : Array[Bytes],
  h : NrrdHeader,
) -> Bytes raise NrrdError {
  join_multi_file_data(chunks, h, exact=true)
}

///| Read one payload from each named data file in header order.
///| Apply skips per file, take the declared data, and ignore trailing
///| content within each file. For raw byte skip -1 the data ends at EOF.
///| Pass the compact result and the same header to the matching decoder.
pub fn read_multi_file_data(
  chunks : Array[Bytes],
  h : NrrdHeader,
) -> Bytes raise NrrdError {
  join_multi_file_data(chunks, h, exact=false)
}

///|
fn join_multi_file_data(
  chunks : Array[Bytes],
  h : NrrdHeader,
  exact~ : Bool,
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
  let encoding = check_multi_file_encoding(h)
  let raw = encoding == "raw"
  let expected = if encoding == "ascii" {
    values
  } else {
    raw_file_size(h, values)
  }
  if encoding == "gzip" || encoding == "bzip2" {
    check_compressed_bytes(expected.to_int64() * names.length().to_int64(), encoding)
    check_compressed_skips(h, names.length(), encoding)
    let output = @buffer.Buffer()
    for i in 0..<chunks.length() {
      let chunk = chunks[i]
      try {
        let start = skip_file_lines(chunk, h.line_skip)
        decode_compressed_into(chunk[start:], expected, h.byte_skip, encoding, exact~, Some(output))
      } catch {
        NrrdError(message) => raise NrrdError("data file '\{names[i]}': \{message}")
      }
    }
    return compress_payload(output.to_bytes(), encoding)
  }
  let unit_name = if raw { "bytes" } else { "values" }
  let mut total = if raw { 0L } else { (chunks.length() - 1).to_int64() }
  let pieces : Array[BytesView] = []
  for i in 0..<chunks.length() {
    let chunk = chunks[i]
    let name = names[i]
    let start = file_payload_start(chunk, h, expected) catch {
      NrrdError(message) => raise NrrdError("data file '\{name}': \{message}")
    }
    let end = if encoding == "hex" {
      scan_hex(chunk, start, expected, exact~) catch {
        NrrdError(message) => raise NrrdError("data file '\{name}': \{message}")
      }
    } else if raw || exact {
      let actual = if raw {
        chunk.length() - start
      } else {
        count_ascii_tokens(chunk, start)
      }
      if actual < expected || (exact && actual != expected) {
        raise NrrdError(
          "data file '\{name}': expected \{expected} \{unit_name}, got \{actual}",
        )
      }
      if raw { start + expected } else { chunk.length() }
    } else {
      take_ascii_values(chunk, start, expected, name)
    }
    pieces.push(chunk[start:end])
    total += (end - start).to_int64()
  }
  if total > 2147483647L {
    raise NrrdError("total byte size overflow")
  }
  let output = Array::make(total.to_int(), b' ')
  let mut cursor = 0
  for i in 0..<pieces.length() {
    for byte in pieces[i] {
      output[cursor] = byte
      cursor += 1
    }
    if !raw && i < pieces.length() - 1 {
      cursor += 1
    }
  }
  Bytes::from_array(output)
}

///| Write a LIST or formatted sequence from an already encoded payload.

///| Use the matching encode function first. Returns header bytes and

///|
/// ordered (filename, shard bytes) pairs for the host to write. Each
/// output shard includes the prefix declared by the header.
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
      seen.insert(name)
    }
  }
  let head = ascii_to_bytes(format_header(h))
  let encoding = check_multi_file_encoding(h)
  let padding = file_padding_size(h, names.length())
  let files : Array[(String, Bytes)] = []
  if encoding == "raw" {
    let count = raw_file_size(h, values)
    let expected = count.to_int64() * names.length().to_int64()
    if payload.length().to_int64() != expected {
      raise NrrdError(
        "expected \{expected} payload bytes, got \{payload.length()}",
      )
    }
    for i in 0..<names.length() {
      let start = i * count
      let piece = payload[start:start + count].to_owned()
      files.push((names[i], add_file_padding(piece, h.line_skip, padding)))
    }
  } else if encoding == "gzip" || encoding == "bzip2" {
    let count = raw_file_size(h, values)
    let total = count.to_int64() * names.length().to_int64()
    check_compressed_bytes(total, encoding)
    let decoded = decode_compressed_payload(payload, total.to_int(), 0, encoding, exact=true)
    for i in 0..<names.length() {
      let start = i * count
      files.push((names[i], compressed_file_output(decoded[start:start + count], h, encoding)))
    }
  } else if encoding == "hex" {
    let count = raw_file_size(h, values)
    let per_file = hex_output_size(count).to_int64() + padding.to_int64()
    if per_file * names.length().to_int64() > 2147483647L {
      raise NrrdError("total hex output byte length overflow")
    }
    let mut cursor = 0
    for i in 0..<names.length() {
      let (bytes, end) = decode_hex(
        payload,
        cursor,
        count,
        exact=i == names.length() - 1,
      )
      let piece = encode_byte_payload(bytes, encoding)
      files.push((names[i], add_file_padding(piece, h.line_skip, padding)))
      cursor = end
    }
  } else {
    let mut cursor = skip_ascii_space(payload, 0)
    for name in names {
      let start = cursor
      let end = take_ascii_values(payload, start, values, name)
      let piece = payload[start:end].to_owned()
      files.push((name, add_file_padding(piece, h.line_skip, padding)))
      cursor = skip_ascii_space(payload, end)
    }
    if cursor != payload.length() {
      raise NrrdError("extra ASCII values after the last data file")
    }
  }
  (head, files)
}
