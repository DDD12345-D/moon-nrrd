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
    "gzip" => {
      let count = raw_file_size(h, values)
      check_gzip_bytes(count.to_int64())
      if compact {
        decode_gzip_payload(data, count, 0, exact~)
      } else {
        check_gzip_skips(h, 1)
        let start = skip_file_lines(data, h.line_skip)
        decode_gzip_payload(data[start:], count, h.byte_skip, exact~)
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
    "gzip" => check_gzip_bytes(count.to_int64())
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
    "gzip" => @gzip.compress(data)
    _ => data
  }
}
