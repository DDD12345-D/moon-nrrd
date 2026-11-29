///|
fn skip_header(
  encoding : String,
  shape : String,
  fields : String,
  kind~ : String = "uint8",
) -> @moon-nrrd.NrrdHeader raise @moon-nrrd.NrrdError {
  let dimension = if shape.contains(" ") { 2 } else { 1 }
  @moon-nrrd.parse_header(
    "NRRD0005\ntype: \{kind}\ndimension: \{dimension}\nsizes: \{shape}\nencoding: \{encoding}\n\{fields}",
  )
}

///|
fn header_and_body(
  file : Bytes,
) -> (@moon-nrrd.NrrdHeader, Bytes) raise @moon-nrrd.NrrdError {
  let (text, body) = @moon-nrrd.split_header_body(file)
  (@moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(text)), body)
}

///|
test "attached and detached writers retain skips and emit real prefixes" {
  for encoding in ["raw", "ascii"] {
    let header = skip_header(encoding, "2", "line skip: 2\nbyte skip: 2\n")
    let values = [10.0, 20.0]
    let payload = @moon-nrrd.encode_data(values, header)
    assert_eq(payload, if encoding == "raw" { b"\x0a\x14" } else { b"10 20\n" })
    let file = @moon-nrrd.assemble_attached(header, values)
    let (read, body) = header_and_body(file)
    assert_eq(read.line_skip, 2)
    assert_eq(read.byte_skip, 2)
    assert_eq(body[:4].to_owned(), b"\n\n\x00\x00")
    assert_eq(body[4:].to_owned(), payload)
    assert_eq(@moon-nrrd.decode_data(body, read), values)

    let detached = { ..header, data_file: Some("pixels.bin"), }
    let (head, shard) = @moon-nrrd.assemble_detached(detached, values)
    let (read, _) = header_and_body(head)
    assert_eq(read.line_skip, 2)
    assert_eq(read.byte_skip, 2)
    assert_eq(read.data_file, Some("pixels.bin"))
    assert_eq(shard, body)
    assert_eq(@moon-nrrd.decode_data(shard, read), values)
  }
}

///|
test "explicit zero and absent skips independently round-trip without padding" {
  let payload = b"\x0a\x14"
  let values = [10.0, 20.0]
  for (fields, line, byte) in [
    ("", false, false),
    ("LineSkip: +0\n", true, false),
    ("Byte Skip: -0\n", false, true),
    ("line skip: 0\nbyte skip: 0\n", true, true),
  ] {
    let header = skip_header("raw", "2", fields)
    assert_eq(header.line_skip, 0)
    assert_eq(header.byte_skip, 0)
    assert_eq(header.line_skip_zero_explicit, line)
    assert_eq(header.byte_skip_zero_explicit, byte)
    assert_eq(@moon-nrrd.read_data(payload, header), values)
    let (head, body) = @moon-nrrd.split_header_body(
      @moon-nrrd.assemble_attached(header, values),
    )
    let text = @moon-nrrd.bytes_to_ascii(head)
    assert_eq(text.contains("line skip: 0\n"), line)
    assert_eq(text.contains("byte skip: 0\n"), byte)
    assert_eq(body, payload)
    let reread = @moon-nrrd.parse_header(text)
    assert_eq(@moon-nrrd.format_header(reread), text)
    assert_eq(@moon-nrrd.read_data(body, reread), values)

    let detached = { ..header, data_file: Some("pixels.raw") }
    let (detached_head, shard) = @moon-nrrd.assemble_detached(detached, values)
    let text = @moon-nrrd.bytes_to_ascii(detached_head)
    assert_eq(text.contains("line skip: 0\n"), line)
    assert_eq(text.contains("byte skip: 0\n"), byte)
    assert_eq(shard, payload)
    assert_eq(@moon-nrrd.read_data(shard, @moon-nrrd.parse_header(text)), values)
  }
}

///|
test "computed headers retain explicit zero skip markers" {
  let header = skip_header("raw", "2 2", "line skip: 0\nbyte skip: 0\n")
  let input = @moon-nrrd.NrrdData::{ header, values: [1.0, 2.0, 3.0, 4.0] }
  let crop = @moon-nrrd.crop_data(input, [0, 0], [1, 2])
  let slice = @moon-nrrd.slice_data(input, 0, 0)
  for output in [crop, slice] {
    let head = @moon-nrrd.format_header(output.header)
    assert_true(head.contains("line skip: 0\n") && head.contains("byte skip: 0\n"))
    assert_eq(output.values, [1.0, 3.0])
  }
}

