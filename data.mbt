///| Data-level operations on NRRD datasets (header + real values).
///| crop_data: dimension-preserving crop with real value subset.
///| G2 design §3.3: NrrdData is first-class; input/output both
///| carry data and the element count is validated against shapes.
///|
///| Index convention: linear order follows the file (sizes[0] is
///| the fastest axis).  Crop parameters are `start` + `size` arrays
///| (per-axis start index and output extent), never a half-open
///| interval mixed with sizes.

///| Dataset = header + values in file linear order.
pub(all) struct NrrdData {
  header : NrrdHeader
  values : Array[Double]
}

///| Allocation budget shared by data operations (G2 v2 §7.2).
fn max_data_elements() -> Int {
  16777216
}

///| Overflow-safe product of sizes; raises on non-positive or overflow.
fn data_product(sizes : Array[Int]) -> Int raise NrrdError {
  let mut acc = 1
  for s in sizes {
    if s <= 0 {
      raise NrrdError("non-positive size \{s}")
    }
    if acc > 2147483647 / s {
      raise NrrdError("dimension product overflows; refusing to allocate")
    }
    acc = acc * s
  }
  acc
}

///| Validate crop start+size against a header without touching values.
///| Uses subtraction form (`start > sizes - size`) to avoid
///| overflow when computing `start + size`.
fn validate_crop_params(
  h : NrrdHeader,
  start : Array[Int],
  size : Array[Int],
) -> Unit raise NrrdError {
  let dim = h.dimension
  if start.length() != dim {
    raise NrrdError(
      "start length \{start.length()} does not match dimension \{dim}",
    )
  }
  if size.length() != dim {
    raise NrrdError(
      "size length \{size.length()} does not match dimension \{dim}",
    )
  }
  for i = 0; i < dim; i = i + 1 {
    let s0 = start[i]
    let sz = size[i]
    if s0 < 0 {
      raise NrrdError("start[\{i}] = \{s0} must be non-negative")
    }
    if sz <= 0 {
      raise NrrdError("size[\{i}] = \{sz} must be positive")
    }
    // overflow-safe: check start + size <= sizes[i] via subtraction
    if sz > h.sizes[i] {
      raise NrrdError(
        "size[\{i}] = \{sz} exceeds sizes[\{i}] = \{h.sizes[i]}",
      )
    }
    if s0 > h.sizes[i] - sz {
      raise NrrdError(
        "crop range [\{s0}, \{s0}+\{sz}) exceeds sizes[\{i}] = \{h.sizes[i]}",
      )
    }
  }
}

///| Resolve the effective space dimension from a header, if spatial
///| identity is present.  Returns None for headers with no spatial
///| identity at all (no space, no space dimension, no orientation
///| fields).  Raises for partial/inconsistent spatial info.
fn effective_space_dim(h : NrrdHeader) -> Int? raise NrrdError {
  match (h.space, h.space_dimension) {
    (Some(_), Some(_)) => raise NrrdError(
      "space and space dimension are mutually exclusive",
    )
    (None, None) => {
      // no identity: complete absence of spatial info is OK for data ops
      let has_orient = h.space_origin is Some(_) ||
        !h.space_directions.is_empty() ||
        h.space_units is Some(_)
      if has_orient {
        raise NrrdError(
          "incomplete spatial info: orientation fields without space or space dimension",
        )
      }
      None
    }
    _ => {
      let sd : Int = match h.space_dimension {
        Some(sd) => {
          if sd < 1 {
            raise NrrdError("space dimension must be positive")
          }
          sd
        }
        None => match h.space {
          Some(name) => named_space_dimension(name)
          None => raise NrrdError("unreachable")
        }
      }
      // space units: optional per existing contract (not made required here)
      match h.space_units {
        Some(us) =>
          if us.length() != sd {
            raise NrrdError(
              "space units count \{us.length()} does not match space dimension \{sd}",
            )
          }
        None => ()
      }
      // completeness: origin MUST exist with correct length
      match h.space_origin {
        Some(o) =>
          if o.length() != sd {
            raise NrrdError(
              "space origin count \{o.length()} does not match space dimension \{sd}",
            )
          }
        None => raise NrrdError(
          "incomplete spatial info: missing space origin",
        )
      }
      // completeness: directions row count MUST match array dimension
      if h.space_directions.length() != h.dimension {
        raise NrrdError(
          "space directions count \{h.space_directions.length()} does not match dimension \{h.dimension}",
        )
      }
      for row in h.space_directions {
        match row {
          Some(v) =>
            if v.length() != sd {
              raise NrrdError(
                "space direction vector length \{v.length()} does not match space dimension \{sd}",
              )
            }
          None => ()
        }
      }
      Some(sd)
    }
  }
}

