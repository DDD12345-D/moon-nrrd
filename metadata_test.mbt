///|
fn standard_head(
  shape : String,
  fields : String,
  kind~ : String = "uint8",
) -> @moon-nrrd.NrrdHeader raise @moon-nrrd.NrrdError {
  let dimension = if shape.contains(" ") { 2 } else { 1 }
  @moon-nrrd.parse_header(
    "NRRD0005\ntype: \{kind}\ndimension: \{dimension}\nsizes: \{shape}\nencoding: raw\nendian: little\n\{fields}",
  )
}

///|
fn reread_standard(
  h : @moon-nrrd.NrrdHeader,
) -> @moon-nrrd.NrrdHeader raise @moon-nrrd.NrrdError {
  @moon-nrrd.parse_header(@moon-nrrd.format_header(h))
}

///|
test "nine standard metadata fields round-trip by meaning" {
  let original = standard_head(
    "4 3", "Min: -INF\nmax: +inf\nOldMin: -1.25\nold max: 5.5\nspacings: 2 -3\nthicknesses: 0 NAN\naxismins: 10 nan\naxis maxs: 16 -14\nunits: \"mm per sample\" \"arbitrary \\\"unit\\\"\"\n",
  )
  for h in [original, reread_standard(original)] {
    let m = h.metadata.unwrap()
    assert_true(m.min.unwrap().is_neg_inf())
    assert_true(m.max.unwrap().is_pos_inf())
    assert_eq(m.old_min, Some(-1.25))
    assert_eq(m.old_max, Some(5.5))
    assert_eq(m.spacings, Some([Some(2.0), Some(-3.0)]))
    assert_eq(m.thicknesses, Some([Some(0.0), None]))
    assert_eq(m.axis_mins, Some([Some(10.0), None]))
    assert_eq(m.axis_maxs, Some([Some(16.0), Some(-14.0)]))
    assert_eq(m.units, Some(["mm per sample", "arbitrary \"unit\""]))
  }
  let escaped = standard_head("2", "units: \"a\\b\"\n")
  assert_eq(reread_standard(escaped).metadata.unwrap().units, Some(["a\\b"]))
}

///|
test "missing fields, unknown scalar extrema and explicitly unknown axes stay distinct" {
  let missing = standard_head("4 3", "")
  assert_true(
    missing.metadata is None && reread_standard(missing).metadata is None,
  )
  let scalar = standard_head(
    "4 3", "min: NaN\nmax: nan\nold min: -NaN\nold max: nan\n",
  )
  let output = @moon-nrrd.format_header(scalar)
  assert_true(scalar.metadata is None)
  assert_true(!output.contains("min:") && !output.contains("max:"))
  let unknown = standard_head("4 3", "spacings: nan nan\nunits: \"\" \"\"\n")
  let result = reread_standard(unknown).metadata.unwrap()
  assert_eq(result.spacings, Some([None, None]))
  assert_eq(result.units, Some(["", ""]))
  assert_true(result.axis_mins is None && result.thicknesses is None)
}

///|
test "standard metadata validates aliases, cardinality and numeric domains" {
  for
    fields in [
      "old min: 0\noldmin: 1\n", "axismins: 0 1\nAxis Mins: 2 3\n", "axismaxs: 0 1\nAXIS MAXS: 2 3\n",
      "min: 1 extra\n", "max: not-a-number\n", "old min: inf\n", "oldmax: -inf\n",
      "spacings: 2\n", "spacings: 0 1\n", "spacings: inf 1\n", "spacings: 2 OOPS\n",
      "thicknesses: 1 2 3\n", "thicknesses: -1 1\n", "thicknesses: 1 inf\n", "axis mins: inf 2\n",
      "axis maxs: 3 -inf\n", "axis maxs: 5\n", "units: \"mm\"\n", "units: mm \"s\"\n",
      "units: \"mm\"\"s\"\n", "units: \"mm\" \"s\n",
    ] {
    let result = Ok(standard_head("4 3", fields)) catch { error => Err(error) }
    assert_true(result is Err(_), msg=fields)
  }
  let base = standard_head("4 3", "")
  let wrong = {
    ..@moon-nrrd.NrrdMetadata::empty(),
    spacings: Some([None, Some(0.0)]),
  }
  let direct = { ..base, metadata: Some(wrong), }
  let result = Ok(@moon-nrrd.format_header(direct)) catch {
    error => Err(error)
  }
  assert_true(result is Err(_))
}

