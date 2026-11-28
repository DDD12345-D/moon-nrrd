///|
fn write_metadata_example(
  directory : String,
  name : String,
  data : @nrrd.NrrdData,
) -> Unit raise {
  @fs.write_bytes_to_file(
    "\{directory}/\{name}.nrrd",
    @nrrd.assemble_attached(data.header, data.values),
  )
}

///|
fn generate_standard_metadata(directory : String) -> Unit raise {
  let base = "NRRD0005\ntype: uint8\nencoding: raw\n"
  let extrema = @nrrd.parse_header(
    base +
    "dimension: 1\nsizes: 4\nmin: 0\nmax: 255\nold min: -1.5\nold max: 12.5\n",
  )
  let values = [0.0, 4.0, 8.0, 255.0]
  let data = @nrrd.NrrdData::{ header: extrema, values, }
  write_metadata_example(directory, "metadata-extrema-source", data)
  write_metadata_example(
    directory,
    "metadata-extrema-crop",
    @nrrd.crop_data(data, [1], [2]),
  )

  let plain = @nrrd.parse_header(base + "dimension: 1\nsizes: 4\n")
  let packed = @nrrd.assemble_attached(plain, values)
  let (header_bytes, body) = @nrrd.split_header_body(packed)
  let plain = @nrrd.parse_header(@nrrd.bytes_to_ascii(header_bytes))
  write_metadata_example(directory, "metadata-absent-roundtrip", {
    header: plain,
    values: @nrrd.read_data(body, plain),
  })

  let axis_data = @nrrd.NrrdData::{
    header: @nrrd.parse_header(
      base +
      "dimension: 2\nsizes: 4 3\ncenters: node cell\nspacings: 2 10\nthicknesses: 0.5 3\naxis mins: 10 100\naxis maxs: 16 130\nunits: \"mm\" \"s\"\n",
    ),
    values: Array::makei(12, i => i.to_double()),
  }
  write_metadata_example(directory, "metadata-axes-source", axis_data)
  let cropped = @nrrd.crop_data(axis_data, [1, 1], [2, 1])
  write_metadata_example(directory, "metadata-axes-crop", cropped)
  write_metadata_example(
    directory,
    "metadata-axes-slice",
    @nrrd.slice_data(cropped, 0, 1),
  )

  let mixed = @nrrd.NrrdData::{
    header: @nrrd.parse_header(
      base +
      "dimension: 2\nsizes: 2 3\nspace dimension: 2\nspace origin: (10,20)\nspace directions: (2,0) none\nspace units: \"world-x\" \"world-y\"\nspacings: nan 2\nthicknesses: 0 0.5\naxis mins: nan 100\naxis maxs: nan 106\nunits: \"\" \"ms\"\ncenters: node cell\n",
    ),
    values: Array::makei(6, i => i.to_double()),
  }
  write_metadata_example(directory, "metadata-mixed-source", mixed)
  write_metadata_example(
    directory,
    "metadata-mixed-slice",
    @nrrd.slice_data(mixed, 0, 1),
  )
  println("Standard metadata fixtures written")
}
