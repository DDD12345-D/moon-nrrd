///|
/// Decode byte encodings to the raw representation shared by all carriers.
fn decode_file_payload(
  data : Bytes,
  h : NrrdHeader,
  values : Int32,
  encoding : String,
  exact~ : Bool,
) -> Bytes raise NrrdError {
  let compact = uses_multi_file_layout(h)
  match encoding {
    "hex" => {
      let count = raw_file_size(h, values)
      let start = if compact { 0 } else { file_payload_start(data, h, 0) }
      let (decoded, _) = decode_hex(data, start, count, exact~)
      decoded
    }
    "gzip" | "bzip2" => {
      let count = raw_file_size(h, values)
      check_compressed_bytes(count.to_int64(), encoding)
      if compact {
        decode_compressed_payload(data, count, 0, encoding, exact~)
      } else {
        check_compressed_skips(h, 1, encoding)
        let start = skip_file_lines(data, h.line_skip)
        decode_compressed_payload(
          data[start:],
          count,
          h.byte_skip,
          encoding,
          exact~,
        )
      }
    }
    _ => payload_for_decode(data, h, values)
  }
}

///|
fn check_byte_encoding_size(
  count : Int32,
  encoding : String,
) -> Unit raise NrrdError {
  match encoding {
    "hex" => ignore(hex_output_size(count))
    "gzip" | "bzip2" => check_compressed_bytes(count.to_int64(), encoding)
    _ => ()
  }
}

///|
fn encode_byte_payload(
  data : Bytes,
  encoding : String,
) -> Bytes raise NrrdError {
  match encoding {
    "hex" => encode_hex(data)
    "gzip" | "bzip2" => compress_payload(data, encoding)
    _ => data
  }
}