///|
test "direction conflicts are per-axis, while thickness and world units coexist" {
  let orientation = "space dimension: 2\nspace origin: (10,20)\nspace directions: (2,0) none\nspace units: \"world-x\" \"world-y\"\n"
  let valid = standard_head(
    "2 3",
    orientation +
    "spacings: nan 2\nthicknesses: 0 0.5\naxis mins: nan 100\naxis maxs: nan 106\nunits: \"\" \"ms\"\ncenters: node cell\n",
  )
  check_mixed_axis_metadata(reread_standard(valid))
  let result = @moon-nrrd.slice_meta(valid, 0, 1)
  assert_eq(result.sizes, [3])
  assert_eq(result.space_origin, Some([12.0, 20.0]))
  assert_eq(result.space_units, Some(["world-x", "world-y"]))
  let m = result.metadata.unwrap()
  assert_eq(m.spacings, Some([Some(2.0)]))
  assert_eq(m.thicknesses, Some([Some(0.5)]))
  assert_eq(m.units, Some(["ms"]))
  assert_eq(m.axis_mins, Some([Some(100.0)]))
  assert_eq(m.axis_maxs, Some([Some(106.0)]))
  for
    bad in [
      "spacings: 1 nan\n", "axis mins: 0 nan\n", "axis maxs: 10 nan\n", "units: \"mm\" \"\"\n",
    ] {
    let checked = Ok(standard_head("2 3", orientation + bad)) catch {
      error => Err(error)
    }
    assert_true(
      checked is Err(@moon-nrrd.NrrdError(message)) &&
      message.contains("axis 0"),
    )
  }
}

///|
fn check_mixed_axis_metadata(h : @moon-nrrd.NrrdHeader) -> Unit raise {
  let m = h.metadata.unwrap()
  assert_eq(m.spacings, Some([None, Some(2.0)]))
  assert_eq(m.thicknesses, Some([Some(0.0), Some(0.5)]))
  assert_eq(m.units, Some(["", "ms"]))
  assert_eq(h.space_units, Some(["world-x", "world-y"]))
}

///|
test "crop of an extrema-bearing array clears current extrema and retains source quantization" {
  let header = standard_head(
    "4", "min: 0\nmax: 255\nold min: -1.5\nold max: 12.5\n",
  )
  let source = @moon-nrrd.NrrdData::{ header, values: [0.0, 4.0, 8.0, 255.0], }
  let original = reread_standard(header).metadata.unwrap()
  assert_eq(original.min, Some(0.0))
  assert_eq(original.max, Some(255.0))
  let result = @moon-nrrd.crop_data(source, [1], [2])
  let file = @moon-nrrd.assemble_attached(result.header, result.values)
  let (head, bytes) = @moon-nrrd.split_header_body(file)
  let parsed = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(head))
  assert_eq(@moon-nrrd.decode_data(bytes, parsed), [4.0, 8.0])
  for h in [parsed, @moon-nrrd.crop_meta(header, [1], [2])] {
    let m = h.metadata.unwrap()
    assert_true(m.min is None && m.max is None)
    assert_eq(m.old_min, Some(-1.5))
    assert_eq(m.old_max, Some(12.5))
  }
}

