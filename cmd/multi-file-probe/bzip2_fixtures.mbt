///|
fn generate_bzip2(directory : String) -> Unit raise {
  let integer = @nrrd.parse_header(
    "NRRD0005\ntype: uint64\ndimension: 1\nsizes: 1\nencoding: bzip2\nendian: big\nspace dimension: 1\nmeasurement frame: (1)\n",
  )
  @fs.write_bytes_to_file(
    "\{directory}/bzip2-u64-big.nrrd",
    @nrrd.assemble_attached_payload(
      integer,
      @nrrd.encode_uint64([9007199254740993UL], integer),
    ),
  )

  let blocks = @nrrd.parse_header(
    "NRRD0005\ntype: block\nblock size: 3\ndimension: 2\nsizes: 1 2\nencoding: bzip2\nendian: little\nline skip: 1\nbyte skip: 2\ndata file: LIST\nbzip2-block0.raw.bz2\nbzip2-block1.raw.bz2\n",
  )
  let values = [b"\x00\x7f\xff", b"\x10\x20\x30"]
  let (head, shards) = @nrrd.assemble_multi_file(
    blocks,
    @nrrd.encode_block(values, blocks),
  )
  @fs.write_bytes_to_file("\{directory}/bzip2-block-list.nhdr", head)
  let lines = [b"alpha\r\n", b"a longer second line\n"]
  for i in 0..<shards.length() {
    let (name, encoded) = shards[i]
    // The writer supplied one LF. Replace that physical line with distinct text.
    let body = lines[i] + encoded[1:].to_owned()
    @fs.write_bytes_to_file("\{directory}/\{name}", body)
  }

  let detached = @nrrd.parse_header(
    "NRRD0005\ntype: int16\ndimension: 1\nsizes: 2\nencoding: bzip2\nendian: little\nline skip: 1\nbyte skip: 3\ndata file: bzip2-detached.raw.bz2\n",
  )
  let samples = [4660.0, -2.0]
  let (head, body) = @nrrd.assemble_detached(detached, samples)
  @fs.write_bytes_to_file("\{directory}/bzip2-detached.nhdr", head)
  @fs.write_bytes_to_file("\{directory}/bzip2-detached.raw.bz2", body)

  let sequence = {
    ..detached,
    data_file: Some("bzip2-sequence-%02d.raw.bz2 4 2 -2 1"),
  }
  write_example(
    directory,
    "bzip2-sequence.nhdr",
    sequence,
    @nrrd.encode_data(samples, sequence),
  )

  let bulk = @nrrd.parse_header(
    "NRRD0005\ntype: uint8\ndimension: 1\nsizes: 210123\nencoding: bzip2\n",
  )
  let data = Array::makei(210123, i => (i / 4 % 251).to_double())
  @fs.write_bytes_to_file(
    "\{directory}/bzip2-multiblock.nrrd",
    @nrrd.assemble_attached(bulk, data),
  )
}
