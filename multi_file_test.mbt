///|
fn multi_header(
  kind : String,
  encoding : String,
  sizes : String,
  data_file : String,
  extra~ : String = "",
) -> @moon-nrrd.NrrdHeader raise @moon-nrrd.NrrdError {
  let dimension = if sizes.contains(" ") { 2 } else { 1 }
  @moon-nrrd.parse_header(
    "NRRD0005\ntype: \{kind}\ndimension: \{dimension}\nsizes: \{sizes}\nencoding: \{encoding}\n\{extra}data file: \{data_file}\n",
  )
}

///|
fn split_multi_files(
  head : Bytes,
  files : Array[(String, Bytes)],
) -> (@moon-nrrd.NrrdHeader, Bytes) raise {
  let (header, _) = @moon-nrrd.split_header_body(head)
  let parsed = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(header))
  assert_true(
    @moon-nrrd.multi_file_names(parsed) == Some(files.map(file => file.0)),
  )
  (
    parsed,
    @moon-nrrd.reassemble_multi_file_data(files.map(file => file.1), parsed),
  )
}

///|
test "LIST block output preserves bytes and puts metadata before the file list" {
  let header = multi_header(
    "block",
    "raw",
    "1 2",
    "LIST\npart0.raw\npart1.raw",
    extra="block size: 3\nspace dimension: 2\nspace origin: (10,20)\nspace directions: (2,0) (0,3)\nsource :=demo\n# keep this line\n",
  )
  let blocks = [b"\x00\x7f\xff", b"\x10\x20\x30"]
  let payload = @moon-nrrd.encode_block(blocks, header)
  let (head, files) = @moon-nrrd.assemble_multi_file(header, payload)
  assert_eq(files, [("part0.raw", blocks[0]), ("part1.raw", blocks[1])])
  assert_true(
    @moon-nrrd.bytes_to_ascii(head).has_suffix(
      "source :=demo\n# keep this line\ndata file: LIST\npart0.raw\npart1.raw\n",
    ),
  )
  let (read, bytes) = split_multi_files(head, files)
  assert_eq(read.space_origin, header.space_origin)
  assert_eq(read.space_directions, header.space_directions)
  assert_eq(read.keyvals, header.keyvals)
  assert_eq(read.comments, header.comments)
  assert_eq(@moon-nrrd.decode_block(bytes, read), blocks)
}

///|
test "formatted sequences preserve big endian signed and unsigned 64-bit values" {
  let signed = multi_header(
    "int64",
    "raw",
    "2 2",
    "i%03d.raw -1 2 2",
    extra="endian: big\n",
  )
  let signed_values = [
    -9223372036854775807L - 1L,
    9007199254740993L,
    -1L,
    9223372036854775807L,
  ]
  let signed_payload = @moon-nrrd.encode_int64(signed_values, signed)
  let (signed_head, signed_files) = @moon-nrrd.assemble_multi_file(
    signed, signed_payload,
  )
  assert_eq(signed_files.map(file => file.0), ["i-01.raw", "i001.raw"])
  assert_eq(
    signed_files[0].1,
    b"\x80\x00\x00\x00\x00\x00\x00\x00\x00\x20\x00\x00\x00\x00\x00\x01",
  )
  let (signed_read, signed_bytes) = split_multi_files(signed_head, signed_files)
  assert_eq(@moon-nrrd.decode_int64(signed_bytes, signed_read), signed_values)

  let unsigned = multi_header(
    "uint64",
    "raw",
    "2 2",
    "u%%-%02d.raw 5 0 -3 1",
    extra="endian: big\n",
  )
  let unsigned_values = [
    0UL, 9007199254740993UL, 18446744073709551614UL, 18446744073709551615UL,
  ]
  let unsigned_payload = @moon-nrrd.encode_uint64(unsigned_values, unsigned)
  let (unsigned_head, unsigned_files) = @moon-nrrd.assemble_multi_file(
    unsigned, unsigned_payload,
  )
  assert_eq(unsigned_files.map(file => file.0), ["u%-05.raw", "u%-02.raw"])
  let (unsigned_read, unsigned_bytes) = split_multi_files(
    unsigned_head, unsigned_files,
  )
  assert_eq(
    @moon-nrrd.decode_uint64(unsigned_bytes, unsigned_read),
    unsigned_values,
  )
}

///|
test "ASCII shards contain exact token counts without requiring separators at EOF" {
  for desc in ["LIST\t2\na.txt\nb.txt", "slice%d.txt\t1 2 1 2"] {
    let header = multi_header("uint8", "ascii", "2 4", desc)
    let payload = b" 0\t1 2\r\n3  4 5 6 7\n"
    let (head, files) = @moon-nrrd.assemble_multi_file(header, payload)
    assert_eq(files[0].1, b"0\t1 2\r\n3")
    assert_eq(files[1].1, b"4 5 6 7")
    let (read, reassembled) = split_multi_files(head, files)
    assert_eq(@moon-nrrd.decode_data(reassembled, read), [
      0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0,
    ])
    let missing = Ok(@moon-nrrd.reassemble_multi_file_data([files[0].1], read)) catch {
      error => Err(error)
    }
    assert_true(missing is Err(_))
    let wrong = Ok(
      @moon-nrrd.reassemble_multi_file_data([b"0 1 2", b"3 4 5 6 7"], read),
    ) catch {
      error => Err(error)
    }
    assert_true(wrong is Err(_))
    for bad in [b"0 1 2 3 4 5 6", b"0 1 2 3 4 5 6 7 8"] {
      let result = Ok(@moon-nrrd.assemble_multi_file(header, bad)) catch {
        error => Err(error)
      }
      assert_true(result is Err(_))
    }
  }
}

