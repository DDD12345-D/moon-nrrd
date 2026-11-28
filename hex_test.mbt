///|
fn hex_header(
  kind : String,
  sizes : String,
  fields~ : String = "",
) -> @moon-nrrd.NrrdHeader raise @moon-nrrd.NrrdError {
  @moon-nrrd.parse_header(
    "NRRD0005\ntype: \{kind}\ndimension: 1\nsizes: \{sizes}\nencoding: hex\n\{fields}",
  )
}

///|
fn hex_error(action : () -> Unit raise @moon-nrrd.NrrdError) -> String {
  action() catch {
    @moon-nrrd.NrrdError(message) => return message
  }
  ""
}

///|
test "hex numeric byte order and file offsets" {
  let big = hex_header(
    "uint16",
    "2",
    fields="endian: big\nline skip: 1\nbyte skip: 2\n",
  )
  let little = hex_header("uint16", "2", fields="endian: little\n")
  let values = [4660.0, 43981.0]
  assert_eq(@moon-nrrd.encode_data(values, big), b"1234abcd\n")
  assert_eq(@moon-nrrd.encode_data(values, little), b"3412cdab\n")
  let body = b"prefix\r\nXX1 2\t3\r4\nA\x0bb\x0cCd tail"
  assert_eq(@moon-nrrd.read_data(body, big), values)
  let attached = @moon-nrrd.assemble_attached(big, values)
  let (head, body) = @moon-nrrd.split_header_body(attached)
  assert_eq(body, b"\n\x00\x001234abcd\n")
  assert_eq(
    @moon-nrrd.decode_data(
      body,
      @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(head)),
    ),
    values,
  )
  let detached = { ..little, data_file: Some("values.hex"), }
  let (_, payload) = @moon-nrrd.assemble_detached(detached, values)
  assert_eq(@moon-nrrd.read_data(payload, detached), values)
}

///|
test "hex preserves native signed and unsigned integer bits" {
  let unsigned = hex_header(
    "unsigned long long int",
    "1",
    fields="endian: big\n",
  )
  let signed = hex_header("long long int", "1", fields="endian: little\n")
  let value = 9007199254740993UL
  let signed_value = -9223372036854775807L
  assert_eq(@moon-nrrd.encode_uint64([value], unsigned), b"0020000000000001\n")
  assert_eq(@moon-nrrd.decode_uint64(b"0020000000000001", unsigned), [value])
  assert_eq(@moon-nrrd.read_uint64(b"0020000000000001!", unsigned), [value])
  assert_eq(
    @moon-nrrd.encode_int64([signed_value], signed),
    b"0100000000000080\n",
  )
  assert_eq(@moon-nrrd.decode_int64(b"0100000000000080", signed), [signed_value])
  assert_eq(@moon-nrrd.read_int64(b"0100000000000080 f", signed), [signed_value])
}

///|
test "hex writer wraps 70 digits and ends each payload with LF" {
  let exact = hex_header("uint8", "35")
  let longer = hex_header("uint8", "36")
  let first = @moon-nrrd.ascii_to_bytes(
    "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff\n",
  )
  assert_eq(@moon-nrrd.encode_data(Array::make(35, 255.0), exact), first)
  let expected = @moon-nrrd.ascii_to_bytes(
    @moon-nrrd.bytes_to_ascii(first) + "ff\n",
  )
  assert_eq(@moon-nrrd.encode_data(Array::make(36, 255.0), longer), expected)
}

///|
test "hex LIST clips each file independently and retains all block bytes" {
  let list = hex_header(
    "block",
    "2",
    fields="block size: 3\nline skip: 1\nbyte skip: 2\ndata file: LIST\npart0.hex\npart1.hex\n",
  )
  let blocks = [b"\x00\x7f\xff", b"\x10\x20\x30"]
  let chunks = [
    b"first\r\n--00 7fFf tail", b"second\n++1\t0 2\n03\x0b0 ignored",
  ]
  let payload = @moon-nrrd.read_multi_file_data(chunks, list)
  assert_eq(@moon-nrrd.read_block(payload, list), blocks)
  inspect(
    hex_error(() => ignore(@moon-nrrd.reassemble_list_data(chunks, list))),
    content="data file 'part0.hex': extra content after the declared hex bytes",
  )
  let (_, files) = @moon-nrrd.assemble_multi_file(
    list,
    @moon-nrrd.encode_block(blocks, list),
  )
  assert_eq(files.map(file => file.1), [
    b"\n\x00\x00007fff\n", b"\n\x00\x00102030\n",
  ])
  assert_eq(
    @moon-nrrd.decode_block(
      @moon-nrrd.reassemble_list_data(files.map(file => file.1), list),
      list,
    ),
    blocks,
  )
  inspect(
    hex_error(() => {
      ignore(
        @moon-nrrd.read_multi_file_data([b"x\n--007ff", b"y\n++f102030"], list),
      )
    }),
    content="data file 'part0.hex': hex payload ends in an incomplete byte",
  )
}

