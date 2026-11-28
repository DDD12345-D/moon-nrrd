///|
fn crop_probe_header(
  kind : String,
  encoding : String,
  extra~ : String = "",
) -> @nrrd.NrrdHeader raise @nrrd.NrrdError {
  let endian = if encoding != "raw" {
    ""
  } else if kind == "block" {
    "endian: little\nblock size: 3\n"
  } else {
    "endian: big\n"
  }
  @nrrd.parse_header(
    "NRRD0005\ntype: \{kind}\ndimension: 2\nsizes: 3 3\nencoding: \{encoding}\n\{endian}space dimension: 2\nspace origin: (10,20)\nspace directions: (2,1) (-1,3)\nlabels: \"a\" \"b\"\nkinds: domain space\ncenters: node cell\n\{extra}",
  )
}

///|
fn generate_typed_crops(directory : String) -> Unit raise {
  let a = 9007199254740992L
  let b = 9007199254740993L
  let lows = -9223372036854775807L - 1L
  let highs = 9223372036854775807L
  let signed = [0L, 1L, 2L, 3L, a, b, 6L, lows, highs]
  let unsigned = [
    7UL, 9UL, 10UL, 11UL, 9007199254740992UL, 9007199254740993UL, 12UL, 0UL, 18446744073709551615UL,
  ]
  for encoding in ["raw", "ascii"] {
    let source = crop_probe_header("int64", encoding)
    let data = @nrrd.read_int64(@nrrd.encode_int64(signed, source), source)
    let (crop, cropped) = @nrrd.crop_int64(source, data, [1, 1], [2, 2])
    let (slice, sliced) = @nrrd.slice_int64(source, data, 0, 1)
    @fs.write_bytes_to_file(
      "\{directory}/int64-\{encoding}-crop.nrrd",
      @nrrd.assemble_attached_payload(crop, @nrrd.encode_int64(cropped, crop)),
    )
    @fs.write_bytes_to_file(
      "\{directory}/int64-\{encoding}-slice.nrrd",
      @nrrd.assemble_attached_payload(slice, @nrrd.encode_int64(sliced, slice)),
    )

    let source = crop_probe_header("uint64", encoding)
    let data = @nrrd.read_uint64(@nrrd.encode_uint64(unsigned, source), source)
    let (crop, cropped) = @nrrd.crop_uint64(source, data, [1, 1], [2, 2])
    let (slice, sliced) = @nrrd.slice_uint64(source, data, 0, 2)
    @fs.write_bytes_to_file(
      "\{directory}/uint64-\{encoding}-crop.nrrd",
      @nrrd.assemble_attached_payload(crop, @nrrd.encode_uint64(cropped, crop)),
    )
    @fs.write_bytes_to_file(
      "\{directory}/uint64-\{encoding}-slice.nrrd",
      @nrrd.assemble_attached_payload(slice, @nrrd.encode_uint64(sliced, slice)),
    )
  }

  let source = crop_probe_header(
    "block",
    "raw",
    extra="line skip: 1\nbyte skip: -1\ndata file: LIST\ncrop-row0.raw\ncrop-row1.raw\ncrop-row2.raw\n",
  )
  let blocks = [
    b"\x00\x01\x02", b"\x03\x04\x05", b"\x06\x07\x08", b"\x09\x0a\x0b", b"\x00\x7f\xff",
    b"\x0f\x10\x11", b"\x12\x13\x14", b"\x10\x20\x30", b"\x18\x19\x1a",
  ]
  let name = "block-crop-source.nhdr"
  write_example(directory, name, source, @nrrd.encode_block(blocks, source))
  let head_bytes = @fs.read_file_to_bytes("\{directory}/\{name}")
  let (head, _) = @nrrd.split_header_body(head_bytes)
  let read = @nrrd.parse_header(@nrrd.bytes_to_ascii(head))
  let shards : Array[Bytes] = []
  for name in @nrrd.multi_file_names(read).unwrap() {
    shards.push(@fs.read_file_to_bytes("\{directory}/\{name}"))
  }
  let values = @nrrd.decode_block(
    @nrrd.read_multi_file_data(shards, read),
    read,
  )
  let (crop, selected) = @nrrd.crop_block(read, values, [1, 1], [1, 2])
  @fs.write_bytes_to_file(
    "\{directory}/block-cross-shard-crop.nrrd",
    @nrrd.assemble_attached_blocks(crop, selected),
  )
  println("Typed crop and slice fixtures written")
}