///|
test "crop derives node and cell bounds and slice follows the remaining axis" {
  let source = standard_head(
    "4 3", "centers: node cell\nspacings: 2 10\nthicknesses: 0.5 3\naxis mins: 10 100\naxis maxs: 16 130\nunits: \"mm\" \"s\"\n",
  )
  let data = @moon-nrrd.NrrdData::{
    header: source,
    values: Array::makei(12, i => i.to_double()),
  }
  let result = @moon-nrrd.crop_data(data, [1, 1], [2, 1])
  let out = reread_standard(result.header)
  let m = out.metadata.unwrap()
  assert_eq(result.values, [5.0, 6.0])
  assert_eq(out.sizes, [2, 1])
  assert_eq(m.axis_mins, Some([Some(12.0), Some(110.0)]))
  assert_eq(m.axis_maxs, Some([Some(14.0), Some(120.0)]))
  assert_eq(m.spacings, Some([Some(2.0), Some(10.0)]))
  assert_eq(m.thicknesses, Some([Some(0.5), Some(3.0)]))
  assert_eq(m.units, Some(["mm", "s"]))
  let sliced = @moon-nrrd.slice_data(result, 0, 1)
  let out = reread_standard(sliced.header)
  let m = out.metadata.unwrap()
  assert_eq(sliced.values, [6.0])
  assert_eq(out.sizes, [1])
  assert_eq(out.centers, Some(["cell"]))
  assert_eq(m.spacings, Some([Some(10.0)]))
  assert_eq(m.thicknesses, Some([Some(3.0)]))
  assert_eq(m.axis_mins, Some([Some(110.0)]))
  assert_eq(m.axis_maxs, Some([Some(120.0)]))
  assert_eq(m.units, Some(["s"]))
  assert_eq(source.metadata.unwrap().axis_mins, Some([Some(10.0), Some(100.0)]))
}

///|
test "endpoint shifts handle singletons, unknown bounds, and reversed axes" {
  let node = standard_head("4", "centers: node\naxis mins: 10\naxis maxs: 16\n")
  let single = @moon-nrrd.crop_meta(node, [2], [1]).metadata.unwrap()
  assert_eq(single.axis_mins, Some([Some(14.0)]))
  assert_eq(single.axis_maxs, Some([Some(14.0)]))
  let one = standard_head("1", "centers: node\naxis mins: 5\naxis maxs: 5\n")
  let single = @moon-nrrd.crop_meta(one, [0], [1]).metadata.unwrap()
  assert_eq(single.axis_mins, Some([Some(5.0)]))
  assert_eq(single.axis_maxs, Some([Some(5.0)]))

  let cell = standard_head("4", "centers: cell\naxis mins: 30\naxis maxs: 22\n")
  let reverse = @moon-nrrd.crop_meta(cell, [1], [2]).metadata.unwrap()
  assert_eq(reverse.axis_mins, Some([Some(28.0)]))
  assert_eq(reverse.axis_maxs, Some([Some(24.0)]))
  let no_center = standard_head("4", "axis mins: 10\naxis maxs: 16\n")
  let unknown = @moon-nrrd.crop_meta(no_center, [1], [3]).metadata.unwrap()
  assert_eq(unknown.axis_mins, Some([None]))
  assert_eq(unknown.axis_maxs, Some([Some(16.0)]))

  let one_side = standard_head("4", "axis maxs: 16\nspacings: 2\n")
  let shifted = @moon-nrrd.crop_meta(one_side, [1], [1]).metadata.unwrap()
  assert_true(shifted.axis_mins is None)
  assert_eq(shifted.axis_maxs, Some([Some(12.0)]))
  let one_side = standard_head(
    "4", "centers: node\naxis mins: 10\naxis maxs: nan\nspacings: 2\n",
  )
  let shifted = @moon-nrrd.crop_meta(one_side, [1], [2]).metadata.unwrap()
  assert_eq(shifted.axis_mins, Some([Some(12.0)]))
  assert_eq(shifted.axis_maxs, Some([None]))

  let wide = standard_head(
    "3", "centers: node\naxis mins: -1e308\naxis maxs: 1e308\n",
  )
  let center = @moon-nrrd.crop_meta(wide, [1], [1]).metadata.unwrap()
  assert_eq(center.axis_mins, Some([Some(0.0)]))
  assert_eq(center.axis_maxs, Some([Some(0.0)]))
}

