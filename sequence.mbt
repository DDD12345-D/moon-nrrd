///| Teem-compatible filename sequences use one decimal conversion

///|
/// (%d or %<width>d) and may escape a percent sign as %%.
priv struct FileSequence {
  prefix : String
  suffix : String
  width : Int32
  zero_pad : Bool
  first : Int64
  step : Int64
  count : Int32
  subdim : Int32?
}

///|
fn is_decimal_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn sequence_conversion_start(format : String) -> Int32? {
  let mut at = 0
  while at + 1 < format.length() {
    if format.get_char(at) != Some('%') {
      at += 1
    } else if char_at(format, at + 1) == '%' {
      at += 2
    } else {
      return Some(at + 1)
    }
  }
  None
}

///|
fn parse_sequence_int(text : String, field : String) -> Int32 raise NrrdError {
  match parse_int_str(text) {
    Some(value) => value
    None => raise NrrdError("data file sequence: invalid \{field} '\{text}'")
  }
}

///|
fn parse_file_sequence(desc : String) -> FileSequence? raise NrrdError {
  if !desc.contains("%") {
    return None
  }
  let fields = split_ws_tokens(desc)
  if fields.is_empty() {
    return None
  }
  let format = fields[0]
  let mut conversion = match sequence_conversion_start(format) {
    Some(at) => at
    None => return None
  }
  while format.get_char(conversion) is Some(c) && is_decimal_digit(c) {
    conversion += 1
  }
  // Reserve a bad conversion only when followed by the three range integers.
  let has_range = fields.length() >= 4 &&
    parse_int_str(fields[1]) is Some(_) &&
    parse_int_str(fields[2]) is Some(_) &&
    parse_int_str(fields[3]) is Some(_)
  if format.get_char(conversion) != Some('d') && !has_range {
    return None
  }
  if fields.length() != 4 && fields.length() != 5 {
    raise NrrdError("data file sequence: expected format min max step [subdim]")
  }
  check_line_value_trimmed(
    desc.replace_all(old="\t", new=" "),
    "data file sequence",
  )
  let prefix = StringBuilder()
  let suffix = StringBuilder()
  let mut found = false
  let mut width = 0
  let mut zero_pad = false
  let mut at = 0
  while at < format.length() {
    let c = char_at(format, at)
    let out = if found { suffix } else { prefix }
    at += 1
    if c != '%' {
      out.write_char(c)
    } else if format.get_char(at) == Some('%') {
      out.write_char('%')
      at += 1
    } else {
      if found {
        raise NrrdError("data file sequence: expected one decimal conversion")
      }
      zero_pad = format.get_char(at) == Some('0')
      while at < format.length() && is_decimal_digit(char_at(format, at)) {
        let digit = char_at(format, at).to_int() - '0'.to_int()
        width = width * 10 + digit
        if width > 1024 {
          raise NrrdError("data file sequence: decimal width exceeds 1024")
        }
        at += 1
      }
      if format.get_char(at) != Some('d') {
        raise NrrdError(
          "data file sequence: expected %d with optional decimal width",
        )
      }
      found = true
      at += 1
    }
  }
  if !found {
    raise NrrdError("data file sequence: missing decimal conversion")
  }
  let first = parse_sequence_int(fields[1], "minimum").to_int64()
  let last = parse_sequence_int(fields[2], "maximum").to_int64()
  let step = parse_sequence_int(fields[3], "step").to_int64()
  let subdim = if fields.length() == 5 {
    Some(parse_sequence_int(fields[4], "subdim"))
  } else {
    None
  }
  if step == 0L {
    raise NrrdError("data file sequence: step must be nonzero")
  }
  let distance = last - first
  if (distance < 0L && step > 0L) || (distance > 0L && step < 0L) {
    raise NrrdError("data file sequence: step points away from the endpoint")
  }
  let count = distance / step + 1L
  if count > 2147483647L {
    raise NrrdError("data file sequence: filename count overflow")
  }
  Some({
    prefix: prefix.to_string(),
    suffix: suffix.to_string(),
    width,
    zero_pad,
    first,
    step,
    count: count.to_int(),
    subdim,
  })
}

///|
fn FileSequence::filename(self : FileSequence, index : Int32) -> String {
  let number = self.first + self.step * index.to_int64()
  let magnitude = (if number < 0L { -number } else { number }).to_string()
  let padding = self.width -
    magnitude.length() -
    (if number < 0L { 1 } else { 0 })
  let out = StringBuilder()
  out.write_string(self.prefix)
  if number < 0L && self.zero_pad {
    out.write_char('-')
  }
  for _ in 0..<padding {
    out.write_char(if self.zero_pad { '0' } else { ' ' })
  }
  if number < 0L && !self.zero_pad {
    out.write_char('-')
  }
  out.write_string(magnitude)
  out.write_string(self.suffix)
  out.to_string()
}

///|
fn FileSequence::values_per_file(
  self : FileSequence,
  h : NrrdHeader,
) -> Int32 raise NrrdError {
  // Bound the expanded path list independently of the input header length.
  let number_width = if self.width > 11 { self.width } else { 11 }
  let name_width = self.prefix.length() + self.suffix.length() + number_width
  if self.count > max_header_bytes() / name_width {
    raise NrrdError("data file sequence: expanded filename budget exceeded")
  }
  list_values_per_file({ ..h, data_file_subdim: self.subdim, }, self.count)
}

///|
fn file_sequence_for_header(h : NrrdHeader) -> FileSequence? raise NrrdError {
  match h.data_file {
    Some(desc) if !is_list_header(h) => parse_file_sequence(desc)
    _ => None
  }
}

///|
fn uses_multi_file_layout(h : NrrdHeader) -> Bool raise NrrdError {
  is_list_header(h) || file_sequence_for_header(h) is Some(_)
}

///|
fn reject_multi_file_output(h : NrrdHeader) -> Unit raise NrrdError {
  if uses_multi_file_layout(h) {
    raise NrrdError("use assemble_multi_file for LIST or formatted sequences")
  }
}

///|
/// An existing shard layout describes the source geometry.
fn data_file_after_transform(h : NrrdHeader) -> String? raise NrrdError {
  if uses_multi_file_layout(h) {
    None
  } else {
    h.data_file
  }
}

///|
fn multi_file_layout(h : NrrdHeader) -> (Array[String], Int32)? raise NrrdError {
  match h.list_filenames {
    Some(names) => Some((names, list_values_per_file(h, names.length())))
    None =>
      match file_sequence_for_header(h) {
        Some(sequence) => {
          let count = sequence.values_per_file(h)
          let names = Array::makei(sequence.count, i => sequence.filename(i))
          Some((names, count))
        }
        None => None
      }
  }
}

///| Resolve the filenames in stored order for LIST or a formatted sequence.

///| Returns None for attached data and single-file detached headers.

///|
/// The caller resolves paths and reads the files.
pub fn multi_file_names(h : NrrdHeader) -> Array[String]? raise NrrdError {
  match multi_file_layout(h) {
    Some((names, _)) => Some(names.copy())
    None => None
  }
}
