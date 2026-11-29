///|
fn gzip_header(
  kind : String,
  sizes : String,
  fields~ : String = "",
) -> @moon-nrrd.NrrdHeader raise @moon-nrrd.NrrdError {
  @moon-nrrd.parse_header(
    "NRRD0005\ntype: \{kind}\ndimension: 1\nsizes: \{sizes}\nencoding: gz\n\{fields}",
  )
}

///|
fn gzip_error(action : () -> Unit raise @moon-nrrd.NrrdError) -> String {
  action() catch { @moon-nrrd.NrrdError(message) => return message }
  ""
}

///|
fn flip_gzip_byte(data : Bytes, at : Int) -> Bytes {
  Bytes::from_array(Array::makei(data.length(), i => {
    if i == at { (data[i].to_int() ^ 1).to_byte() } else { data[i] }
  }))
}

///|
test "gzip accepts external framing and preserves native integer width and endian" {
  let h = gzip_header("uint64", "1", fields="endian: big\n")
  let external = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\xff\x63\x50\x60\x00\x01\x46\x00\x63\xd6\x98\xdd\x08\x00\x00\x00"
  let values = [9007199254740993UL]
  assert_eq(@moon-nrrd.read_uint64(external, h), values)
  assert_true(@moon-nrrd.format_header(h).contains("encoding: gzip\n"))
  let encoded = @moon-nrrd.encode_uint64(values, h)
  assert_eq(encoded[:3].to_owned(), b"\x1f\x8b\x08")
  let (head, body) = @moon-nrrd.split_header_body(
    @moon-nrrd.assemble_attached_payload(h, encoded),
  )
  assert_eq(@moon-nrrd.decode_uint64(body, @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(head))), values)
  let signed = gzip_header("int64", "2", fields="endian: little\n")
  let limits = [-9223372036854775807L - 1L, 9223372036854775807L]
  assert_eq(@moon-nrrd.decode_int64(@moon-nrrd.encode_int64(limits, signed), signed), limits)
}

///|
test "gzip LIST applies skips per file in their respective byte streams" {
  let h = gzip_header(
    "block", "2",
    fields="block size: 3\nline skip: 1\nbyte skip: 2\ndata file: LIST\none.raw.gz\ntwo.raw.gz\n",
  )
  // The first letters and the two distinct skipped decoded bytes are deliberate.
  let first = b"first\r\n\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\xff\xfb\xf7\x8f\xa1\xfe\x3f\x00\x01\xf2\x3a\xd2\x05\x00\x00\x00"
  let second = b"much longer second prefix\n\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\xff\x5b\xbd\x5a\x40\xc1\x00\x00\xe0\x70\xc4\xf4\x05\x00\x00\x00"
  let values = [b"\x00\x7f\xff", b"\x10\x20\x30"]
  let joined = @moon-nrrd.reassemble_list_data([first, second], h)
  assert_eq(@moon-nrrd.decode_block(joined, h), values)
  let (_, files) = @moon-nrrd.assemble_multi_file(h, @moon-nrrd.encode_block(values, h))
  assert_true(files.all(file => file.1[:4].to_owned() == b"\n\x1f\x8b\x08"))
  let read_back = @moon-nrrd.read_multi_file_data(files.map(file => file.1), h)
  assert_eq(@moon-nrrd.read_block(read_back, h), values)
  let excess_header = gzip_header("block", "1", fields="block size: 6\n")
  let excess = b"first\n" + @moon-nrrd.encode_block([b"\xfe\xfe\x00\x7f\xff\xee"], excess_header)
  let clipped = @moon-nrrd.read_multi_file_data([excess, second], h)
  assert_eq(@moon-nrrd.read_block(clipped, h), values)
  assert_true(
    gzip_error(() => ignore(@moon-nrrd.reassemble_list_data([excess, second], h)))
      .contains("data file 'one.raw.gz': extra data"),
  )
  let short = b"short\n" + @moon-nrrd.encode_block([b"\x00\x7f"], gzip_header("block", "1", fields="block size: 2\n"))
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_multi_file_data([short, second], h))).contains("data file 'one.raw.gz': short gzip payload"))
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_multi_file_data([first, b"no line"], h))).contains("data file 'two.raw.gz': line skip"))
}

