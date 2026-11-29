///|
fn typed_fixture_header(
  kind : String,
  encoding : String,
) -> @moon-nrrd.NrrdHeader raise @moon-nrrd.NrrdError {
  let endian = if encoding == "raw" { "endian: big\n" } else { "" }
  let width = if kind == "block" { "block size: 3\n" } else { "" }
  @moon-nrrd.parse_header(
    "NRRD0005\ntype: \{kind}\ndimension: 2\nsizes: 3 3\nencoding: \{encoding}\n\{endian}\{width}space dimension: 2\nspace origin: (10,20)\nspace directions: (2,1) (-1,3)\nspace units: \"mm\" \"mm\"\nlabels: \"a\" \"b\"\nkinds: domain space\ncenters: node cell\nsample units: gray\nmeasurement frame: (1,0) (0,1)\n",
  )
}

///|
fn typed_fixture_body(
  file : Bytes,
) -> (@moon-nrrd.NrrdHeader, Bytes) raise @moon-nrrd.NrrdError {
  let (header, pixels) = @moon-nrrd.split_header_body(file)
  (@moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(header)), pixels)
}

///|
fn check_typed_crop_meta(crop : @moon-nrrd.NrrdHeader) -> Unit raise {
  assert_eq(crop.dimension, 2)
  assert_eq(crop.sizes, [2, 2])
  assert_eq(crop.space_origin, Some([11.0, 24.0]))
  assert_eq(crop.space_directions, [Some([2.0, 1.0]), Some([-1.0, 3.0])])
  assert_eq(crop.labels, Some(["a", "b"]))
  assert_eq(crop.kinds, Some(["domain", "space"]))
  assert_eq(crop.centers, Some(["node", "cell"]))
  assert_eq(crop.space_units, Some(["mm", "mm"]))
  assert_eq(crop.sample_units, Some("gray"))
  assert_eq(crop.measurement_frame, Some([[1.0, 0.0], [0.0, 1.0]]))
}

///|
fn check_typed_slice_meta(
  slice : @moon-nrrd.NrrdHeader,
  origin : Array[Double],
) -> Unit raise {
  assert_eq(slice.dimension, 1)
  assert_eq(slice.sizes, [3])
  assert_eq(slice.space_origin, Some(origin))
  assert_eq(slice.space_directions, [Some([-1.0, 3.0])])
  assert_eq(slice.labels, Some(["b"]))
  assert_eq(slice.kinds, Some(["space"]))
  assert_eq(slice.centers, Some(["cell"]))
  assert_eq(slice.space_units, Some(["mm", "mm"]))
  assert_eq(slice.sample_units, Some("gray"))
  assert_eq(slice.measurement_frame, Some([[1.0, 0.0], [0.0, 1.0]]))
}

///|
test "int64 crop and first-axis slice preserve adjacent large values and signed extrema" {
  let lo = -9223372036854775807L - 1L
  let hi = 9223372036854775807L
  let a = 9007199254740992L
  let b = 9007199254740993L
  let input = [0L, 1L, 2L, 3L, a, b, 6L, lo, hi]
  for encoding in ["raw", "ascii"] {
    let hdr = typed_fixture_header("int64", encoding)
    let file = @moon-nrrd.assemble_attached_payload(
      hdr,
      @moon-nrrd.encode_int64(input, hdr),
    )
    let (read, payload) = typed_fixture_body(file)
    let values = @moon-nrrd.read_int64(payload, read)
    let (crop, selected) = @moon-nrrd.crop_int64(read, values, [1, 1], [2, 2])
    assert_eq(selected, [a, b, lo, hi])
    check_typed_crop_meta(crop)
    let det = { ..crop, data_file: Some("crop.dat"), }
    let (head, body) = @moon-nrrd.assemble_detached_payload(
      det,
      @moon-nrrd.encode_int64(selected, det),
    )
    let (read_crop, _) = typed_fixture_body(head)
    assert_eq(read_crop.data_file, Some("crop.dat"))
    assert_eq(@moon-nrrd.read_int64(body, read_crop), [a, b, lo, hi])
    check_typed_crop_meta(read_crop)

    let (sliced, selected) = @moon-nrrd.slice_int64(read, values, 0, 1)
    assert_eq(selected, [1L, a, lo])
    check_typed_slice_meta(sliced, [12.0, 21.0])
    let file = @moon-nrrd.assemble_attached_payload(
      sliced,
      @moon-nrrd.encode_int64(selected, sliced),
    )
    let (read_slice, body) = typed_fixture_body(file)
    assert_eq(@moon-nrrd.read_int64(body, read_slice), [1L, a, lo])
    check_typed_slice_meta(read_slice, [12.0, 21.0])
    assert_eq(values, input)
    assert_eq(read.space_origin, Some([10.0, 20.0]))
  }
}