///|
test "ordinary skips count LF and CRLF after attached header" {
  let input = b"NRRD0005\r\ntype: uint8\r\ndimension: 1\r\nsizes: 2\r\nencoding: raw\r\nline skip: 2\r\nbyte skip: 2\r\n\r\nA\r\nlonger\nXY\x11\x22tail"
  let (read, body) = header_and_body(input)
  assert_eq(@moon-nrrd.decode_data(body, read), [17.0, 34.0])
  let ascii = skip_header(
    "ascii", "2", "line skip: 1\nbyte skip: 2\ndata file: words.txt\n",
  )
  assert_eq(@moon-nrrd.decode_data(b"first\r\nxx1 2", ascii), [1.0, 2.0])
  let trailing = Ok(@moon-nrrd.decode_data(b"first\r\nxx1 2 tail", ascii)) catch {
    error => Err(error)
  }
  assert_true(trailing is Err(_))
}

///|
test "ASCII file reads stop after the declared values in both single-file layouts" {
  for
    (fields, prefix) in [
      ("", ""),
      ("line skip: 1\nbyte skip: 2\n", "first\nAA"),
    ] {
    let attached = skip_header("ascii", "2", fields)
    let detached = { ..attached, data_file: Some("sample.txt"), }
    for tail in [" tail", " 99", " \n"] {
      let body = prefix + "10 20" + tail
      let file = @moon-nrrd.ascii_to_bytes(
        @moon-nrrd.format_header(attached) + "\n" + body,
      )
      let (h, attached_body) = header_and_body(file)
      assert_eq(@moon-nrrd.read_data(attached_body, h), [10.0, 20.0])
      assert_eq(
        @moon-nrrd.read_data(@moon-nrrd.ascii_to_bytes(body), detached),
        [10.0, 20.0],
      )
    }
    for invalid in ["10 bad 20", "10", "10 20tail"] {
      let body = @moon-nrrd.ascii_to_bytes(prefix + invalid)
      let result = Ok(@moon-nrrd.read_data(body, detached)) catch {
        error => Err(error)
      }
      assert_true(result is Err(_))
    }
    let trailing = @moon-nrrd.ascii_to_bytes(prefix + "10 20 99")
    let exact = Ok(@moon-nrrd.decode_data(trailing, detached)) catch {
      error => Err(error)
    }
    assert_true(exact is Err(_))
  }
}

///|
test "native 64-bit ASCII readers accept file trailers and keep strict payload decoding" {
  for
    (fields, prefix) in [
      ("", ""),
      ("line skip: 1\nbyte skip: 2\n", "first\r\nAA"),
    ] {
    let header = skip_header("ascii", "2", fields, kind="int64")
    let unsigned = {
      ..header,
      type_name: "uint64",
      data_file: Some("values.txt"),
    }
    let signed_values = "-9223372036854775808 9007199254740993"
    let unsigned_values = "9007199254740993 18446744073709551615"
    for trailer in [" tail", " 17"] {
      let signed_body = @moon-nrrd.ascii_to_bytes(
        prefix + signed_values + trailer,
      )
      let unsigned_body = @moon-nrrd.ascii_to_bytes(
        prefix + unsigned_values + trailer,
      )
      assert_eq(@moon-nrrd.read_int64(signed_body, header), [
        -9223372036854775807L - 1L,
        9007199254740993L,
      ])
      assert_eq(@moon-nrrd.read_uint64(unsigned_body, unsigned), [
        9007199254740993UL, 18446744073709551615UL,
      ])
      let strict_signed = Ok(@moon-nrrd.decode_int64(signed_body, header)) catch {
        error => Err(error)
      }
      let strict_unsigned = Ok(
        @moon-nrrd.decode_uint64(unsigned_body, unsigned),
      ) catch {
        error => Err(error)
      }
      assert_true(strict_signed is Err(_) && strict_unsigned is Err(_))
    }
    for invalid in ["10 bad 20", "10"] {
      let body = @moon-nrrd.ascii_to_bytes(prefix + invalid)
      let signed_result = Ok(@moon-nrrd.read_int64(body, header)) catch {
        error => Err(error)
      }
      let unsigned_result = Ok(@moon-nrrd.read_uint64(body, unsigned)) catch {
        error => Err(error)
      }
      assert_true(signed_result is Err(_) && unsigned_result is Err(_))
    }
  }
}

