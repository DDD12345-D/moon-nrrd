///|
fn validate_skips(h : NrrdHeader) -> Unit raise NrrdError {
  if h.line_skip < 0 {
    raise NrrdError("line skip must be nonnegative, got \{h.line_skip}")
  }
  if h.byte_skip < -1 {
    raise NrrdError("byte skip must be at least -1, got \{h.byte_skip}")
  }
  if h.byte_skip == -1 && normalize_encoding(h.encoding) != "raw" {
    raise NrrdError("byte skip -1 requires raw encoding")
  }
}

///| Locate the first data byte within one file or the attached body.

///|
/// raw_bytes is the size of this file's data when seeking from EOF.
fn file_payload_start(
  data : Bytes,
  h : NrrdHeader,
  raw_bytes : Int32,
) -> Int32 raise NrrdError {
  if h.byte_skip == -1 {
    if raw_bytes > data.length() {
      raise NrrdError(
        "byte skip -1: need \{raw_bytes} bytes, have \{data.length()}",
      )
    }
    return data.length() - raw_bytes
  }
  let at = skip_file_lines(data, h.line_skip)
  if h.byte_skip > data.length() - at {
    raise NrrdError("byte skip exceeds the available bytes after line skip")
  }
  at + h.byte_skip
}

///|
fn skip_file_lines(data : Bytes, lines : Int) -> Int raise NrrdError {
  let mut at = 0
  for _ in 0..<lines {
    while at < data.length() && data[at] != b'\n' {
      at += 1
    }
    if at == data.length() {
      raise NrrdError("line skip exceeds the available line endings")
    }
    at += 1
  }
  at
}

///| Multi-file assembly returns a compact payload; its individual

///| files have already been positioned. Single-file decoding receives

///|
/// the original file payload after splitting an attached header.
fn payload_for_decode(
  data : Bytes,
  h : NrrdHeader,
  values : Int32,
) -> Bytes raise NrrdError {
  if (h.line_skip == 0 && h.byte_skip == 0) || uses_multi_file_layout(h) {
    return data
  }
  let raw_bytes = if normalize_encoding(h.encoding) == "raw" {
    raw_file_size(h, values)
  } else {
    0
  }
  let at = file_payload_start(data, h, raw_bytes)
  if raw_bytes == 0 {
    return data[at:].to_owned()
  }
  let remaining = data.length() - at
  if raw_bytes > remaining {
    raise NrrdError(
      "truncated data: need \{raw_bytes} bytes, have \{remaining}",
    )
  }
  data[at:at + raw_bytes].to_owned()
}

///| Bound materialized prefix bytes across one assembly. For -1,

///| line padding retains compatibility with readers that scan lines

///|
/// before seeking from EOF.
fn file_padding_size(h : NrrdHeader, files : Int32) -> Int32 raise NrrdError {
  let bytes = if h.byte_skip < 0 { 0 } else { h.byte_skip }
  let per_file = h.line_skip.to_int64() + bytes.to_int64()
  if per_file * files.to_int64() > 16777216L {
    raise NrrdError("output skip padding exceeds the 16 MiB assembly budget")
  }
  per_file.to_int()
}

///|
fn add_file_padding(
  data : Bytes,
  lines : Int32,
  padding : Int32,
) -> Bytes raise NrrdError {
  if padding == 0 {
    return data
  }
  if data.length() > 2147483647 - padding {
    raise NrrdError("padded payload byte length overflow")
  }
  Bytes::from_array(
    Array::makei(padding + data.length(), i => {
      if i < lines {
        b'\n'
      } else if i < padding {
        b'\x00'
      } else {
        data[i - padding]
      }
    }),
  )
}
