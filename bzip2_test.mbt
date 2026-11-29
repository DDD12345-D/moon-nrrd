///|
fn bzip_header(kind : String, sizes : String, fields~ : String = "") -> @moon-nrrd.NrrdHeader raise @moon-nrrd.NrrdError {
  @moon-nrrd.parse_header(
    "NRRD0005\ntype: \{kind}\ndimension: 1\nsizes: \{sizes}\nencoding: bz2\n\{fields}",
  )
}

///|
fn bzip_error(action : () -> Unit raise @moon-nrrd.NrrdError) -> String {
  action() catch { @moon-nrrd.NrrdError(message) => return message }
  ""
}

///|
test "bzip2 canonical header and exact native integer across Python bytes" {
  let h = bzip_header("uint64", "1", fields="endian: big\n")
  let external = b"\x42\x5a\x68\x31\x31\x41\x59\x26\x53\x59\x5a\x1e\xab\x3e\x00\x00\x02\x50\x00\x60\x00\x40\x00\x20\x00\x30\xcc\x09\x32\x4e\x84\xe2\xee\x48\xa7\x0a\x12\x0b\x43\xd5\x67\xc0"
  let values = [9007199254740993UL]
  assert_eq(@moon-nrrd.decode_uint64(external, h), values)
  let file = @moon-nrrd.assemble_attached_payload(h, @moon-nrrd.encode_uint64(values, h))
  let (head, body) = @moon-nrrd.split_header_body(file)
  assert_true(@moon-nrrd.bytes_to_ascii(head).contains("encoding: bzip2\n"))
  assert_eq(body[:4].to_owned(), b"BZh1")
  assert_eq(@moon-nrrd.read_uint64(body, h), values)
  let i64 = bzip_header("int64", "2", fields="endian: little\n")
  let ints = [-9223372036854775807L - 1L, 9223372036854775807L]
  assert_eq(@moon-nrrd.decode_int64(@moon-nrrd.encode_int64(ints, i64), i64), ints)
}

///|
test "bzip2 LIST keeps independent physical and decompressed prefixes" {
  let h = bzip_header(
    "block", "2",
    fields="block size: 3\nline skip: 1\nbyte skip: 2\ndata file: LIST\nfirst\nsecond\n",
  )
  let first = b"one\r\n\x42\x5a\x68\x31\x31\x41\x59\x26\x53\x59\xee\xc8\x83\x94\x00\x00\x01\xc0\x80\xc0\x00\x00\x00\x80\x01\xa0\x00\x21\x9a\x68\x33\x4d\x30\x2f\x17\x72\x45\x38\x50\x90\xee\xc8\x83\x94"
  let second = b"long and different second line\n\x42\x5a\x68\x31\x31\x41\x59\x26\x53\x59\x10\x69\x2e\xaf\x00\x00\x02\x38\x10\x40\x00\x40\x00\x40\x00\x00\x08\x20\x00\x21\x8c\x83\x34\xd1\xc0\xf1\x77\x24\x53\x85\x09\x01\x06\x92\xea\xf0"
  let expected = [b"\x00\x7f\xff", b"\x10\x20\x30"]
  let body = @moon-nrrd.reassemble_list_data([first, second], h)
  assert_eq(@moon-nrrd.read_block(body, h), expected)
  let (_, files) = @moon-nrrd.assemble_multi_file(h, @moon-nrrd.encode_block(expected, h))
  assert_true(files.all(file => file.1[:5].to_owned() == b"\nBZh1"))
  assert_eq(@moon-nrrd.decode_block(@moon-nrrd.reassemble_list_data(files.map(file => file.1), h), h), expected)

  let longer = bzip_header("block", "1", fields="block size: 6\n")
  let excess = b"line\n" + @moon-nrrd.encode_block([b"\xfe\xfe\x00\x7f\xff\xee"], longer)
  let joined = @moon-nrrd.read_multi_file_data([excess, second], h)
  assert_eq(@moon-nrrd.read_block(joined, h), expected)
  assert_true(bzip_error(() => ignore(@moon-nrrd.reassemble_list_data([excess, second], h))).contains("data file 'first': extra data"))

  let short = b"line\n" + @moon-nrrd.encode_block([b"\x01\x02\x03"], { ..longer, block_size: Some(3) })
  assert_true(bzip_error(() => ignore(@moon-nrrd.read_multi_file_data([short, second], h))).contains("data file 'first': short bzip2 payload"))
  assert_true(bzip_error(() => ignore(@moon-nrrd.read_multi_file_data([first, b"missing LF"], h))).contains("data file 'second': line skip"))
}

///|
test "bzip2 single detached and decreasing sequence use little-endian bytes" {
  let h = bzip_header(
    "int16", "2",
    fields="endian: little\nline skip: 1\nbyte skip: 3\ndata file: detached.raw.bz2\n",
  )
  let values = [4660.0, -2.0]
  let (_, body) = @moon-nrrd.assemble_detached(h, values)
  assert_eq(body[:5].to_owned(), b"\nBZh1")
  assert_eq(@moon-nrrd.read_data(body, h), values)
  let bytes = bzip_header("uint8", "7")
  assert_eq(@moon-nrrd.decode_data(body[1:].to_owned(), bytes), [0.0, 0.0, 0.0, 52.0, 18.0, 254.0, 255.0])

  let sequence = { ..h, data_file: Some("item-%02d.raw.bz2 4 2 -2 1") }
  let (_, files) = @moon-nrrd.assemble_multi_file(sequence, @moon-nrrd.encode_data(values, sequence))
  assert_eq(files.map(file => file.0), ["item-04.raw.bz2", "item-02.raw.bz2"])
  assert_eq(@moon-nrrd.read_data(@moon-nrrd.read_multi_file_data(files.map(file => file.1), sequence), sequence), values)
}