///| Keep a narrower kind when the selected components still describe it.
///| Otherwise a shortened fixed-size kind becomes unknown (NRRD §6).
///| Teem treats a masked 2D matrix as five components: mask plus four.
fn shortened_axis_kind(kind : String, start : Int, size : Int) -> String {
  match kind.to_lower() {
    "4-color" => if size == 3 { "3-color" } else { "???" }
    "rgba-color" | "rgbacolor" | "rgba" =>
      if start == 0 && size == 3 { "RGB-color" } else { "???" }
    "4-vector" =>
      match size {
        2 => "2-vector"
        3 => "3-vector"
        _ => "???"
      }
    "3-vector" => if size == 2 { "2-vector" } else { "???" }
    "2d-masked-symmetric-matrix" | "2d-masked-sym-matrix"
    | "2d-masked-symmetric-tensor" | "2d-masked-sym-tensor" =>
      if start == 1 && size == 3 { "2D-symmetric-matrix" } else { "???" }
    "2d-masked-matrix" | "2d-masked-tensor" =>
      if start == 1 && size == 4 { "2D-matrix" } else { "???" }
    "3d-masked-symmetric-matrix" | "3d-masked-sym-matrix"
    | "3d-masked-symmetric-tensor" | "3d-masked-sym-tensor" =>
      if start == 1 && size == 6 { "3D-symmetric-matrix" } else { "???" }
    "3d-masked-matrix" | "3d-masked-tensor" =>
      if start == 1 && size == 9 { "3D-matrix" } else { "???" }
    "stub" | "scalar" | "complex" | "2-vector" | "3-color"
    | "rgb-color" | "rgbcolor" | "rgb" | "hsv-color" | "hsvcolor" | "hsv"
    | "xyz-color" | "3-gradient" | "3-normal" | "quaternion"
    | "2d-symmetric-matrix" | "2d-sym-matrix" | "2d-symmetric-tensor" | "2d-sym-tensor"
    | "2d-matrix" | "2d-tensor"
    | "3d-symmetric-matrix" | "3d-sym-matrix" | "3d-symmetric-tensor" | "3d-sym-tensor"
    | "3d-matrix" | "3d-tensor" => "???"
    _ => kind
  }
}