///|
test "all typed crop and slice entry points apply the same standard metadata policy" {
  let fields = "min: 0\nmax: 255\nold min: -1\nold max: 1\ncenters: node cell\nspacings: 2 10\nthicknesses: 0.5 3\naxis mins: 10 100\naxis maxs: 16 130\nunits: \"mm\" \"s\"\n"
  let signed = standard_head("4 3", fields, kind="int64")
  let unsigned = standard_head("4 3", fields, kind="uint64")
  let block = standard_head("4 3", fields + "block size: 2\n", kind="block")
  let signed_values = Array::make(12, 9007199254740993L)
  let unsigned_values = Array::make(12, 18446744073709551615UL)
  let block_values = Array::make(12, b"\x00\xff")
  let (a, av) = @moon-nrrd.crop_int64(signed, signed_values, [1, 1], [2, 1])
  let (b, bv) = @moon-nrrd.crop_uint64(unsigned, unsigned_values, [1, 1], [2, 1])
  let (c, cv) = @moon-nrrd.crop_block(block, block_values, [1, 1], [2, 1])
  assert_eq(av, [9007199254740993L, 9007199254740993L])
  assert_eq(bv, [18446744073709551615UL, 18446744073709551615UL])
  assert_eq(cv, [b"\x00\xff", b"\x00\xff"])
  let (aslice, _) = @moon-nrrd.slice_int64(a, av, 0, 1)
  let (bslice, _) = @moon-nrrd.slice_uint64(b, bv, 0, 1)
  let (cslice, _) = @moon-nrrd.slice_block(c, cv, 0, 1)
  for cropped in [a, b, c] {
    let m = cropped.metadata.unwrap()
    assert_true(m.min is None && m.max is None)
    assert_eq(m.old_min, Some(-1.0))
    assert_eq(m.old_max, Some(1.0))
    assert_eq(m.axis_mins, Some([Some(12.0), Some(110.0)]))
  }
  for sliced in [aslice, bslice, cslice] {
    let m = sliced.metadata.unwrap()
    assert_true(m.min is None && m.max is None)
    assert_eq(m.spacings, Some([Some(10.0)]))
    assert_eq(m.units, Some(["s"]))
    assert_eq(m.axis_maxs, Some([Some(120.0)]))
  }
}

///|
test "node crop formats the same coordinate for both ends of a single point" {
  let node = standard_head("4", "centers: node\naxis mins: 0\naxis maxs: 1\n")
  let output = @moon-nrrd.format_header(@moon-nrrd.crop_meta(node, [1], [1]))
  inspect(
    output
    .split("\n")
    .filter(line => line.has_prefix("axis m"))
    .collect()
    .map(line => line.to_owned())
    .join(", "),
    content="axis mins: 0.3333333333333333, axis maxs: 0.3333333333333333",
  )
}

///|
test "node crop retains the zero crossing on ascending and descending axes" {
  let ascending = standard_head(
    "4", "centers: node\naxis mins: -1e20\naxis maxs: 2e20\n",
  )
  let descending = standard_head(
    "4", "centers: node\naxis mins: 2e20\naxis maxs: -1e20\n",
  )
  for item in [(ascending, 1), (descending, 2)] {
    let (header, index) = item
    let output = @moon-nrrd.format_header(
      @moon-nrrd.crop_meta(header, [index], [1]),
    )
    inspect(
      output
      .split("\n")
      .filter(line => line.has_prefix("axis m"))
      .collect()
      .map(line => line.to_owned())
      .join(", "),
      content="axis mins: 0.0, axis maxs: 0.0",
    )
  }
}

///|
test "NRRD floating-point special values work in header fields" {
  let header = standard_head(
    "4", "spacings: NaN(payload)\naxis mins: PrefixNAN-INF\nmin: prefix-INF\nmax: +INFINITY\n",
  )
  let m = header.metadata.unwrap()
  assert_eq(m.spacings, Some([None]))
  assert_eq(m.axis_mins, Some([None]))
  assert_eq(m.min, Some(@double.neg_infinity))
  assert_eq(m.max, Some(@double.infinity))
  let reread = @moon-nrrd.parse_header(@moon-nrrd.format_header(header))
  assert_eq(reread.metadata.unwrap().spacings, Some([None]))
  let invalid = Ok(standard_head("4", "spacings: prefix-INF\n")) catch {
    error => Err(error)
  }
  assert_true(invalid is Err(_))
}
