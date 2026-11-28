///|
fn generate_hex(directory : String) -> Unit raise {
  let integer = @nrrd.parse_header(
    "NRRD0005\ntype: uint64\ndimension: 1\nsizes: 1\nencoding: hex\nendian: big\nspace dimension: 1\nmeasurement frame: (1)\n",
  )
  @fs.write_bytes_to_file(
    "\{directory}/hex-u64-big.nrrd",
    @nrrd.assemble_attached_payload(
      integer,
      @nrrd.encode_uint64([9007199254740993UL], integer),
    ),
  )

  let detached = @nrrd.parse_header(
    "NRRD0005\ntype: uint8\ndimension: 1\nsizes: 36\nencoding: hex\nspace dimension: 1\nmeasurement frame: (1)\ndata file: hex-wrapped.hex\n",
  )
  let (head, data) = @nrrd.assemble_detached(
    detached,
    Array::makei(36, i => i.to_double()),
  )
  @fs.write_bytes_to_file("\{directory}/hex-wrapped.nhdr", head)
  @fs.write_bytes_to_file("\{directory}/hex-wrapped.hex", data)

  let list = @nrrd.parse_header(
    "NRRD0005\ntype: block\nblock size: 3\ndimension: 2\nsizes: 1 2\nencoding: hex\nendian: little\nline skip: 1\nbyte skip: 2\ndata file: LIST\nhex-block0.hex\nhex-block1.hex\n",
  )
  write_example(
    directory,
    "hex-block-list.nhdr",
    list,
    @nrrd.encode_block([b"\x00\x7f\xff", b"\x10\x20\x30"], list),
  )
  let mixed = {
    ..list,
    list_filenames: Some(["hex-mixed0.hex", "hex-mixed1.hex"]),
  }
  @fs.write_bytes_to_file(
    "\{directory}/hex-mixed-list.nhdr",
    @nrrd.ascii_to_bytes(@nrrd.format_header(mixed)),
  )
  @fs.write_bytes_to_file("\{directory}/hex-mixed0.hex", b"alpha\r\n--00 7fFf")
  @fs.write_bytes_to_file(
    "\{directory}/hex-mixed1.hex",
    b"beta\n++1\t0 2\n03 0",
  )

  let sequence = @nrrd.parse_header(
    "NRRD0005\ntype: int16\ndimension: 1\nsizes: 2\nencoding: hex\nendian: little\ndata file: hex-sequence-%02d.hex 4 2 -2 1\n",
  )
  write_example(
    directory,
    "hex-sequence.nhdr",
    sequence,
    @nrrd.encode_data([4660.0, -2.0], sequence),
  )
}