///|
test "uint64 crop and first-axis slice preserve large adjacent values and unsigned maximum" {
  let a = 9007199254740992UL
  let b = 9007199254740993UL
  let hi = 18446744073709551615UL
  let input = [7UL, 9UL, 10UL, 11UL, a, b, 12UL, 0UL, hi]
  for encoding in ["raw", "ascii"] {
    let hdr = typed_fixture_header("uint64", encoding)
    let file = @moon-nrrd.assemble_attached_payload(
      hdr,
      @moon-nrrd.encode_uint64(input, hdr),
    )
    let (read, body) = typed_fixture_body(file)
    let values = @moon-nrrd.read_uint64(body, read)
    let (crop, selected) = @moon-nrrd.crop_uint64(read, values, [1, 1], [2, 2])
    assert_eq(selected, [a, b, 0UL, hi])
    check_typed_crop_meta(crop)
    let file = @moon-nrrd.assemble_attached_payload(
      crop,
      @moon-nrrd.encode_uint64(selected, crop),
    )
    let (read_crop, body) = typed_fixture_body(file)
    assert_eq(@moon-nrrd.read_uint64(body, read_crop), [a, b, 0UL, hi])
    check_typed_crop_meta(read_crop)

    let (slice, selected) = @moon-nrrd.slice_uint64(read, values, 0, 2)
    assert_eq(selected, [10UL, b, hi])
    check_typed_slice_meta(slice, [14.0, 22.0])
    let file = @moon-nrrd.assemble_attached_payload(
      slice,
      @moon-nrrd.encode_uint64(selected, slice),
    )
    let (read_slice, body) = typed_fixture_body(file)
    assert_eq(@moon-nrrd.read_uint64(body, read_slice), [10UL, b, hi])
    check_typed_slice_meta(read_slice, [14.0, 22.0])
    assert_eq(values, input)
  }
}

