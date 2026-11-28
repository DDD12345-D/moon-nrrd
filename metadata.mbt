///| Optional NRRD data range and per-axis metadata. A missing list

///|
/// means the field was absent. Within a numeric list, None means nan.
pub(all) struct NrrdMetadata {
  min : Double?
  max : Double?
  old_min : Double?
  old_max : Double?
  spacings : Array[Double?]?
  thicknesses : Array[Double?]?
  axis_mins : Array[Double?]?
  axis_maxs : Array[Double?]?
  units : Array[String]?
}

///|
/// Unset all nine fields. Use struct update syntax to set selected fields.
pub fn NrrdMetadata::empty() -> NrrdMetadata {
  {
    min: None,
    max: None,
    old_min: None,
    old_max: None,
    spacings: None,
    thicknesses: None,
    axis_mins: None,
    axis_maxs: None,
    units: None,
  }
}

///|
fn known_number(number : Double?) -> Double? {
  match number {
    Some(n) if !n.is_nan() => Some(n)
    _ => None
  }
}

///|
fn metadata_if_present(m : NrrdMetadata) -> NrrdMetadata? {
  if known_number(m.min) is None &&
    known_number(m.max) is None &&
    known_number(m.old_min) is None &&
    known_number(m.old_max) is None &&
    m.spacings is None &&
    m.thicknesses is None &&
    m.axis_mins is None &&
    m.axis_maxs is None &&
    m.units is None {
    None
  } else {
    Some(m)
  }
}

///|
fn parse_metadata_number(
  text : String,
  field : String,
) -> Double? raise NrrdError {
  match text.to_lower() {
    "nan" | "+nan" | "-nan" => None
    "inf" | "+inf" | "infinity" | "+infinity" => Some(@double.infinity)
    "-inf" | "-infinity" => Some(@double.neg_infinity)
    _ =>
      match parse_double_str(text) {
        Some(value) if !value.is_inf() && !value.is_nan() => Some(value)
        _ => raise NrrdError("\{field}: invalid number '\{text}'")
      }
  }
}

///|
fn parse_axis_numbers(
  text : String,
  field : String,
) -> Array[Double?] raise NrrdError {
  let numbers : Array[Double?] = []
  for token in split_ws_tokens(text) {
    numbers.push(parse_metadata_number(token, field))
  }
  numbers
}

///|
fn validate_metadata(h : NrrdHeader, m : NrrdMetadata) -> Unit raise NrrdError {
  for (field, value) in [("old min", m.old_min), ("old max", m.old_max)] {
    if value is Some(v) && v.is_inf() {
      raise NrrdError("\{field}: infinity is invalid")
    }
  }
  for
    (field, numbers) in [
      ("spacings", m.spacings),
      ("thicknesses", m.thicknesses),
      ("axis mins", m.axis_mins),
      ("axis maxs", m.axis_maxs),
    ] {
    if numbers is Some(values) {
      if values.length() != h.dimension {
        raise NrrdError(
          "\{field} count \{values.length()} does not match dimension \{h.dimension}",
        )
      }
      for axis in 0..<h.dimension {
        if known_number(values[axis]) is Some(value) {
          if value.is_inf() ||
            (field == "spacings" && value == 0.0) ||
            (field == "thicknesses" && value < 0.0) {
            raise NrrdError("\{field}: invalid value at axis \{axis}")
          }
          if field != "thicknesses" &&
            !h.space_directions.is_empty() &&
            h.space_directions[axis] is Some(_) {
            raise NrrdError(
              "\{field}: axis \{axis} conflicts with space directions",
            )
          }
        }
      }
    }
  }
  if m.units is Some(units) {
    if units.length() != h.dimension {
      raise NrrdError(
        "units count \{units.length()} does not match dimension \{h.dimension}",
      )
    }
    if !h.space_directions.is_empty() {
      for axis in 0..<h.dimension {
        if !units[axis].is_empty() && h.space_directions[axis] is Some(_) {
          raise NrrdError("units: axis \{axis} conflicts with space directions")
        }
      }
    }
  }
}

///|
fn write_metadata(
  out : StringBuilder,
  m : NrrdMetadata,
) -> Unit raise NrrdError {
  for
    (field, value) in [
      ("min", m.min),
      ("max", m.max),
      ("old min", m.old_min),
      ("old max", m.old_max),
    ] {
    if known_number(value) is Some(number) {
      out.write_string("\{field}: \{format_float(number)}\n")
    }
  }
  for
    (field, numbers) in [
      ("spacings", m.spacings),
      ("thicknesses", m.thicknesses),
      ("axis mins", m.axis_mins),
      ("axis maxs", m.axis_maxs),
    ] {
    if numbers is Some(values) {
      out.write_string("\{field}:")
      for value in values {
        let token = match known_number(value) {
          Some(number) => format_float(number)
          None => "nan"
        }
        out.write_string(" \{token}")
      }
      out.write_char('\n')
    }
  }
  if m.units is Some(units) {
    out.write_string(
      "units: \{format_quoted_list(units, "units", allow_backslash=true)}\n",
    )
  }
}