///|
test "gzip detached and formatted sequences preserve compressed skip placement" {
  let h = gzip_header(
    "int16", "2",
    fields="endian: little\nline skip: 2\nbyte skip: 3\ndata file: detached.raw.gz\n",
  )
  let values = [4660.0, -2.0]
  let (_, payload) = @moon-nrrd.assemble_detached(h, values)
  assert_eq(payload[:5].to_owned(), b"\n\n\x1f\x8b\x08")
  assert_eq(@moon-nrrd.read_data(payload, h), values)
  let raw_check = gzip_header("uint8", "7")
  assert_eq(@moon-nrrd.decode_data(payload[2:].to_owned(), raw_check), [0.0, 0.0, 0.0, 52.0, 18.0, 254.0, 255.0])
  let sequence = { ..h, data_file: Some("part-%02d.raw.gz 4 2 -2 1") }
  let (_, files) = @moon-nrrd.assemble_multi_file(sequence, @moon-nrrd.encode_data(values, sequence))
  assert_eq(files.map(file => file.0), ["part-04.raw.gz", "part-02.raw.gz"])
  let joined = @moon-nrrd.read_multi_file_data(files.map(file => file.1), sequence)
  assert_eq(@moon-nrrd.read_data(joined, sequence), values)
}

///|
test "gzip validates CRC and ISIZE even after ordinary reads obtain their data" {
  let h = gzip_header("uint8", "1")
  let valid = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\xff\x4b\x04\x00\x43\xbe\xb7\xe8\x01\x00\x00\x00"
  let size = valid.length()
  assert_eq(@moon-nrrd.read_data(valid, h), [97.0])
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(flip_gzip_byte(valid, size - 8), h))).contains("CRC-32"))
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(flip_gzip_byte(valid, size - 4), h))).contains("length mismatch"))
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(valid[:size - 1].to_owned(), h))).contains("truncated"))
  let zlib = b"\x78\x9c\x4b\x4c\x4a\x4e\x49\x4d\x4b\xcf\x00\x00\x0e\x00\x03\x25"
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(zlib, h))).contains("bad magic"))
  let long = gzip_header("uint8", "2")
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(valid, long))).contains("short gzip payload"))
  let skipped = { ..h, byte_skip: 2 }
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(valid, skipped))).contains("byte skip exceeds"))
}

///|
test "gzip supports concatenated members and separates strict and file read lengths" {
  let one = gzip_header("uint8", "1")
  let first = @moon-nrrd.encode_data([1.0], one)
  let second = @moon-nrrd.encode_data([2.0], one)
  let two = gzip_header("uint8", "2")
  let concatenated = first + second
  assert_eq(@moon-nrrd.decode_data(concatenated, two), [1.0, 2.0])
  assert_eq(@moon-nrrd.read_data(concatenated, one), [1.0])
  assert_eq(@moon-nrrd.read_data(concatenated, { ..one, byte_skip: 1 }), [2.0])
  assert_true(gzip_error(() => ignore(@moon-nrrd.decode_data(concatenated, one))).contains("extra data"))
  assert_true(gzip_error(() => ignore(@moon-nrrd.assemble_attached_payload(one, concatenated))).contains("extra data"))
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(first + b"junk", one))).contains("extra compressed bytes"))
  let damaged_tail = flip_gzip_byte(second, second.length() - 8)
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(first + damaged_tail, one))).contains("CRC-32"))
}