///| Crop metadata while retaining the axis count and kind information
///| compatible with the selected samples. Update sizes, dependent
///| axis metadata and space origin. World coordinate units stay fixed.
pub fn crop_meta(
  h : NrrdHeader,
  start : Array[Int],
  size : Array[Int],
) -> NrrdHeader raise NrrdError {
  validate_header(h)
  validate_crop_params(h, start, size)
  // recompute effective space dim (also validates consistency)
  let sd_opt = effective_space_dim(h)
  // new space origin = origin + Σ start_i · dir_i
  // (effective_space_dim above guarantees origin exists and
  //  directions has h.dimension rows when sd_opt is Some)
  let new_origin : Array[Double]? = match (sd_opt, h.space_origin) {
    (Some(_), Some(orig)) => {
      let o = orig.copy()
      for i = 0; i < h.dimension; i = i + 1 {
        // defensive: safe access even if future code relaxes checks
        let dir_row = if i < h.space_directions.length() {
          h.space_directions[i]
        } else {
          None
        }
        match dir_row {
          Some(dir_vec) => {
            // only offset for non-none directions
            if start[i] != 0 {
              for c = 0; c < o.length(); c = c + 1 {
                o[c] = o[c] + start[i].to_double() * dir_vec[c]
              }
            }
          }
          None => () // none direction: no offset for this axis
        }
      }
      Some(o)
    }
    _ => h.space_origin
  }
  // build output header: labels/kinds/centers/directions unchanged in count
  let new_labels : Array[String]? = match h.labels {
    Some(ls) => Some(ls.copy())
    None => None
  }
  let new_kinds : Array[String]? = match h.kinds {
    Some(ks) =>
      Some(Array::makei(h.dimension, axis => {
        if size[axis] == h.sizes[axis] {
          ks[axis]
        } else {
          shortened_axis_kind(ks[axis], start[axis], size[axis])
        }
      }))
    None => None
  }
  let new_centers : Array[String]? = match h.centers {
    Some(cs) => Some(cs.copy())
    None => None
  }
  let new_dirs : Array[Array[Double]?] = h.space_directions.map(fn(d) {
    match d {
      Some(v) => Some(v.copy())
      None => None
    }
  })
  let new_units : Array[String]? = match h.space_units {
    Some(us) => Some(us.copy())
    None => None
  }
  let new_frame : Array[Array[Double]]? = match h.measurement_frame {
    Some(rows) => Some(rows.map(fn(v) { v.copy() }))
    None => None
  }
  let new_keyvals : Array[(String, String)]? = match h.keyvals {
    Some(kvs) => Some(kvs.copy())
    None => None
  }
  let new_comments : Array[String]? = match h.comments {
    Some(cs) => Some(cs.copy())
    None => None
  }
  NrrdHeader::{ list_filenames: None, data_file_subdim: None,
    block_size: h.block_size,
    centers: new_centers,
    sample_units: h.sample_units,
    measurement_frame: new_frame,
    keyvals: new_keyvals,
    comments: new_comments,
    metadata: crop_standard_metadata(h, start, size),
    dimension: h.dimension,
    sizes: size.copy(),
    type_name: h.type_name,
    encoding: h.encoding,
    endian: h.endian,
    data_file: data_file_after_transform(h),
    space: h.space,
    space_dimension: h.space_dimension,
    space_origin: new_origin,
    space_directions: new_dirs,
    space_units: new_units,
    labels: new_labels,
    kinds: new_kinds,
    content: h.content,
    line_skip: h.line_skip,
    byte_skip: h.byte_skip,
    line_skip_zero_explicit: h.line_skip_zero_explicit,
    byte_skip_zero_explicit: h.byte_skip_zero_explicit,
  }
}

///|
fn check_data_count(h : NrrdHeader, input_count : Int) -> Int raise NrrdError {
  validate_header(h)
  let expected = data_product(h.sizes)
  if input_count != expected {
    raise NrrdError(
      "values count \{input_count} does not match product of sizes \{expected}",
    )
  }
  expected
}

///|
fn check_selection_budget(
  operation : String,
  input_count : Int,
  out_count : Int,
  budget : Int,
) -> Unit raise NrrdError {
  if budget <= 0 {
    raise NrrdError("budget must be positive, got \{budget}")
  }
  if out_count > budget {
    raise NrrdError(
      "refusing to \{operation} to \{out_count} elements; budget is \{budget}",
    )
  }
  if input_count.to_int64() + out_count.to_int64() > budget.to_int64() * 2L {
    raise NrrdError("input(\{input_count}) + output(\{out_count}) exceeds 2x budget")
  }
}

