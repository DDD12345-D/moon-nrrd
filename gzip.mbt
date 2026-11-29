///| Verify every member, including those after the declared data.
fn decode_gzip_stream(data : BytesView, output : CompressedOutput) -> Unit raise NrrdError {
  let decoder = @gzip.Decoder()
  let scratch = FixedArray::make(16384, b'\x00')
  let mut input_at = 0
  while !decoder.is_finished() {
    let step = decoder.finish(data[input_at:], scratch.mut_view()) catch {
      @gzip.GzipError(_, message) => raise NrrdError(message)
    }
    input_at += step.consumed
    output.consume(scratch.unsafe_reinterpret_as_bytes()[:step.produced])
    if step.consumed == 0 && step.produced == 0 && !decoder.is_finished() {
      raise NrrdError("gzip decoder made no progress")
    }
  }
  if input_at != data.length() || decoder.unused_input().length() != 0 {
    raise NrrdError("extra compressed bytes after the last gzip member")
  }
}
