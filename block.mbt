///| Block type (spec §5): standard-defined FIXED-SIZE OPAQUE
///| elements — not vendor-specific. Each array element is a chunk
///| of `block size` bytes with no numeric interpretation; the
///| payload is copied verbatim (spec: "There is no way to fix the
///| endianness of the block type", so no endian is required or
///| applied). `block size` is necessary for type block, invalid for
///| all other types, and must be positive. ASCII encoding is
///| impossible with block type (spec §5). Supports raw, hex, gzip, and bzip2.
///|
///| Values are carried as `Array[Bytes]`, one Bytes per element,
///| each exactly `block size` bytes long. Linear order follows the
///| file: fastest axis = sizes[0]. Budget: max 2^24 elements
///| (same as decode_data).

///| Verify the header declares type block with a legal block size
///| and a byte-oriented encoding. Returns (element count, block size).
fn check_block_header(h : NrrdHeader) -> (Int32, Int32) raise NrrdError {
  validate_header(h) // includes validate_block_fields (block size rules)
  let t = normalize_type(h.type_name)
  if t != "block" {
    raise NrrdError("expected type 'block', got '\{t}'")
  }
  let e = normalize_encoding(h.encoding)
  match e {
    "raw" | "hex" | "gzip" | "bzip2" => ()
    "ascii" =>
      raise NrrdError(
        "ascii encoding is not possible with block type (spec §5)",
      )
    _ => check_supported_encoding(e)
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
///| Supports raw, hex, gzip, and bzip2; every element is exactly the
///| header's block size bytes, copied verbatim. The payload must
///| hold at least sizes-product x block-size bytes (spec §5:
///| "Knowing the block size allows the NRRD reader to know how many
///| bytes of non-ascii data should be read from file").
pub fn decode_block(
  data : Bytes,
  header : NrrdHeader,
  budget~ : Int = max_decode_elements(),
) -> Array[Bytes] raise NrrdError {
  decode_block_values(data, header, budget, exact=true)
}

///|
/// Read declared opaque blocks from a file body, ignoring trailing content.
pub fn read_block(
  data : Bytes,
  header : NrrdHeader,
  budget~ : Int32 = max_decode_elements(),
) -> Array[Bytes] raise NrrdError {
  decode_block_values(data, header, budget, exact=false)
}

///|
fn decode_block_values(
  data : Bytes,
  header : NrrdHeader,
  budget : Int32,
  exact~ : Bool,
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
  let data = decode_file_payload(
    data,
    header,
    count,
    normalize_encoding(header.encoding),
    exact~,
  )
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

///|
fn check_block_element_width(v : Bytes, index : Int, width : Int) -> Unit raise NrrdError {
  if v.length() != width {
    raise NrrdError(
      "block element \{index} has length \{v.length()}, expected block size \{width}",
    )
  }
}

///| Encode opaque byte chunks as an NRRD payload of type `block`
///| (raw, hex, gzip, or bzip2 encoding). Every element must be exactly the header's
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
  let encoding = normalize_encoding(header.encoding)
  let need = count * bs
  check_byte_encoding_size(need, encoding)
  let out = Array::make(need, b'\x00')
  let mut at = 0
  let mut i = 0
  while i < count {
    let v = values[i]
    check_block_element_width(v, i, bs)
    let mut k = 0
    while k < bs {
      out[at + k] = v[k]
      k = k + 1
    }
    at = at + bs
    i = i + 1
  }
  encode_byte_payload(Bytes::from_array(out), encoding)
}

///| Attached NRRD file bytes for a block-type dataset: header text,
///| the terminating blank line, then the encoded payload. The header
///| must NOT declare a data file. No file IO.
pub fn assemble_attached_blocks(
  h : NrrdHeader,
  blocks : Array[Bytes],
  budget~ : Int = max_encode_elements(),
) -> Bytes raise NrrdError {
  assemble_attached_payload(h, encode_block(blocks, h, budget=budget))
}

///| Detached output for a block-type dataset: (header bytes,
///| payload bytes). The header MUST declare a data file name.
pub fn assemble_detached_blocks(
  h : NrrdHeader,
  blocks : Array[Bytes],
  budget~ : Int = max_encode_elements(),
) -> (Bytes, Bytes) raise NrrdError {
  assemble_detached_payload(h, encode_block(blocks, h, budget=budget))
}
