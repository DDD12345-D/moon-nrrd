///| Block type (spec §5): standard-defined FIXED-SIZE OPAQUE
///| elements — not vendor-specific. Each array element is a chunk
///| of `block size` bytes with no numeric interpretation; the
///| payload is copied verbatim (spec: "There is no way to fix the
///| endianness of the block type", so no endian is required or
///| applied). `block size` is necessary for type block, invalid for
///| all other types, and must be positive. ASCII encoding is
///| impossible with block type (spec §5); raw is supported here —
///| hex/gzip/bzip2 are valid-but-out-of-scope optional encodings.
///|
///| Values are carried as `Array[Bytes]`, one Bytes per element,
///| each exactly `block size` bytes long. Linear order follows the
///| file: fastest axis = sizes[0]. Budget: max 2^24 elements
///| (same as decode_data).

///| Verify the header declares type block with a legal block size
///| and a raw encoding. Returns (element count, block size).
fn check_block_header(h : NrrdHeader) -> (Int, Int) raise NrrdError {
  validate_header(h) // includes validate_block_fields (block size rules)
  if h.line_skip != 0 || h.byte_skip != 0 {
    raise NrrdError(
      "line skip/byte skip are not supported (got \{h.line_skip}/\{h.byte_skip})",
    )
  }
  let t = normalize_type(h.type_name)
  if t != "block" {
    raise NrrdError("expected type 'block', got '\{t}'")
  }
  let e = normalize_encoding(h.encoding)
  match e {
    "raw" => ()
    "ascii" => raise NrrdError(
      "ascii encoding is not possible with block type (spec §5)",
    )
    _ => check_supported_encoding(e) // hex/gzip/bzip2: explicit rejection
  }
  let bs = match h.block_size {
    Some(v) => v
    None => raise NrrdError("block size is necessary for type 'block' (spec §5)")
  }
  if bs <= 0 {
    raise NrrdError("block size must be positive, got \{bs}")
  }
  (product_count(h.sizes), bs)
}

///| Decode an NRRD payload of type `block` into opaque byte chunks.
///| Supports raw encoding only; every element is exactly the
///| header's block size bytes, copied verbatim. The payload must
///| hold at least sizes-product x block-size bytes (spec §5:
///| "Knowing the block size allows the NRRD reader to know how many
///| bytes of non-ascii data should be read from file").
pub fn decode_block(
  data : Bytes,
  header : NrrdHeader,
  budget~ : Int = max_decode_elements(),
) -> Array[Bytes] raise NrrdError {
  let (count, bs) = check_block_header(header)
  if count > budget {
    raise NrrdError(
      "refusing to decode \{count} elements; allocation budget is \{budget}",
    )
  }
  if count < 0 || count > 2147483647 / bs {
    raise NrrdError("byte length overflow: \{count} x \{bs} bytes")
  }
  let need = count * bs
  if data.length() < need {
    raise NrrdError(
      "truncated data: need \{need} bytes, have \{data.length()}",
    )
  }
  let out : Array[Bytes] = []
  let mut at = 0
  let mut n = 0
  while n < count {
    out.push(
      Bytes::from_array(Array::makei(bs, k => data[at + k])),
    )
    at = at + bs
    n = n + 1
  }
  out
}

///| Encode opaque byte chunks as an NRRD payload of type `block`
///| (raw encoding only). Every element must be exactly the header's
///| block size bytes; elements are concatenated verbatim in file
///| order (sizes[0] fastest).
pub fn encode_block(
  values : Array[Bytes],
  header : NrrdHeader,
  budget~ : Int = max_encode_elements(),
) -> Bytes raise NrrdError {
  let (count, bs) = check_block_header(header)
  if values.length() != count {
    raise NrrdError(
      "value count \{values.length()} does not match header product \{count}",
    )
  }
  if count > budget {
    raise NrrdError(
      "refusing to encode \{count} elements; allocation budget is \{budget}",
    )
  }
  if count < 0 || count > 2147483647 / bs {
    raise NrrdError("byte length overflow: \{count} x \{bs} bytes")
  }
  let out = Array::make(count * bs, b'\x00')
  let mut at = 0
  let mut i = 0
  while i < count {
    let v = values[i]
    if v.length() != bs {
      raise NrrdError(
        "block element \{i} has length \{v.length()}, expected block size \{bs}",
      )
    }
    let mut k = 0
    while k < bs {
      out[at + k] = v[k]
      k = k + 1
    }
    at = at + bs
    i = i + 1
  }
  Bytes::from_array(out)
}

///| Attached NRRD file bytes for a block-type dataset: header text,
///| the terminating blank line, then the raw payload. The header
///| must NOT declare a data file. No file IO.
pub fn assemble_attached_blocks(
  h : NrrdHeader,
  blocks : Array[Bytes],
  budget~ : Int = max_encode_elements(),
) -> Bytes raise NrrdError {
  if is_list_header(h) {
    raise NrrdError("attached output must not declare a LIST")
  }
  match h.data_file {
    Some(_) => raise NrrdError(
      "attached output must not declare a data file (host chose attached layout)",
    )
    None => ()
  }
  let head = format_header(h)
  let payload = encode_block(blocks, h, budget = budget)
  concat_bytes(ascii_to_bytes(head + "\n"), payload)
}

///| Detached output for a block-type dataset: (header bytes,
///| payload bytes). The header MUST declare a data file name.
pub fn assemble_detached_blocks(
  h : NrrdHeader,
  blocks : Array[Bytes],
  budget~ : Int = max_encode_elements(),
) -> (Bytes, Bytes) raise NrrdError {
  reject_multi_file_output(h)
  match h.data_file {
    None => raise NrrdError(
      "detached output requires a data file name (host-assigned)",
    )
    Some(_) => ()
  }
  let head = format_header(h)
  let payload = encode_block(blocks, h, budget = budget)
  (ascii_to_bytes(head + "\n"), payload)
}
