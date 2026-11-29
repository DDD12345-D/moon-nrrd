///| Generate synthetic detached NRRD fixtures for independent readers.

///| Usage: moon run --target js cmd/multi-file-probe -- <output-directory> [skip|crop|metadata|hex|gzip|bzip2]

///|
extern "js" fn set_exit_code(code : Int32) -> Unit =
  #| (code) => { globalThis.process.exitCode = code }

///|
fn write_example(
  directory : String,
  name : String,
  header : @nrrd.NrrdHeader,
  payload : Bytes,
) -> Unit raise {
  let (head, files) = @nrrd.assemble_multi_file(header, payload)
  for file in files {
    @fs.write_bytes_to_file("\{directory}/\{file.0}", file.1)
  }
  @fs.write_bytes_to_file("\{directory}/\{name}", head)
  println("\{name}: \{files.length()} shards")
}

///|
fn generate(directory : String) -> Unit raise {
  let block = @nrrd.parse_header(
    "NRRD0005\ntype: block\nblock size: 3\ndimension: 2\nsizes: 1 2\nencoding: raw\nendian: little\nsource :=demo\n# block order\ndata file: LIST\nblock0.raw\nblock1.raw\n",
  )
  write_example(
    directory,
    "block-list.nhdr",
    block,
    @nrrd.encode_block([b"\x00\x7f\xff", b"\x10\x20\x30"], block),
  )
  let signed = @nrrd.parse_header(
    "NRRD0005\ntype: int64\ndimension: 2\nsizes: 2 2\nencoding: raw\nendian: big\ndata file: signed%03d.raw -1 2 2\n",
  )
  write_example(
    directory,
    "signed-series.nhdr",
    signed,
    @nrrd.encode_int64(
      [-9223372036854775807L - 1L, 9007199254740993L, -1L, 9223372036854775807L],
      signed,
    ),
  )
  let unsigned = @nrrd.parse_header(
    "NRRD0005\ntype: uint64\ndimension: 2\nsizes: 2 2\nencoding: raw\nendian: big\ndata file: unsigned%02d.raw 5 0 -3 1\n",
  )
  write_example(
    directory,
    "unsigned-series.nhdr",
    unsigned,
    @nrrd.encode_uint64(
      [0UL, 9007199254740993UL, 18446744073709551614UL, 18446744073709551615UL],
      unsigned,
    ),
  )
  let ascii = @nrrd.parse_header(
    "NRRD0005\ntype: uint8\ndimension: 2\nsizes: 2 4\nencoding: ascii\ndata file: LIST 2\nascii0.txt\nascii1.txt\n",
  )
  write_example(directory, "ascii-list.nhdr", ascii, b"0\t1 2\n3 4 5 6 7")
  let one_dim = @nrrd.parse_header(
    "NRRD0005\ntype: uint8\ndimension: 1\nsizes: 2\nencoding: raw\ndata file: LIST\none0.raw\none1.raw\n",
  )
  write_example(directory, "one-dimensional-list.nhdr", one_dim, b"\x00\xff")
}

///|
fn generate_skips(directory : String) -> Unit raise {
  let prefix = "NRRD0005\ntype: uint8\ndimension: 1\nsizes: 2\n"
  let positive = "line skip: 1\nbyte skip: 2\n"
  let attached = @nrrd.parse_header(prefix + "encoding: raw\n" + positive)
  @fs.write_bytes_to_file(
    "\{directory}/skip-attached.nrrd",
    @nrrd.assemble_attached(attached, [10.0, 20.0]),
  )
  let detached = @nrrd.parse_header(
    prefix + "encoding: ascii\n" + positive + "data file: skip-single.txt\n",
  )
  let (head, data) = @nrrd.assemble_detached(detached, [10.0, 20.0])
  @fs.write_bytes_to_file("\{directory}/skip-detached.nhdr", head)
  @fs.write_bytes_to_file("\{directory}/skip-single.txt", data)
  let shape = "NRRD0005\ntype: uint8\ndimension: 2\nsizes: 2 2\n"
  let list = @nrrd.parse_header(
    shape +
    "encoding: raw\n" +
    positive +
    "data file: LIST\nskip-a.raw\nskip-b.raw\n",
  )
  let values = [10.0, 11.0, 20.0, 21.0]
  write_example(
    directory,
    "skip-list.nhdr",
    list,
    @nrrd.encode_data(values, list),
  )
  let series = @nrrd.parse_header(
    shape +
    "encoding: ascii\n" +
    positive +
    "data file: skip-series%d.txt 0 1 1\n",
  )
  write_example(
    directory,
    "skip-series.nhdr",
    series,
    @nrrd.encode_data(values, series),
  )
  let block = @nrrd.parse_header(
    "NRRD0005\ntype: block\nblock size: 3\ndimension: 2\nsizes: 1 2\nencoding: raw\nendian: little\nline skip: 1\nbyte skip: -1\ndata file: LIST\nskip-block0.raw\nskip-block1.raw\n",
  )
  write_example(
    directory,
    "skip-block.nhdr",
    block,
    @nrrd.encode_block([b"\x00\x7f\xff", b"\x10\x20\x30"], block),
  )
}

///|
fn generate_mode(directory : String, mode : String?) -> Unit raise {
  match mode {
    Some("skip") => generate_skips(directory)
    Some("crop") => generate_typed_crops(directory)
    Some("metadata") => generate_standard_metadata(directory)
    Some("hex") => generate_hex(directory)
    Some("gzip") => generate_gzip(directory)
    Some("bzip2") => generate_bzip2(directory)
    _ => generate(directory)
  }
}

///|
fn main {
  let args = @env.args()
  match (args.get(2), args.get(3)) {
    (Some(directory), mode) if mode is None ||
      mode == Some("skip") ||
      mode == Some("crop") ||
      mode == Some("metadata") ||
      mode == Some("hex") ||
      mode == Some("gzip") ||
      mode == Some("bzip2") =>
      generate_mode(directory, mode) catch {
        error => {
          eprintln("multi-file-probe: \{error}")
          set_exit_code(1)
        }
      }
    _ => {
      eprintln(
        "usage: multi-file-probe <output-directory> [skip|crop|metadata|hex|gzip|bzip2]",
      )
      set_exit_code(2)
    }
  }
}