///| Copy one rectangular selection in first-axis-fastest order.
///| A slice selects an extent of one on its fixed axis.
fn[T] select_elements(
  values : Array[T],
  input_sizes : Array[Int],
  start : Array[Int],
  size : Array[Int],
  out_count : Int,
) -> Array[T] {
  let dim = input_sizes.length()
  let stride = Array::make(dim, 1)
  for ax in 1..<dim {
    stride[ax] = stride[ax - 1] * input_sizes[ax - 1]
  }
  Array::makei(out_count, output_index => {
    let mut remaining = output_index
    let mut input_index = 0
    for ax in 0..<dim {
      let coordinate = remaining % size[ax]
      remaining = remaining / size[ax]
      input_index += (start[ax] + coordinate) * stride[ax]
    }
    values[input_index]
  })
}

///|
fn[T] crop_elements(
  h : NrrdHeader,
  values : Array[T],
  start : Array[Int],
  size : Array[Int],
  budget : Int,
) -> (NrrdHeader, Array[T]) raise NrrdError {
  let input_count = check_data_count(h, values.length())
  validate_crop_params(h, start, size)
  ignore(effective_space_dim(h))
  let out_count = data_product(size)
  check_selection_budget("crop", input_count, out_count, budget)
  let header = crop_meta(h, start, size)
  (header, select_elements(values, h.sizes, start, size, out_count))
}

///| Crop a Double-carrier dataset in first-axis-fastest order.
///| Updates sizes and space origin and leaves the input unchanged.
pub fn crop_data(
  d : NrrdData,
  start : Array[Int],
  size : Array[Int],
  budget~ : Int = max_data_elements(),
) -> NrrdData raise NrrdError {
  let (header, values) = crop_elements(d.header, d.values, start, size, budget)
  { header, values }
}

///| Validate slice axis+index against a header without touching values.
fn validate_slice_params(
  h : NrrdHeader,
  axis : Int,
  index : Int,
) -> Unit raise NrrdError {
  let dim = h.dimension
  if dim < 2 {
    raise NrrdError(
      "slice would produce 0-D output (dimension \{dim}); refusing",
    )
  }
  if axis < 0 || axis >= dim {
    raise NrrdError(
      "axis \{axis} out of range [0, \{dim})",
    )
  }
  if index < 0 || index >= h.sizes[axis] {
    raise NrrdError(
      "index \{index} out of range [0, \{h.sizes[axis]}) for axis \{axis}",
    )
  }
}

