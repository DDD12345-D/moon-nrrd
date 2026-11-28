///|
/// Hex is the raw byte stream rendered as pairs of ASCII digits.
fn hex_nibble(byte : Byte) -> Int32 raise NrrdError {
  let code = byte.to_int()
  match code {
    '0'..<='9' => code - '0'
    'a'..<='f' => code - 'a' + 10
    'A'..<='F' => code - 'A' + 10
    _ => raise NrrdError("invalid hexadecimal digit (byte \{code})")
  }
}

///|
/// Open a hex file at its encoded offset, before interpreting any digits.
fn decode_file_payload(
  data : Bytes,
  h : NrrdHeader,
  values : Int32,
  encoding : String,
  exact~ : Bool,
) -> Bytes raise NrrdError {
  if encoding != "hex" {
    return payload_for_decode(data, h, values)
  }
  let count = raw_file_size(h, values)
  let start = if uses_multi_file_layout(h) {
    0
  } else {
    file_payload_start(data, h, 0)
  }
  let (decoded, _) = decode_hex(data, start, count, exact~)
  decoded
}

///|
/// Scan exactly the declared number of byte pairs within one file.
fn scan_hex(
  data : Bytes,
  start : Int32,
  count : Int32,
  exact~ : Bool,
  output~ : Array[Byte]? = None,
) -> Int32 raise NrrdError {
  let mut cursor = start
  let mut complete = 0
  let mut high = -1
  while complete < count && cursor < data.length() {
    let byte = data[cursor]
    cursor += 1
    if !is_ws_byte(byte) {
      let nibble = hex_nibble(byte)
      if high < 0 {
        high = nibble
      } else {
        if output is Some(bytes) {
          bytes[complete] = (high * 16 + nibble).to_byte()
        }
        high = -1
        complete += 1
      }
    }
  }
  if high >= 0 {
    raise NrrdError("hex payload ends in an incomplete byte")
  }
  if complete != count {
    raise NrrdError(
      "short hex payload: expected \{count} bytes, got \{complete}",
    )
  }
  if exact && skip_ascii_space(data, cursor) != data.length() {
    raise NrrdError("extra content after the declared hex bytes")
  }
  cursor
}

///|
fn decode_hex(
  data : Bytes,
  start : Int32,
  count : Int32,
  exact~ : Bool,
) -> (Bytes, Int32) raise NrrdError {
  // Validate the actual source length before allocating for the declared size.
  let end = scan_hex(data, start, count, exact~)
  let output = Array::make(count, b'\x00')
  ignore(scan_hex(data, start, count, exact=false, output=Some(output)))
  (Bytes::from_array(output), end)
}

///|
fn hex_output_size(count : Int32) -> Int32 raise NrrdError {
  let bytes = count.to_int64()
  let length = bytes * 2L + (bytes + 34L) / 35L
  if length > 2147483647L {
    raise NrrdError("hex output byte length overflow")
  }
  length.to_int()
}

///|
fn encode_byte_payload(
  data : Bytes,
  encoding : String,
) -> Bytes raise NrrdError {
  if encoding != "hex" {
    return data
  }
  let digits = b"0123456789abcdef"
  let count = data.length()
  let output = Array::make(hex_output_size(count), b'\n')
  let mut at = 0
  for i in 0..<count {
    let byte = data[i].to_int()
    output[at] = digits[byte / 16]
    output[at + 1] = digits[byte % 16]
    at += 2
    if (i + 1) % 35 == 0 {
      at += 1
    }
  }
  Bytes::from_array(output)
}
