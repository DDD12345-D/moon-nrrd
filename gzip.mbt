///| Each gzip operation retains at most the bytes for 2^24 eight-byte
/// values. The separate skip allowance matches the existing assembly limit.
fn check_gzip_bytes(bytes : Int64) -> Unit raise NrrdError {
  if bytes > 134217728L {
    raise NrrdError("gzip payload exceeds the 128 MiB byte budget")
  }
}

///|
fn check_gzip_skips(h : NrrdHeader, files : Int) -> Unit raise NrrdError {
  if h.byte_skip.to_int64() * files.to_int64() > 16777216L {
    raise NrrdError("gzip decompressed skip exceeds the 16 MiB budget")
  }
}

///| Consume every gzip member and retain only the declared dataset bytes.
/// The two remaining counts let excess plaintext be discarded without
/// allocating for it or overflowing a cumulative decompressed length.
fn decode_gzip_into(
  data : BytesView,
  count : Int,
  skip : Int,
  exact~ : Bool,
  output : @buffer.Buffer?,
) -> Unit raise NrrdError {
  let decoder = @gzip.Decoder()
  let scratch = FixedArray::make(16384, b'\x00')
  let mut input_at = 0
  let mut remaining_skip = skip
  let mut remaining = count
  while !decoder.is_finished() {
    let step = decoder.finish(data[input_at:], scratch.mut_view()) catch {
      @gzip.GzipError(_, message) => raise NrrdError(message)
    }
    input_at += step.consumed
    let discard = remaining_skip.min(step.produced)
    remaining_skip -= discard
    let available = step.produced - discard
    let keep = remaining.min(available)
    if exact && keep < available {
      raise NrrdError("extra data after the declared gzip payload")
    }
    if output is Some(target) {
      for i in discard..<(discard + keep) {
        target.write_byte(scratch[i])
      }
    }
    remaining -= keep
    if step.consumed == 0 && step.produced == 0 && !decoder.is_finished() {
      raise NrrdError("gzip decoder made no progress")
    }
  }
  if input_at != data.length() || decoder.unused_input().length() != 0 {
    raise NrrdError("extra compressed bytes after the last gzip member")
  }
  if remaining_skip > 0 {
    raise NrrdError("byte skip exceeds the decompressed gzip payload")
  }
  if remaining > 0 {
    raise NrrdError("short gzip payload: expected \{count} bytes, got \{count - remaining}")
  }
}

///|
fn decode_gzip_payload(
  data : BytesView,
  count : Int,
  skip : Int,
  exact~ : Bool,
) -> Bytes raise NrrdError {
  let output = @buffer.Buffer()
  decode_gzip_into(data, count, skip, exact~, Some(output))
  output.to_bytes()
}

///| Emit one independent compressed file. The caller checks the aggregate
/// padding and payload budgets before entering this path.
fn gzip_file_output(raw : BytesView, h : NrrdHeader) -> Bytes raise NrrdError {
  let packed = if h.byte_skip == 0 {
    @gzip.compress(raw)
  } else {
    let prefixed = add_file_padding(raw.to_owned(), 0, h.byte_skip)
    @gzip.compress(prefixed)
  }
  add_file_padding(packed, h.line_skip, h.line_skip)
}