///|
test "raw LIST and sequence skip at each file and distinguish trailers from shard size errors" {
  let values = [10.0, 11.0, 20.0, 21.0]
  let shards = [b"short\nAB\x0a\x0b", b"second longer\r\nCD\x14\x15"]
  for desc in ["LIST\na.raw\nb.raw", "part%d.raw 0 1 1"] {
    let hdr = skip_header(
      "raw",
      "2 2",
      "line skip: 1\nbyte skip: 2\ndata file: \{desc}\n",
    )
    let compact = @moon-nrrd.reassemble_multi_file_data(shards, hdr)
    assert_eq(compact, b"\x0a\x0b\x14\x15")
    assert_eq(@moon-nrrd.decode_data(compact, hdr), values)
    let trailers = [
      b"short\nAB\x0a\x0bEND", b"second longer\r\nCD\x14\x15padding",
    ]
    assert_eq(@moon-nrrd.read_multi_file_data(trailers, hdr), compact)
    let exact = Ok(@moon-nrrd.reassemble_multi_file_data(trailers, hdr)) catch {
      error => Err(error)
    }
    assert_true(exact is Err(_))
    let (head, out) = @moon-nrrd.assemble_multi_file(
      hdr,
      @moon-nrrd.encode_data(values, hdr),
    )
    let (reread, _) = header_and_body(head)
    assert_eq(reread.line_skip, 1)
    assert_eq(reread.byte_skip, 2)
    assert_eq(out.map(file => file.1), [
      b"\n\x00\x00\x0a\x0b", b"\n\x00\x00\x14\x15",
    ])
    let compact = @moon-nrrd.read_multi_file_data(
      out.map(file => file.1),
      reread,
    )
    assert_eq(@moon-nrrd.decode_data(compact, reread), values)
  }
}

///|
test "ASCII LIST and sequence apply skips only once and preserve token boundaries" {
  for desc in ["LIST\na.txt\nb.txt", "part%d.txt 0 1 1"] {
    let hdr = skip_header(
      "ascii",
      "2 2",
      "line skip: 1\nbyte skip: 2\ndata file: \{desc}\n",
    )
    let raw = [b"intro\r\nAA10 11 ignore", b"another line\nBB20 21 suffix"]
    let compact = @moon-nrrd.read_multi_file_data(raw, hdr)
    assert_eq(compact, b"10 11 20 21")
    assert_eq(@moon-nrrd.decode_data(compact, hdr), [10.0, 11.0, 20.0, 21.0])
    let exact = Ok(@moon-nrrd.reassemble_multi_file_data(raw, hdr)) catch {
      error => Err(error)
    }
    assert_true(exact is Err(_))
    let truncated = Ok(
      @moon-nrrd.read_multi_file_data([b"intro\nAB10", raw[1]], hdr),
    ) catch {
      error => Err(error)
    }
    assert_true(truncated is Err(_))
    let (_, files) = @moon-nrrd.assemble_multi_file(hdr, b"10 11 20 21")
    assert_eq(files.map(item => item.1), [
      b"\n\x00\x0010 11", b"\n\x00\x0020 21",
    ])
    let packed = @moon-nrrd.reassemble_multi_file_data(
      files.map(item => item.1),
      hdr,
    )
    assert_eq(packed, compact)
  }
}

