///|
fn check_integer_carrier(h : NrrdHeader, kind : String) -> Unit raise NrrdError {
  ignore(check_i64_header(h, kind))
  if normalize_encoding(h.encoding) != "ascii" {
    ignore(i64_endian(h))
  }
}

///|
/// Crop native Int64 values. Returns the new header and values in file order.
pub fn crop_int64(
  h : NrrdHeader,
  values : Array[Int64],
  start : Array[Int32],
  size : Array[Int32],
  budget~ : Int32 = max_data_elements(),
) -> (NrrdHeader, Array[Int64]) raise NrrdError {
  check_integer_carrier(h, "int64")
  crop_elements(h, values, start, size, budget)
}

///|
/// Slice native Int64 values and remove the fixed axis.
pub fn slice_int64(
  h : NrrdHeader,
  values : Array[Int64],
  axis : Int32,
  index : Int32,
  budget~ : Int32 = max_data_elements(),
) -> (NrrdHeader, Array[Int64]) raise NrrdError {
  check_integer_carrier(h, "int64")
  slice_elements(h, values, axis, index, budget)
}

///|
/// Crop native UInt64 values. Returns the new header and values in file order.
pub fn crop_uint64(
  h : NrrdHeader,
  values : Array[UInt64],
  start : Array[Int32],
  size : Array[Int32],
  budget~ : Int32 = max_data_elements(),
) -> (NrrdHeader, Array[UInt64]) raise NrrdError {
  check_integer_carrier(h, "uint64")
  crop_elements(h, values, start, size, budget)
}

///|
/// Slice native UInt64 values and remove the fixed axis.
pub fn slice_uint64(
  h : NrrdHeader,
  values : Array[UInt64],
  axis : Int32,
  index : Int32,
  budget~ : Int32 = max_data_elements(),
) -> (NrrdHeader, Array[UInt64]) raise NrrdError {
  check_integer_carrier(h, "uint64")
  slice_elements(h, values, axis, index, budget)
}

///|
fn check_block_carrier(
  h : NrrdHeader,
  values : Array[Bytes],
) -> Unit raise NrrdError {
  let (count, width) = check_block_header(h)
  if values.length() != count {
    raise NrrdError(
      "values count \{values.length()} does not match product of sizes \{count}",
    )
  }
  for index in 0..<count {
    check_block_element_width(values[index], index, width)
  }
}

///|
/// Crop an opaque block array by selecting complete immutable blocks.
pub fn crop_block(
  h : NrrdHeader,
  values : Array[Bytes],
  start : Array[Int32],
  size : Array[Int32],
  budget~ : Int32 = max_data_elements(),
) -> (NrrdHeader, Array[Bytes]) raise NrrdError {
  check_block_carrier(h, values)
  crop_elements(h, values, start, size, budget)
}

///|
/// Slice an opaque block array, preserving block widths and bytes.
pub fn slice_block(
  h : NrrdHeader,
  values : Array[Bytes],
  axis : Int32,
  index : Int32,
  budget~ : Int32 = max_data_elements(),
) -> (NrrdHeader, Array[Bytes]) raise NrrdError {
  check_block_carrier(h, values)
  slice_elements(h, values, axis, index, budget)
}
