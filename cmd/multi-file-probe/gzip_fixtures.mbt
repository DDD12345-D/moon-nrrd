///|
fn generate_gzip(directory : String) -> Unit raise {
  let integer = @nrrd.parse_header(
    "NRRD0005\ntype: uint64\ndimension: 1\nsizes: 1\nencoding: gzip\nendian: big\nspace dimension: 1\nmeasurement frame: (1)\n",
  )
  @fs.write_bytes_to_file(
    "\{directory}/gzip-u64-big.nrrd",
    @nrrd.assemble_attached_payload(
      integer,
      @nrrd.encode_uint64([9007199254740993UL], integer),
    ),
  )

  let blocks = @nrrd.parse_header(
    "NRRD0005\ntype: block\nblock size: 3\ndimension: 2\nsizes: 1 2\nencoding: gzip\nendian: little\nline skip: 1\nbyte skip: 2\ndata file: LIST\ngzip-block0.raw.gz\ngzip-block1.raw.gz\n",
  )
  let values = [b"\x00\x7f\xff", b"\x10\x20\x30"]
  let (head, shards) = @nrrd.assemble_multi_file(
    blocks,
    @nrrd.encode_block(values, blocks),
  )
  @fs.write_bytes_to_file("\{directory}/gzip-block-list.nhdr", head)
  let lines = [b"alpha\r\n", b"a longer second line\n"]
  for i in 0..<shards.length() {
    let (name, encoded) = shards[i]
    // The writer supplied one LF. Replace that physical line with distinct text.
    let body = lines[i] + encoded[1:].to_owned()
    @fs.write_bytes_to_file("\{directory}/\{name}", body)
  }

  let detached = @nrrd.parse_header(
    "NRRD0005\ntype: int16\ndimension: 1\nsizes: 2\nencoding: gzip\nendian: little\nline skip: 1\nbyte skip: 3\ndata file: gzip-detached.raw.gz\n",
  )
  let samples = [4660.0, -2.0]
  let (head, body) = @nrrd.assemble_detached(detached, samples)
  @fs.write_bytes_to_file("\{directory}/gzip-detached.nhdr", head)
  @fs.write_bytes_to_file("\{directory}/gzip-detached.raw.gz", body)

  let sequence = {
    ..detached,
    data_file: Some("gzip-sequence-%02d.raw.gz 4 2 -2 1"),
  }
  write_example(
    directory,
    "gzip-sequence.nhdr",
    sequence,
    @nrrd.encode_data(samples, sequence),
  )
}
