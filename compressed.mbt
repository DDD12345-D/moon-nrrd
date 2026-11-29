///| Bound retained compressed-encoding payload bytes to 2^24 eight-byte
/// values. The separate skip allowance matches the assembly limit.
fn check_compressed_bytes(bytes : Int64, encoding : String) -> Unit raise NrrdError {
  if bytes > 134217728L {
    raise NrrdError("\{encoding} payload exceeds the 128 MiB byte budget")
  }
}

///|
fn check_compressed_skips(h : NrrdHeader, files : Int, encoding : String) -> Unit raise NrrdError {
  if h.byte_skip.to_int64() * files.to_int64() > 16777216L {
    raise NrrdError("\{encoding} decompressed skip exceeds the 16 MiB budget")
  }
}

///| Track only the declared prefix and data, even when decoding trailing
/// plaintext for integrity verification.
priv struct CompressedOutput {
  mut skip : Int
  mut remaining : Int
  exact : Bool
  encoding : String
  target : @buffer.Buffer?
}

///|
fn CompressedOutput::consume(self : CompressedOutput, bytes : BytesView) -> Unit raise NrrdError {
  let discard = self.skip.min(bytes.length())
  self.skip -= discard
  let available = bytes.length() - discard
  let keep = self.remaining.min(available)
  if self.exact && keep < available {
    raise NrrdError("extra data after the declared \{self.encoding} payload")
  }
  if self.target is Some(target) {
    target.write_bytesview(bytes[discard:discard + keep])
  }
  self.remaining -= keep
}

///|
fn decode_compressed_into(
  data : BytesView,
  count : Int,
  skip : Int,
  encoding : String,
  exact~ : Bool,
  target : @buffer.Buffer?,
) -> Unit raise NrrdError {
  let output = CompressedOutput::{ skip, remaining: count, exact, encoding, target }
  if encoding == "gzip" {
    decode_gzip_stream(data, output)
  } else {
    decode_bzip2_stream(data, output)
  }
  if output.skip > 0 {
    raise NrrdError("byte skip exceeds the decompressed \{encoding} payload")
  }
  if output.remaining > 0 {
    raise NrrdError("short \{encoding} payload: expected \{count} bytes, got \{count - output.remaining}")
  }
}

///|
fn decode_compressed_payload(
  data : BytesView,
  count : Int,
  skip : Int,
  encoding : String,
  exact~ : Bool,
) -> Bytes raise NrrdError {
  let output = @buffer.Buffer()
  decode_compressed_into(data, count, skip, encoding, exact~, Some(output))
  output.to_bytes()
}

///|
fn compress_payload(data : BytesView, encoding : String) -> Bytes raise NrrdError {
  if encoding == "gzip" {
    @gzip.compress(data)
  } else {
    @bzip2.compress(data, level=1) catch { e => raise bzip2_error(e) }
  }
}

///| Emit one independent compressed file after checking the aggregate
/// padding and payload budgets.
fn compressed_file_output(raw : BytesView, h : NrrdHeader, encoding : String) -> Bytes raise NrrdError {
  let packed = if h.byte_skip == 0 {
    compress_payload(raw, encoding)
  } else {
    let prefixed = add_file_padding(raw.to_owned(), 0, h.byte_skip)
    compress_payload(prefixed, encoding)
  }
  add_file_padding(packed, h.line_skip, h.line_skip)
}
