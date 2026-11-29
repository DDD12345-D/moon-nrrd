///| G1 probe self-checks (header splitting/parsing on synthetic input).
test "ascii bytes helper roundtrip" {
  let text = "NRRD0005\ntype: int16\n\n"
  let data = @moon-nrrd.ascii_to_bytes(text)
  assert_true(data.length() == text.length(), msg="len \{data.length()} vs \{text.length()}")
  assert_true(data[0] == b'N', msg="data[0]=\{data[0].to_int()}")
  assert_true(data[8] == b'\n', msg="data[8]=\{data[8].to_int()}")
  assert_true(@moon-nrrd.bytes_to_ascii(data) == text, msg="roundtrip")
}

///|
test "split and parse a minimal header" {
  let text = "NRRD0005\ntype: int16\ndimension: 3\nsizes: 2 3 4\nencoding: raw\nendian: little\n\n"
  let data = @moon-nrrd.ascii_to_bytes(text)
  let (hbytes, bbytes) = @moon-nrrd.split_header_body(data)
  let htext = @moon-nrrd.bytes_to_ascii(hbytes)
  assert_true(htext.has_prefix("NRRD"), msg="header text: [\{htext}]")
  let h = @moon-nrrd.parse_header(htext)
  assert_true(h.dimension == 3, msg="dimension")
  assert_true(h.sizes[0] == 2 && h.sizes[1] == 3 && h.sizes[2] == 4, msg="sizes")
  assert_true(h.type_name == "int16", msg="type")
  assert_true(h.encoding == "raw", msg="encoding")
  assert_true(h.endian == Some("little"), msg="endian")
  assert_true(bbytes.length() == 0, msg="body should be empty")
}

///| CRLF terminators must work too.
test "split and parse a CRLF header" {
  let text = "NRRD0005\r\ntype: float\r\ndimension: 1\r\nsizes: 4\r\nencoding: ascii\r\n\r\n1 2 3 4"
  let data = @moon-nrrd.ascii_to_bytes(text)
  let (hbytes, bbytes) = @moon-nrrd.split_header_body(data)
  let h = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(hbytes))
  assert_true(h.type_name == "float", msg="type")
  assert_true(h.encoding == "ascii", msg="encoding")
  assert_true(h.endian == None, msg="endian should be absent")
  assert_true(@moon-nrrd.bytes_to_ascii(bbytes) == "1 2 3 4", msg="body: [\{@moon-nrrd.bytes_to_ascii(bbytes)}]")
}

///| Detached header: blank line then nothing; key:=value pairs ignored.
test "parse header with key-value pairs and comments" {
  let text = "NRRD0005\n# a comment\nfoo:=bar\ntype: short\ndimension: 1\nsizes: 3\nencoding: ascii\n\n"
  let (hbytes, _) = @moon-nrrd.split_header_body(@moon-nrrd.ascii_to_bytes(text))
  let h = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(hbytes))
  assert_true(h.type_name == "int16", msg="alias short -> int16")
  assert_true(h.encoding == "ascii", msg="encoding")
}

///|
test "space directions require the complete lowercase none token" {
  let prefix = "NRRD0005\ntype: uint8\ndimension: 2\nsizes: 1 1\nencoding: ascii\nspace dimension: 1\n"
  for desc in ["nope (1)", "None (1)", "NONE (1)", "noneextra (1)", "n o n e (1)", "none(1)"] {
    let result = Ok(@moon-nrrd.parse_header(prefix + "space directions: " + desc)) catch {
      error => Err(error)
    }
    assert_true(
      result is Err(@moon-nrrd.NrrdError(message)) && message.contains("space directions"),
      msg=desc,
    )
  }
  for (desc, directions) in [
    ("none\t(1)", [None, Some([1.0])]),
    ("(1) none", [Some([1.0]), None]),
  ] {
    let h = @moon-nrrd.parse_header(prefix + "space directions: " + desc)
    assert_eq(h.space_directions, directions)
    let reread = @moon-nrrd.parse_header(@moon-nrrd.format_header(h))
    assert_eq(reread.space_directions, directions)
  }
}

///|
test "NRRD type aliases decode the same values as their canonical types" {
  for (canonical, aliases) in [
    ("int8", ["signed char", "int8", "int8_t"]),
    ("uint8", ["uchar", "unsigned char", "uint8", "uint8_t"]),
    ("int16", ["short", "short int", "signed short", "signed short int", "int16", "int16_t"]),
    ("uint16", ["ushort", "unsigned short", "unsigned short int", "uint16", "uint16_t"]),
    ("int32", ["int", "signed int", "int32", "int32_t"]),
    ("uint32", ["uint", "unsigned int", "uint32", "uint32_t"]),
    ("int64", ["longlong", "long long", "long long int", "signed long long", "signed long long int", "int64", "int64_t"]),
    ("uint64", ["ulonglong", "unsigned long long", "unsigned long long int", "uint64", "uint64_t"]),
    ("float", ["float"]),
    ("double", ["double"]),
  ] {
    for spelling in aliases {
      let file = @moon-nrrd.ascii_to_bytes(
        "NRRD0005\ntype: \{spelling}\ndimension: 1\nsizes: 1\nencoding: ascii\n\n42\n",
      )
      let (head, body) = @moon-nrrd.split_header_body(file)
      let h = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(head))
      assert_eq(h.type_name, canonical, msg=spelling)
      match canonical {
        "int64" => assert_eq(@moon-nrrd.read_int64(body, h), [42L], msg=spelling)
        "uint64" => assert_eq(@moon-nrrd.read_uint64(body, h), [42UL], msg=spelling)
        _ => assert_eq(@moon-nrrd.read_data(body, h), [42.0], msg=spelling)
      }
    }
  }
  let h = @moon-nrrd.parse_header(
    "NRRD0005\ntype: block\nblock size: 1\ndimension: 1\nsizes: 1\nencoding: raw\n",
  )
  assert_eq(h.type_name, "block")
  assert_eq(@moon-nrrd.read_block(b"\x2a", h), [b"\x2a"])
}