///|
test "gzip read and assembly guard aggregate plaintext and skip budgets" {
  let header = gzip_header("uint8", "1")
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(b"", header, budget=0))).contains("allocation budget"))
  assert_true(gzip_error(() => ignore(gzip_header("uint8", "1", fields="byte skip: -1\n"))).contains("requires raw"))
  let huge = gzip_header("block", "1", fields="block size: 134217729\n")
  assert_true(gzip_error(() => ignore(@moon-nrrd.decode_block(b"", huge))).contains("128 MiB"))
  assert_true(gzip_error(() => ignore(@moon-nrrd.encode_block([b""], huge))).contains("128 MiB"))
  let skip = { ..header, byte_skip: 16777217 }
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_data(b"", skip))).contains("16 MiB"))
  let list = gzip_header("block", "2", fields="block size: 70000000\ndata file: LIST\none\ntwo\n")
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_multi_file_data([b"", b""], list))).contains("128 MiB"))
  assert_true(gzip_error(() => ignore(@moon-nrrd.assemble_multi_file(list, b""))).contains("128 MiB"))
  let skip_list = gzip_header("uint8", "2", fields="byte skip: 9000000\ndata file: LIST\none\ntwo\n")
  assert_true(gzip_error(() => ignore(@moon-nrrd.read_multi_file_data([b"", b""], skip_list))).contains("16 MiB"))
}

///|
test "gzip bounded output handles multiple chunks, skips and discarded tails" {
  let whole = gzip_header("uint8", "150000")
  let prefix = 32771
  let values = Array::makei(150000, i => (i % 251).to_double())
  let encoded = @moon-nrrd.encode_data(values, whole)
  let selected = gzip_header("uint8", "20000", fields="byte skip: 32771\n")
  assert_eq(@moon-nrrd.read_data(encoded, selected), values[prefix:prefix + 20000].to_owned())
  assert_true(gzip_error(() => ignore(@moon-nrrd.decode_data(encoded, selected))).contains("extra data"))
  // A less compressible input also forces the decoder to accept multiple input views.
  let noisy = Array::makei(150000, i => {
    let hash = (i.reinterpret_as_uint() * 2654435761U) ^ ((i * i).reinterpret_as_uint() >> 7)
    ((hash ^ (hash >> 17)) & 255U).to_double()
  })
  let packed = @moon-nrrd.encode_data(noisy, whole)
  assert_true(packed.length() > 65536)
  assert_eq(@moon-nrrd.decode_data(packed, whole), noisy)
}

///|
test "gzip validates optional headers and their CRC at member boundaries" {
  // Built independently using Python gzip and a zlib-verified RFC 1952 header.
  let optional = b"\x1f\x8b\x08\x1e\x00\x00\x00\x00\x02\xff\x03\x00\x61\x62\x63\x66\x69\x6c\x65\x00\x63\x6f\x6d\x6d\x65\x6e\x74\x00\xa7\x14\x4b\x04\x00\x43\xbe\xb7\xe8\x01\x00\x00\x00"
  let h = gzip_header("uint8", "1")
  let plain = @moon-nrrd.encode_data([2.0], h)
  let pair = gzip_header("uint8", "2")
  assert_eq(@moon-nrrd.decode_data(plain + optional, pair), [2.0, 97.0])
  let corrupt_header = flip_gzip_byte(optional, 28)
  assert_true(
    gzip_error(() => ignore(@moon-nrrd.read_data(plain + corrupt_header, h))).contains(
      "header CRC-16",
    ),
  )
  assert_true(
    gzip_error(() => ignore(@moon-nrrd.read_data(optional[:14].to_owned(), h))).contains(
      "truncated extra field",
    ),
  )
}

///|
test "gzip exact output-buffer boundary still verifies the next member trailer" {
  let h = gzip_header("uint8", "16384")
  let first = @moon-nrrd.encode_data(Array::make(16384, 42.0), h)
  let empty = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\xff\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  let single = gzip_header("uint8", "1")
  let next = @moon-nrrd.encode_data([99.0], single)
  assert_eq(@moon-nrrd.decode_data(empty + first + empty, h).length(), 16384)
  assert_eq(@moon-nrrd.read_data(first + next, single), [42.0])
  let damaged = flip_gzip_byte(next, next.length() - 4)
  assert_true(
    gzip_error(() => ignore(@moon-nrrd.read_data(first + damaged, single))).contains(
      "length mismatch",
    ),
  )
  assert_true(
    gzip_error(() => ignore(@moon-nrrd.read_data(first + b"\x1f", single))).contains(
      "truncated",
    ),
  )
}