///|
fn bzip_corrupt(data : Bytes, position : Int) -> Bytes {
  Bytes::from_array(Array::makei(data.length(), index => {
    if index == position { (data[index].to_int() ^ 1).to_byte() } else { data[index] }
  }))
}

///|
test "bzip2 checks block and stream CRC, including a later concatenated stream" {
  let one = bzip_header("uint8", "1")
  let two = bzip_header("uint8", "2")
  let first = @moon-nrrd.encode_data([1.0], one)
  let second = @moon-nrrd.encode_data([2.0], one)
  let both = first + second
  assert_eq(@moon-nrrd.read_data(both, one), [1.0])
  assert_eq(@moon-nrrd.decode_data(both, two), [1.0, 2.0])
  assert_eq(@moon-nrrd.decode_data(both, { ..one, byte_skip: 1 }), [2.0])
  assert_true(bzip_error(() => ignore(@moon-nrrd.decode_data(both, one))).contains("extra data"))
  assert_true(bzip_error(() => ignore(@moon-nrrd.assemble_attached_payload(one, both))).contains("extra data"))
  let block_crc = bzip_corrupt(second, 13)
  let stream_crc = bzip_corrupt(second, second.length() - 3)
  for damaged in [block_crc, stream_crc] {
    assert_true(bzip_error(() => ignore(@moon-nrrd.read_data(first + damaged, one))).contains("CRC mismatch"))
  }
  assert_true(bzip_error(() => ignore(@moon-nrrd.read_data(first + second[:second.length() - 1].to_owned(), one))).contains("truncated"))
  assert_true(bzip_error(() => ignore(@moon-nrrd.read_data(first + b"not bzip2", one))).contains("invalid bzip2 magic"))
  assert_true(bzip_error(() => ignore(@moon-nrrd.read_data(first, two))).contains("short bzip2 payload"))
  assert_true(bzip_error(() => ignore(@moon-nrrd.read_data(first, { ..one, byte_skip: 2 }))).contains("byte skip exceeds"))
}

///|
test "bzip2 bounds retained bytes and aggregate skip before decompression" {
  let h = bzip_header("uint8", "1")
  assert_true(bzip_error(() => ignore(@moon-nrrd.read_data(b"", h, budget=0))).contains("allocation budget"))
  assert_true(bzip_error(() => ignore(bzip_header("uint8", "1", fields="byte skip: -1\n"))).contains("requires raw"))
  let huge = bzip_header("block", "1", fields="block size: 134217729\n")
  assert_true(bzip_error(() => ignore(@moon-nrrd.encode_block([b""], huge))).contains("128 MiB"))
  assert_true(bzip_error(() => ignore(@moon-nrrd.decode_block(b"", huge))).contains("128 MiB"))
  let multi = bzip_header("block", "2", fields="block size: 70000000\ndata file: LIST\na\nb\n")
  assert_true(bzip_error(() => ignore(@moon-nrrd.read_multi_file_data([b"", b""], multi))).contains("128 MiB"))
  let skips = { ..multi, type_name: "uint8", block_size: None, byte_skip: 9000000 }
  assert_true(bzip_error(() => ignore(@moon-nrrd.read_multi_file_data([b"", b""], skips))).contains("16 MiB"))
  assert_true(bzip_error(() => ignore(@moon-nrrd.assemble_multi_file(skips, b""))).contains("16 MiB"))
}

///|
test "bzip2 streams large run expansion without retaining the expanded block" {
  let external = b"\x42\x5a\x68\x31\x31\x41\x59\x26\x53\x59\x5d\xaa\x06\xb6\x00\x02\x4c\x04\x80\xa0\x00\x04\x00\x00\x08\x20\x00\x30\xcc\x05\x29\xa6\x14\x46\xc4\x51\x1e\x2e\xe4\x8a\x70\xa1\x20\xbb\x54\x0d\x6c"
  let size = 20001
  let h = bzip_header("uint8", size.to_string(), fields="byte skip: 279999\n")
  assert_eq(@moon-nrrd.decode_data(external, h), Array::make(size, 65.0))
  let short = { ..h, sizes: [1], byte_skip: 2 }
  assert_eq(@moon-nrrd.read_data(external, short), [65.0])
  assert_true(bzip_error(() => ignore(@moon-nrrd.decode_data(external, short))).contains("extra data"))
}

///|
test "bzip2 round-trips multiple blocks with first-stage run-length expansion" {
  let length = 210123
  let h = bzip_header("uint8", length.to_string())
  let values = Array::makei(length, i => (i / 4 % 251).to_double())
  assert_eq(@moon-nrrd.decode_data(@moon-nrrd.encode_data(values, h), h), values)
}