///| Slice metadata only (no value operation).  Fixes one axis at
///| `index` and removes that array axis from sizes/labels/kinds/
///| space_directions.  space/space_dimension/space_units are world-
///| component fields and are NOT removed.  origin' = origin +
///| index · direction[axis]; a `none` direction does not move origin.
pub fn slice_meta(
  h : NrrdHeader,
  axis : Int,
  index : Int,
) -> NrrdHeader raise NrrdError {
  validate_header(h)
  validate_slice_params(h, axis, index)
  // validate space consistency (raises on partial/inconsistent)
  let sd_opt = effective_space_dim(h)
  // new space origin = origin + index · direction[axis]
  let new_origin : Array[Double]? = match (sd_opt, h.space_origin) {
    (Some(_), Some(orig)) => {
      let dir_row = if axis < h.space_directions.length() {
        h.space_directions[axis]
      } else {
        None
      }
      match dir_row {
        Some(dir_vec) => {
          let o = orig.copy()
          if index != 0 {
            for c = 0; c < o.length(); c = c + 1 {
              o[c] = o[c] + index.to_double() * dir_vec[c]
            }
          }
          Some(o)
        }
        None => Some(orig.copy()) // none direction: no offset
      }
    }
    _ => h.space_origin
  }
  // remove the sliced axis from per-axis fields
  let new_sizes : Array[Int] = []
  for i = 0; i < h.dimension; i = i + 1 {
    if i != axis {
      new_sizes.push(h.sizes[i])
    }
  }
  let new_labels : Array[String]? = match h.labels {
    Some(ls) => {
      let out = Array::make(ls.length() - 1, "")
      let mut k = 0
      for i = 0; i < ls.length(); i = i + 1 {
        if i != axis {
          out[k] = ls[i]
          k = k + 1
        }
      }
      Some(out)
    }
    None => None
  }
  let new_kinds : Array[String]? = match h.kinds {
    Some(ks) => {
      let out = Array::make(ks.length() - 1, "")
      let mut k = 0
      for i = 0; i < ks.length(); i = i + 1 {
        if i != axis {
          out[k] = ks[i]
          k = k + 1
        }
      }
      Some(out)
    }
    None => None
  }
  let new_centers : Array[String]? = match h.centers {
    Some(cs) => {
      let out = Array::make(cs.length() - 1, "")
      let mut k = 0
      for i = 0; i < cs.length(); i = i + 1 {
        if i != axis {
          out[k] = cs[i]
          k = k + 1
        }
      }
      Some(out)
    }
    None => None
  }
  let new_dirs : Array[Array[Double]?] = []
  for i = 0; i < h.space_directions.length(); i = i + 1 {
    if i != axis {
      new_dirs.push(
        match h.space_directions[i] {
          Some(v) => Some(v.copy())
          None => None
        }
      )
    }
  }
  // space / space_dimension / space_units / measurement_frame:
  // world-component, unchanged
  NrrdHeader::{ list_filenames: None, data_file_subdim: None,
    block_size: h.block_size,
    centers: new_centers,
    sample_units: h.sample_units,
    measurement_frame: match h.measurement_frame {
      Some(rows) => Some(rows.map(fn(v) { v.copy() }))
      None => None
    },
    keyvals: match h.keyvals {
      Some(kvs) => Some(kvs.copy())
      None => None
    },
    comments: match h.comments {
      Some(cs) => Some(cs.copy())
      None => None
    },
    metadata: slice_standard_metadata(h, axis),
    dimension: h.dimension - 1,
    sizes: new_sizes,
    type_name: h.type_name,
    encoding: h.encoding,
    endian: h.endian,
    data_file: data_file_after_transform(h),
    space: h.space,
    space_dimension: h.space_dimension,
    space_origin: new_origin,
    space_directions: new_dirs,
    space_units: match h.space_units {
      Some(us) => Some(us.copy())
      None => None
    },
    labels: new_labels,
    kinds: new_kinds,
    content: h.content,
    line_skip: h.line_skip,
    byte_skip: h.byte_skip,
    line_skip_zero_explicit: h.line_skip_zero_explicit,
    byte_skip_zero_explicit: h.byte_skip_zero_explicit,
  }
}

///|
fn[T] slice_elements(
  h : NrrdHeader,
  values : Array[T],
  axis : Int,
  index : Int,
  budget : Int,
) -> (NrrdHeader, Array[T]) raise NrrdError {
  let input_count = check_data_count(h, values.length())
  validate_slice_params(h, axis, index)
  ignore(effective_space_dim(h))
  let out_count = input_count / h.sizes[axis]
  check_selection_budget("slice", input_count, out_count, budget)
  let header = slice_meta(h, axis, index)
  let start = Array::make(h.dimension, 0)
  start[axis] = index
  let size = h.sizes.copy()
  size[axis] = 1
  (header, select_elements(values, h.sizes, start, size, out_count))
}

///| Fix one axis of a Double-carrier dataset and remove that axis.
///| Remaining axes keep their relative order. The input is unchanged.
pub fn slice_data(
  d : NrrdData,
  axis : Int,
  index : Int,
  budget~ : Int = max_data_elements(),
) -> NrrdData raise NrrdError {
  let (header, values) = slice_elements(d.header, d.values, axis, index, budget)
  { header, values }
}
