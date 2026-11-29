///|
fn bzip2_error(error : @bzip2.Bzip2Error) -> NrrdError {
  match error {
    InvalidHeader(message) | CorruptData(message) => NrrdError("bzip2: \{message}")
    ChecksumMismatch(expected~, got~) =>
      NrrdError("bzip2: CRC mismatch (expected \{expected}, got \{got})")
    UnexpectedEOF => NrrdError("bzip2: truncated stream")
  }
}

///| Each bzip2 stream has its own block size and combined CRC. A single
/// dataset file can contain multiple byte-aligned streams.
fn decode_bzip2_stream(data : BytesView, output : CompressedOutput) -> Unit raise NrrdError {
  if data.length() == 0 {
    raise NrrdError("bzip2: truncated stream")
  }
  let mut start = 0
  while start < data.length() {
    let inflater = @bzip2.Inflater::new()
    inflater.src(data[start:])
    while true {
      match inflater.decode() {
        Data(bytes) => output.consume(bytes)
        End => {
          start += inflater.consumed()
          break
        }
        Await => raise NrrdError("bzip2: truncated stream")
        Error(error) => raise bzip2_error(error)
      }
    }
  }
}
