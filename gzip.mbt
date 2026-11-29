///|
let gzip_crc_table : FixedArray[UInt32] = FixedArray::makei(256, i => {
  let mut crc = i.reinterpret_as_uint()
  for _ in 0..<8 {
    crc = if (crc & 1U) == 0U { crc >> 1 } else { (crc >> 1) ^ 0xedb88320U }
  }
  crc
})

///|
fn gzip_crc_update(crc : UInt32, bytes : BytesView) -> UInt32 {
  let mut value = crc
  for byte in bytes {
    let index = ((value ^ byte.to_uint()) & 255U).reinterpret_as_int()
    value = (value >> 8) ^ gzip_crc_table[index]
  }
  value
}

///|
fn gzip_u32_le(bytes : BytesView, at : Int32) -> UInt32 {
  bytes[at].to_uint() |
  (bytes[at + 1].to_uint() << 8) |
  (bytes[at + 2].to_uint() << 16) |
  (bytes[at + 3].to_uint() << 24)
}

///|
fn gzip_skip_string(bytes : BytesView, start : Int32) -> Int32 raise NrrdError {
  for at in start..<bytes.length() {
    if bytes[at] == b'\x00' {
      return at + 1
    }
  }
  raise NrrdError("gzip: truncated header")
}

///|
/// Validate the RFC 1952 header and locate the start of raw DEFLATE.
/// The caller has checked the two magic bytes.
fn gzip_header_end(bytes : BytesView, start : Int32) -> Int32 raise NrrdError {
  let end = bytes.length()
  if end - start < 10 {
    raise NrrdError("gzip: truncated header")
  }
  if bytes[start + 2] != b'\x08' {
    raise NrrdError("gzip: unsupported compression method")
  }
  let flags = bytes[start + 3].to_int()
  if (flags & 0xe0) != 0 {
    raise NrrdError("gzip: reserved flags are set")
  }

  let mut at = start + 10
  if (flags & 4) != 0 {
    if end - at < 2 {
      raise NrrdError("gzip: truncated extra field")
    }
    let length = bytes[at].to_int() | (bytes[at + 1].to_int() << 8)
    at += 2
    if length > end - at {
      raise NrrdError("gzip: truncated extra field")
    }
    at += length
  }
  if (flags & 8) != 0 {
    at = gzip_skip_string(bytes, at)
  }
  if (flags & 16) != 0 {
    at = gzip_skip_string(bytes, at)
  }
  if (flags & 2) != 0 {
    if end - at < 2 {
      raise NrrdError("gzip: truncated header CRC")
    }
    let expected = bytes[at].to_uint() | (bytes[at + 1].to_uint() << 8)
    let actual = gzip_crc_update(0xffffffffU, bytes[start:at]) ^ 0xffffffffU
    if (actual & 0xffffU) != expected {
      raise NrrdError("gzip: header CRC-16 mismatch")
    }
    at += 2
  }
  at
}

///|
/// Both toolchains' raw inflater leaves the trailer unread. Track CRC and
/// ISIZE incrementally while retaining only the NRRD payload via output.
fn gzip_inflate_member(
  bytes : BytesView,
  start : Int32,
  decoder : @flate.IncrementalDecoder,
  scratch : FixedArray[Byte],
  output : CompressedOutput,
) -> Int32 raise NrrdError {
  decoder.reset()
  let mut at = start
  let mut crc = 0xffffffffU
  let mut size = 0U
  for ;; {
    let step = decoder.step(bytes[at:], scratch.mut_view()) catch {
      @flate.InflateError(_, message) => raise NrrdError("gzip: \{message}")
    }
    at += step.consumed
    let plain = scratch.unsafe_reinterpret_as_bytes()[:step.produced]
    crc = gzip_crc_update(crc, plain)
    size += step.produced.reinterpret_as_uint()
    output.consume(plain)
    match step.status {
      Done => break
      NeedMoreInput => raise NrrdError("gzip: truncated stream")
      NeedMoreOutput =>
        if step.produced == 0 && step.consumed == 0 {
          raise NrrdError("gzip decoder made no progress")
        }
    }
  }
  if bytes.length() - at < 8 {
    raise NrrdError("gzip: truncated trailer")
  }
  if (crc ^ 0xffffffffU) != gzip_u32_le(bytes, at) {
    raise NrrdError("gzip: CRC-32 mismatch")
  }
  if size != gzip_u32_le(bytes, at + 4) {
    raise NrrdError("gzip: length mismatch")
  }
  at + 8
}

///|
/// Verify every member, including those after the declared data.
fn decode_gzip_stream(
  data : BytesView,
  output : CompressedOutput,
) -> Unit raise NrrdError {
  if data.length() == 0 {
    raise NrrdError("gzip: truncated stream")
  }
  let decoder = @flate.IncrementalDecoder()
  let scratch = FixedArray::make(16384, b'\x00')
  let mut at = 0
  while at < data.length() {
    if data[at] == b'\x1f' && data.length() - at == 1 {
      raise NrrdError("gzip: truncated header")
    }
    if data[at] != b'\x1f' || data[at + 1] != b'\x8b' {
      if at == 0 {
        raise NrrdError("gzip: bad magic")
      }
      raise NrrdError("extra compressed bytes after the last gzip member")
    }
    let deflate_start = gzip_header_end(data, at)
    at = gzip_inflate_member(data, deflate_start, decoder, scratch, output)
  }
}