///|
test "hex sequence splits encoded bytes at the declared per-file width" {
  let seq = hex_header(
    "uint16",
    "2",
    fields="endian: little\nline skip: 1\nbyte skip: 1\ndata file: part-%02d.hex 4 2 -2 1\n",
  )
  let (_, files) = @moon-nrrd.assemble_multi_file(seq, b"\t3412\tCD AB\n")
  assert_eq(files, [
    ("part-04.hex", b"\n\x003412\n"),
    ("part-02.hex", b"\n\x00cdab\n"),
  ])
  let body = @moon-nrrd.reassemble_multi_file_data(
    files.map(file => file.1),
    seq,
  )
  assert_eq(@moon-nrrd.decode_data(body, seq), [4660.0, 43981.0])
  assert_true(
    hex_error(() => {
      ignore(@moon-nrrd.assemble_multi_file(seq, b"3412cdab more"))
    }) !=
    "",
  )
}

///|
test "hex malformed and trailing bytes follow file and strict payload contracts" {
  let h = hex_header("uint8", "2")
  inspect(
    hex_error(() => ignore(@moon-nrrd.read_data(b"00x1", h))),
    content="invalid hexadecimal digit (byte 120)",
  )
  inspect(
    hex_error(() => ignore(@moon-nrrd.read_data(b"00f", h))),
    content="hex payload ends in an incomplete byte",
  )
  inspect(
    hex_error(() => ignore(@moon-nrrd.read_data(b"00 ", h))),
    content="short hex payload: expected 2 bytes, got 1",
  )
  assert_true(
    hex_error(() => ignore(@moon-nrrd.read_data(b"00\x0011", h))) != "",
  )
  for tail in [" \nff", " f", " text"] {
    let body = @moon-nrrd.ascii_to_bytes("0011" + tail)
    assert_eq(@moon-nrrd.read_data(body, h), [0.0, 17.0])
    assert_true(hex_error(() => ignore(@moon-nrrd.decode_data(body, h))) != "")
    assert_true(
      hex_error(() => ignore(@moon-nrrd.assemble_attached_payload(h, body))) !=
      "",
    )
  }
  assert_eq(@moon-nrrd.decode_data(b"0011 \t\n", h), [0.0, 17.0])
  let block = hex_header("block", "1", fields="block size: 3\n")
  assert_eq(@moon-nrrd.read_block(b"FF007f tail", block), [b"\xff\x00\x7f"])
  assert_true(
    hex_error(() => ignore(@moon-nrrd.decode_block(b"FF007f tail", block))) !=
    "",
  )
}

///|
test "hex requires byte order for multi-byte numbers and guards skip and size limits" {
  assert_true(
    hex_error(() => ignore(hex_header("uint8", "1", fields="byte skip: -1\n"))) !=
    "",
  )
  let h = hex_header("uint16", "1")
  assert_true(hex_error(() => ignore(@moon-nrrd.encode_data([1.0], h))) != "")
  assert_true(hex_error(() => ignore(@moon-nrrd.decode_data(b"0001", h))) != "")
  let small = hex_header("uint8", "1")
  assert_true(
    hex_error(() => ignore(@moon-nrrd.encode_data([1.0], small, budget=0))) !=
    "",
  )
  assert_true(
    hex_error(() => ignore(@moon-nrrd.decode_data(b"01", small, budget=0))) !=
    "",
  )
  let enormous = hex_header("block", "1", fields="block size: 2147483647\n")
  inspect(
    hex_error(() => ignore(@moon-nrrd.encode_block([b""], enormous))),
    content="hex output byte length overflow",
  )
  inspect(
    hex_error(() => ignore(@moon-nrrd.decode_block(b"01", enormous))),
    content="short hex payload: expected 2147483647 bytes, got 1",
  )
  let over = hex_header("block", "2", fields="block size: 2147483647\n")
  assert_true(
    hex_error(() => ignore(@moon-nrrd.decode_block(b"01", over))) != "",
  )
}