///|
test "multifile output handles one-dimensional default and checks declared filenames" {
  for desc in ["LIST\na.raw\nb.raw", "part%d.raw 1 2 1"] {
    let header = multi_header("uint8", "raw", "2", desc)
    let (head, files) = @moon-nrrd.assemble_multi_file(header, b"\x00\xff")
    assert_eq(files.map(file => file.1), [b"\x00", b"\xff"])
    let (_, payload) = split_multi_files(head, files)
    assert_eq(payload, b"\x00\xff")
    let single = Ok(@moon-nrrd.assemble_detached(header, [0.0, 255.0])) catch {
      error => Err(error)
    }
    assert_true(single is Err(_))
  }
  let bad = multi_header("uint8", "raw", "2", "LIST 1\nx.raw\nx.raw")
  let duplicate = Ok(@moon-nrrd.assemble_multi_file(bad, b"\x00\xff")) catch {
    error => Err(error)
  }
  assert_true(duplicate is Err(_))
}

///|
test "LIST preserves literal filenames after the header comment section" {
  let fixtures = Map([
    (" part.raw", b"\x2a"),
    ("part.raw", b"\x11"),
    ("#slice.raw", b"\x2a"),
  ])
  for name in [" part.raw", "#slice.raw"] {
    let header = multi_header(
      "uint8",
      "raw",
      "1",
      "LIST\r\n\{name}",
      extra="# header comment\r\n",
    )
    assert_eq(header.comments, Some(["# header comment"]))
    assert_eq(@moon-nrrd.multi_file_names(header), Some([name]))
    let chunks = @moon-nrrd.multi_file_names(header)
      .unwrap()
      .map(file => fixtures[file])
    let payload = @moon-nrrd.reassemble_multi_file_data(chunks, header)
    assert_eq(@moon-nrrd.decode_data(payload, header), [42.0])
    let (head, files) = @moon-nrrd.assemble_multi_file(header, payload)
    assert_eq(files, [(name, b"\x2a")])
    let (read, data) = split_multi_files(head, files)
    assert_eq(read.comments, header.comments)
    assert_eq(@moon-nrrd.decode_data(data, read), [42.0])
  }
}

///|
test "single detached filename may contain a literal percent and spaces" {
  let name = "scan% ready set one.raw"
  let header = multi_header("uint8", "raw", "1", name)
  assert_eq(header.data_file, Some(name))
  assert_true(@moon-nrrd.multi_file_names(header) is None)
  let (head, payload) = @moon-nrrd.assemble_detached(header, [42.0])
  let read = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(head))
  assert_eq(read.data_file, Some(name))
  assert_true(@moon-nrrd.multi_file_names(read) is None)
  assert_eq(@moon-nrrd.decode_data(payload, read), [42.0])
}

///|
test "decimal sequence widths and escaped percents survive write and read" {
  for (format, names) in [
    ("part%d.raw", ["part1.raw", "part2.raw"]),
    ("part%3d.raw", ["part  1.raw", "part  2.raw"]),
    ("part%03d.raw", ["part001.raw", "part002.raw"]),
    ("part%%-%03d.raw", ["part%-001.raw", "part%-002.raw"]),
  ] {
    let header = multi_header("uint8", "raw", "2", format + " 1 2 1")
    let payload = b"\x2a\x2b"
    let (head, files) = @moon-nrrd.assemble_multi_file(header, payload)
    assert_eq(files.map(file => file.0), names)
    let (reread, reassembled) = split_multi_files(head, files)
    assert_eq(reassembled, payload)
    assert_eq(@moon-nrrd.decode_data(reassembled, reread), [42.0, 43.0])
  }
}

///|
test "sequence validates syntax, progression, count and arithmetic before expansion" {
  for
    desc in [
      "p%d 1 2 0", "p%d 1 2 -1", "p%d 2 1 1", "p%d 1 3 1", "p%d 1 2 1 0", "p%d 1 2 1 2",
      "p%d 1 2 1 extra", "p%d 2147483648 2 1", "p%d -2147483648 2147483647 1", "p%d 1 2",
      "p%03s 1 2 1", "p%+03d 1 2 1", "p%-3d 1 2 1", "p%.3d 1 2 1",
      "p%i 1 2 1", "p%u 1 2 1", "p%x 1 2 1",
      "p%d%03d 1 2 1", "p%1025d 1 2 1", "p%1024d 1 1025 1",
    ] {
    let result = Ok(multi_header("uint8", "raw", "2", desc)) catch {
      error => Err(error)
    }
    assert_true(result is Err(_), msg=desc)
  }
  let extremes = multi_header(
    "uint8", "raw", "3", "p%d -2147483648 2147483647 2147483647",
  )
  assert_true(
    @moon-nrrd.multi_file_names(extremes) ==
    Some(["p-2147483648", "p-1", "p2147483646"]),
  )
}

///|
test "cropping or slicing detaches the derived array from the source shards" {
  for desc in ["LIST\npart0.raw\npart1.raw", "part%d.raw 0 1 1"] {
    let header = multi_header("uint8", "raw", "2 2", desc)
    let crop = @moon-nrrd.crop_meta(header, [0, 0], [1, 2])
    let slice = @moon-nrrd.slice_meta(header, 1, 0)
    assert_true(@moon-nrrd.multi_file_names(crop) is None)
    assert_true(@moon-nrrd.multi_file_names(slice) is None)
    assert_true(crop.data_file is None && slice.data_file is None)
  }
}