///|
test "block crop and slice across LIST shards preserve block boundaries and physical layout" {
  let attached = typed_fixture_header("block", "raw")
  let header = {
    ..attached,
    data_file: Some("LIST"),
    list_filenames: Some(["r0.raw", "r1.raw", "r2.raw"]),
    line_skip: 1,
    byte_skip: -1,
    line_skip_zero_explicit: false,
    byte_skip_zero_explicit: false,
  }
  let input = [
    b"\x00\x00\xff", b"\x01\x81\xfe", b"\x02\x82\xfd", b"\x03\x83\xfc", b"\x04\x84\xfb",
    b"\x05\x85\xfa", b"\x06\x86\xf9", b"\x07\x87\xf8", b"\x08\x88\xf7",
  ]
  let (head, shards) = @moon-nrrd.assemble_multi_file(
    header,
    @moon-nrrd.encode_block(input, header),
  )
  let (listed, _) = typed_fixture_body(head)
  let packed = @moon-nrrd.read_multi_file_data(
    shards.map(item => item.1),
    listed,
  )
  let values = @moon-nrrd.decode_block(packed, listed)
  assert_eq(values, input)
  let (crop, selected) = @moon-nrrd.crop_block(listed, values, [1, 1], [2, 2])
  assert_eq(selected, [
    b"\x04\x84\xfb", b"\x05\x85\xfa", b"\x07\x87\xf8", b"\x08\x88\xf7",
  ])
  assert_true(
    crop.data_file is None &&
    crop.list_filenames is None &&
    crop.data_file_subdim is None,
  )
  assert_eq(crop.block_size, Some(3))
  check_typed_crop_meta(crop)
  let file = @moon-nrrd.assemble_attached_blocks(crop, selected)
  let (crop_read, body) = typed_fixture_body(file)
  assert_eq(body, b"\n\x04\x84\xfb\x05\x85\xfa\x07\x87\xf8\x08\x88\xf7")
  assert_eq(crop_read.block_size, Some(3))
  assert_eq(@moon-nrrd.decode_block(body, crop_read), selected)
  check_typed_crop_meta(crop_read)

  let (slice, selected) = @moon-nrrd.slice_block(listed, values, 0, 1)
  assert_eq(selected, [b"\x01\x81\xfe", b"\x04\x84\xfb", b"\x07\x87\xf8"])
  assert_true(slice.data_file is None && slice.list_filenames is None)
  check_typed_slice_meta(slice, [12.0, 21.0])
  let file = @moon-nrrd.assemble_attached_blocks(slice, selected)
  let (slice_read, body) = typed_fixture_body(file)
  assert_eq(body, b"\n\x01\x81\xfe\x04\x84\xfb\x07\x87\xf8")
  assert_eq(slice_read.block_size, Some(3))
  assert_eq(@moon-nrrd.decode_block(body, slice_read), selected)
  check_typed_slice_meta(slice_read, [12.0, 21.0])
  assert_eq(values, input)
}

///|
test "typed selections reject invalid carriers, bounds, budgets and zero-dimensional outputs" {
  let signed = typed_fixture_header("int64", "raw")
  let unsigned = typed_fixture_header("uint64", "raw")
  let values = Array::make(9, 42L)
  let bad_kind = Ok(@moon-nrrd.crop_int64(unsigned, values, [0, 0], [1, 1])) catch {
    error => Err(error)
  }
  let bad_count = Ok(@moon-nrrd.crop_int64(signed, [42L], [0, 0], [1, 1])) catch {
    error => Err(error)
  }
  let bad_range = Ok(
    @moon-nrrd.crop_int64(signed, values, [2147483647, 0], [2, 1]),
  ) catch {
    error => Err(error)
  }
  let budget = Ok(
    @moon-nrrd.crop_int64(signed, values, [1, 1], [2, 2], budget=3),
  ) catch {
    error => Err(error)
  }
  let coexist = Ok(
    @moon-nrrd.crop_int64(signed, values, [1, 1], [1, 1], budget=4),
  ) catch {
    error => Err(error)
  }
  let incomplete = { ..signed, space_origin: None, }
  let bad_space = Ok(@moon-nrrd.crop_int64(incomplete, values, [0, 0], [1, 1])) catch {
    error => Err(error)
  }
  assert_true(bad_kind is Err(_) && bad_count is Err(_) && bad_range is Err(_))
  assert_true(budget is Err(_) && coexist is Err(_) && bad_space is Err(_))

  let values = Array::make(9, 42UL)
  let bad_axis = Ok(@moon-nrrd.slice_uint64(unsigned, values, 2, 0)) catch {
    error => Err(error)
  }
  let bad_index = Ok(@moon-nrrd.slice_uint64(unsigned, values, 0, 3)) catch {
    error => Err(error)
  }
  let (slice, selected) = @moon-nrrd.slice_uint64(unsigned, values, 0, 1)
  let scalar = Ok(@moon-nrrd.slice_uint64(slice, selected, 0, 0)) catch {
    error => Err(error)
  }
  assert_true(bad_axis is Err(_) && bad_index is Err(_) && scalar is Err(_))

  let block = typed_fixture_header("block", "raw")
  let values = Array::make(9, b"\x02\x04\x06")
  values[0] = b"\x00"
  let wrong_width = Ok(@moon-nrrd.slice_block(block, values, 0, 1)) catch {
    error => Err(error)
  }
  assert_true(
    wrong_width is Err(@moon-nrrd.NrrdError(message)) &&
    message.contains("block element 0"),
  )
}
