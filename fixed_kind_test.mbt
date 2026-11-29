///|
fn rgb_crop(channels : Int) -> (@moon-nrrd.NrrdHeader, Array[Double]) raise {
  let text = "NRRD0005\ntype: uint8\ndimension: 2\nsizes: 3 1\nkinds: RGB-color domain\nencoding: ascii"
  let input = @moon-nrrd.NrrdData::{
    header: @moon-nrrd.parse_header(text),
    values: [10.0, 20.0, 30.0],
  }
  let cropped = @moon-nrrd.crop_data(input, [0, 0], [channels, 1])
  let file = @moon-nrrd.assemble_attached(cropped.header, cropped.values)
  let (head, body) = @moon-nrrd.split_header_body(file)
  let reread = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(head))
  (reread, @moon-nrrd.read_data(body, reread))
}

///|
test "cropping all three RGB channels preserves the kind and samples" {
  let (head, values) = rgb_crop(3)
  assert_eq(head.sizes, [3, 1])
  assert_eq(head.kinds, Some(["RGB-color", "domain"]))
  assert_eq(values, [10.0, 20.0, 30.0])
}

///|
test "cropping two RGB channels writes an unknown kind and preserves the domain" {
  let (head, values) = rgb_crop(2)
  assert_eq(head.sizes, [2, 1])
  assert_eq(head.kinds, Some(["???", "domain"]))
  assert_eq(values, [10.0, 20.0])
}

///|
fn header_with_fixed_axis(kind : String, count : Int) -> @moon-nrrd.NrrdHeader raise {
  @moon-nrrd.parse_header(
    "NRRD0005\ntype: uint8\ndimension: 3\nsizes: \{count} 2 2\nkinds: \{kind} complex space\nencoding: ascii",
  )
}

///|
test "fixed axis kinds keep their full length or use a valid replacement" {
  for (kind, length, first, last) in [
    ("stub", 1, "stub", "stub"),
    ("scalar", 1, "scalar", "scalar"),
    ("complex", 2, "???", "???"),
    ("2-vector", 2, "???", "???"),
    ("3-color", 3, "???", "???"),
    ("RGB-color", 3, "???", "???"),
    ("HSV-color", 3, "???", "???"),
    ("XYZ-color", 3, "???", "???"),
    ("4-color", 4, "3-color", "3-color"),
    ("RGBA-color", 4, "RGB-color", "???"),
    ("3-vector", 3, "2-vector", "2-vector"),
    ("3-gradient", 3, "???", "???"),
    ("3-normal", 3, "???", "???"),
    ("4-vector", 4, "3-vector", "3-vector"),
    ("quaternion", 4, "???", "???"),
    ("2D-symmetric-matrix", 3, "???", "???"),
    ("2D-masked-symmetric-matrix", 4, "???", "2D-symmetric-matrix"),
    ("2D-matrix", 4, "???", "???"),
    ("2D-masked-matrix", 5, "???", "2D-matrix"),
    ("3D-symmetric-matrix", 6, "???", "???"),
    ("3D-masked-symmetric-matrix", 7, "???", "3D-symmetric-matrix"),
    ("3D-matrix", 9, "???", "???"),
    ("3D-masked-matrix", 10, "???", "3D-matrix"),
    ("rGb", 3, "???", "???"),
    ("rgbaColor", 4, "RGB-color", "???"),
    ("2D-masked-tensor", 5, "???", "2D-matrix"),
    ("3D-masked-sym-tensor", 7, "???", "3D-symmetric-matrix"),
  ] {
    let h = header_with_fixed_axis(kind, length)
    let full = @moon-nrrd.crop_meta(h, [0, 0, 1], [length, 2, 1])
    assert_eq(full.kinds, Some([kind, "complex", "space"]), msg=kind)
    if length > 1 {
      let left = @moon-nrrd.crop_meta(h, [0, 0, 1], [length - 1, 2, 1])
      let right = @moon-nrrd.crop_meta(h, [1, 0, 1], [length - 1, 2, 1])
      assert_eq(left.kinds, Some([first, "complex", "space"]), msg=kind)
      assert_eq(right.kinds, Some([last, "complex", "space"]), msg=kind)
    }
  }
  let vector = header_with_fixed_axis("4-vector", 4)
  let cropped = @moon-nrrd.crop_meta(vector, [1, 0, 0], [2, 1, 2])
  assert_eq(cropped.kinds, Some(["2-vector", "???", "space"]))
}