///|
fn axis_value(numbers : Array[Double?]?, axis : Int32) -> Double? {
  match numbers {
    Some(values) => known_number(values[axis])
    None => None
  }
}

///|
fn axis_intervals(h : NrrdHeader, axis : Int32) -> Int32? {
  match h.centers {
    Some(centers) =>
      match centers[axis].to_lower() {
        "node" => Some(h.sizes[axis] - 1)
        "cell" => Some(h.sizes[axis])
        _ => None
      }
    None => None
  }
}

///|
/// Evaluate a position measured from the first endpoint in both calls.
fn axis_position(first : Double, last : Double, index : Int, count : Int) -> Double {
  let right = index.to_double()
  let span = count.to_double()
  if (first < 0.0 && last > 0.0) || (first > 0.0 && last < 0.0) {
    // Integer weights preserve exact cancellations that rounded ratios can lose.
    let left = (count - index).to_double()
    let first_term = first * left
    let last_term = last * right
    if first_term.is_inf() || last_term.is_inf() {
      // Power-of-two scaling keeps either weighted term finite.
      let scale = 2147483648.0
      ((first / scale * left + last / scale * right) / span) * scale
    } else {
      (first_term + last_term) / span
    }
  } else {
    first + (right / span) * (last - first)
  }
}

///| Adjust one declared endpoint. Use the endpoint pair with known

///|
/// centering, or the given spacing for a one-sided range.
fn crop_axis_endpoint(
  endpoint : Double?,
  other : Double?,
  spacing : Double?,
  moved : Int32,
  intervals : Int32?,
  from_start~ : Bool,
) -> Double? {
  if moved == 0 {
    return endpoint
  }
  let current = match known_number(endpoint) {
    Some(value) => value
    None => return None
  }
  let distance = moved.to_double()
  let shifted = match (other, intervals) {
    (Some(opposite), Some(count)) if count > 0 =>
      if moved == count {
        opposite
      } else {
        if from_start {
          axis_position(current, opposite, moved, count)
        } else {
          axis_position(opposite, current, count - moved, count)
        }
      }
    _ =>
      match spacing {
        Some(step) =>
          current + (if from_start { distance } else { -distance }) * step
        None => return None
      }
  }
  if shifted.is_inf() || shifted.is_nan() {
    None
  } else {
    Some(shifted)
  }
}

///|
fn crop_standard_metadata(
  h : NrrdHeader,
  start : Array[Int32],
  size : Array[Int32],
) -> NrrdMetadata? {
  let m = match h.metadata {
    Some(value) => value
    None => return None
  }
  let axis_mins = m.axis_mins.map(values => {
    Array::makei(h.dimension, axis => {
      crop_axis_endpoint(
        values[axis],
        axis_value(m.axis_maxs, axis),
        axis_value(m.spacings, axis),
        start[axis],
        axis_intervals(h, axis),
        from_start=true,
      )
    })
  })
  let axis_maxs = m.axis_maxs.map(values => {
    Array::makei(h.dimension, axis => {
      crop_axis_endpoint(
        values[axis],
        axis_value(m.axis_mins, axis),
        axis_value(m.spacings, axis),
        h.sizes[axis] - start[axis] - size[axis],
        axis_intervals(h, axis),
        from_start=false,
      )
    })
  })
  metadata_if_present({
    ..m,
    min: None,
    max: None,
    spacings: m.spacings.map(values => values.copy()),
    thicknesses: m.thicknesses.map(values => values.copy()),
    axis_mins,
    axis_maxs,
    units: m.units.map(values => values.copy()),
  })
}

///|
fn[T] remove_metadata_axis(field : Array[T]?, axis : Int32) -> Array[T]? {
  field.map(values => {
    Array::makei(values.length() - 1, i => {
      values[if i < axis { i } else { i + 1 }]
    })
  })
}

///|
fn slice_standard_metadata(h : NrrdHeader, axis : Int32) -> NrrdMetadata? {
  match h.metadata {
    Some(m) =>
      metadata_if_present({
        ..m,
        min: None,
        max: None,
        spacings: remove_metadata_axis(m.spacings, axis),
        thicknesses: remove_metadata_axis(m.thicknesses, axis),
        axis_mins: remove_metadata_axis(m.axis_mins, axis),
        axis_maxs: remove_metadata_axis(m.axis_maxs, axis),
        units: remove_metadata_axis(m.units, axis),
      })
    None => None
  }
}