///|
test "raw EOF positioning on block shards uses block width and ignores line count" {
  let hdr = skip_header(
    "raw",
    "1 2",
    "block size: 3\nline skip: 1\nbyte skip: -1\ndata file: LIST\na.raw\nb.raw\n",
    kind="block",
  )
  let chunks = [b"x\x00\x7f\xff", b"long prefix without newline\x10\x20\x30"]
  let data = @moon-nrrd.read_multi_file_data(chunks, hdr)
  assert_eq(data, b"\x00\x7f\xff\x10\x20\x30")
  let blocks = [b"\x00\x7f\xff", b"\x10\x20\x30"]
  assert_eq(@moon-nrrd.decode_block(data, hdr), blocks)
  let (head, files) = @moon-nrrd.assemble_multi_file(
    hdr,
    @moon-nrrd.encode_block(blocks, hdr),
  )
  let (read, _) = header_and_body(head)
  assert_eq(read.byte_skip, -1)
  assert_eq(read.line_skip, 1)
  assert_eq(files.map(item => item.1), [b"\n\x00\x7f\xff", b"\n\x10\x20\x30"])
  let joined = @moon-nrrd.reassemble_multi_file_data(
    files.map(item => item.1),
    read,
  )
  assert_eq(@moon-nrrd.decode_block(joined, read), blocks)

  let single = {
    ..hdr,
    dimension: 1,
    sizes: [1],
    data_file: None,
    list_filenames: None,
  }
  assert_eq(@moon-nrrd.decode_block(chunks[0], single), [blocks[0]])
  let (read, body) = header_and_body(
    @moon-nrrd.assemble_attached_blocks(single, [blocks[0]]),
  )
  assert_eq(body, b"\n\x00\x7f\xff")
  assert_eq(@moon-nrrd.decode_block(body, read), [blocks[0]])
}

///|
test "raw EOF positioning selects the native signed and unsigned 64-bit payload" {
  let signed = skip_header(
    "raw",
    "2",
    "endian: big\nline skip: 2\nbyte skip: -1\n",
    kind="int64",
  )
  let pair = [-9223372036854775807L - 1L, 9007199254740993L]
  let compact = @moon-nrrd.encode_int64(pair, signed)
  let (read, body) = header_and_body(
    @moon-nrrd.assemble_attached_payload(signed, compact),
  )
  assert_eq(read.line_skip, 2)
  assert_eq(read.byte_skip, -1)
  assert_eq(body[:2].to_owned(), b"\n\n")
  assert_eq(@moon-nrrd.decode_int64(body, read), pair)

  let unsigned = { ..signed, type_name: "uint64", data_file: Some("data.raw"), }
  let values = [9007199254740993UL, 18446744073709551615UL]
  let (head, body) = @moon-nrrd.assemble_detached_payload(
    unsigned,
    @moon-nrrd.encode_uint64(values, unsigned),
  )
  let (read, _) = header_and_body(head)
  assert_eq(@moon-nrrd.decode_uint64(body, read), values)

  let series = { ..unsigned, data_file: Some("a%d.raw 0 1 1"), }
  let chunks = [
    b"WW\x00\x20\x00\x00\x00\x00\x00\x01", b"prefix\xff\xff\xff\xff\xff\xff\xff\xff",
  ]
  let data = @moon-nrrd.read_multi_file_data(chunks, series)
  assert_eq(@moon-nrrd.decode_uint64(data, series), values)
}

///|
test "skip validation rejects invalid headers, truncation, and oversized output padding" {
  for
    (enc, fields) in [
      ("raw", "line skip: -1\n"),
      ("raw", "byte skip: -2\n"),
      ("ascii", "byte skip: -1\n"),
    ] {
    let result = Ok(skip_header(enc, "2", fields)) catch { error => Err(error) }
    assert_true(result is Err(_))
  }
  for
    (fields, bytes) in [
      ("line skip: 2\n", b"one\r\npart"),
      ("line skip: 1\nbyte skip: 3\n", b"line\nAB"),
      ("byte skip: 1\n", b"Ax"),
      ("byte skip: -1\n", b"x"),
    ] {
    let h = skip_header("raw", "2", fields)
    let result = Ok(@moon-nrrd.decode_data(bytes, h)) catch {
      error => Err(error)
    }
    assert_true(result is Err(_))
  }
  let h = skip_header(
    "raw", "2", "line skip: 1\nbyte skip: -1\ndata file: LIST\nx\ny\n",
  )
  let result = Ok(@moon-nrrd.read_multi_file_data([b"", b"prefixx"], h)) catch {
    error => Err(error)
  }
  assert_true(
    result is Err(@moon-nrrd.NrrdError(message)) &&
    message.contains("data file 'x'"),
  )
  let h = { ..h, byte_skip: 16777216, line_skip: 0, }
  let result = Ok(@moon-nrrd.assemble_multi_file(h, b"\x00\xff")) catch {
    error => Err(error)
  }
  assert_true(
    result is Err(@moon-nrrd.NrrdError(message)) && message.contains("padding"),
  )
}
