///| Case 1 + Case 2 evidence probe (11/23 初审补正).
///| Usage: moon run cmd/case-probe
///| Prints the synthetic construction, decoded values, write-back
///| output and field-by-field comparison for both cases, plus the
///| five block error cases (public API + actual message). No file
///| IO; all data is synthetic. Exit codes: 0 = success, 1 = internal
///| failure (assertion), 2 = usage.

extern "js" fn set_exit_code(code : Int) -> Unit =
  #| (code) => { globalThis.process.exitCode = code }

fn hex_digit(v : Int) -> Char {
  if v < 10 {
    (48 + v).unsafe_to_char()
  } else {
    (65 + v - 10).unsafe_to_char()
  }
}

fn b_hex(b : Bytes) -> String {
  let out = StringBuilder()
  for i = 0; i < b.length(); i = i + 1 {
    let v = b[i].to_int()
    out.write_char(hex_digit(v / 16))
    out.write_char(hex_digit(v % 16))
    if i + 1 < b.length() {
      out.write_char(' ')
    }
  }
  out.to_string()
}

fn bytes_cat(a : Bytes, b : Bytes) -> Bytes {
  let n = a.length()
  let out = Array::make(n + b.length(), b'\x00')
  for i = 0; i < n; i = i + 1 {
    out[i] = a[i]
  }
  for i = 0; i < b.length(); i = i + 1 {
    out[n + i] = b[i]
  }
  Bytes::from_array(out)
}

fn join2(a : String, b : String) -> String {
  "\{a}\n\{b}"
}

fn main raise {
  println("========== 案例 1：block 定长往返 ==========")
  let hdr1 = "NRRD0005\ntype: block\nblock size: 3\ndimension: 1\nsizes: 2\nencoding: raw"
  let payload1 = Bytes::from_array([
    b'\x00',
    b'\x7F',
    b'\xFF',
    b'\x10',
    b'\x20',
    b'\x30',
  ])
  println("--- 输入头（合成）---")
  println(hdr1)
  println("--- 载荷（hex）---")
  println(b_hex(payload1))
  let file1 = bytes_cat(@nrrd.ascii_to_bytes(hdr1 + "\n\n"), payload1)
  let (hb1, body1) = @nrrd.split_header_body(file1)
  let h1 = @nrrd.parse_header(@nrrd.bytes_to_ascii(hb1))
  let blocks = @nrrd.decode_block(body1, h1)
  println("--- 解码结果：\{blocks.length()} 个元素 ---")
  for i = 0; i < blocks.length(); i = i + 1 {
    println("element[\{i}] = \{b_hex(blocks[i])} (\{blocks[i].length()} bytes)")
  }
  let out1 = @nrrd.assemble_attached_blocks(h1, blocks)
  let (hb1b, body1b) = @nrrd.split_header_body(out1)
  let h1b = @nrrd.parse_header(@nrrd.bytes_to_ascii(hb1b))
  let blocks2 = @nrrd.decode_block(body1b, h1b)
  println("--- 写回后头（canonical）---")
  println(@nrrd.format_header(h1b))
  println("--- 写回载荷（hex）---")
  println(b_hex(body1b))
  let mut ok = true
  if !(h1b.block_size == Some(3)) {
    ok = false
  }
  if !(b_hex(body1b) == b_hex(payload1)) {
    ok = false
  }
  if !(blocks2.length() == 2) {
    ok = false
  }
  if !((b_hex(blocks2[0]) == "00 7F FF") && (b_hex(blocks2[1]) == "10 20 30")) {
    ok = false
  }
  println("--- 逐项比对：块长 Some(3)、顺序、六个字节 ---")
  if ok {
    println("RESULT: PASS (block size, order and all 6 payload bytes identical)")
  } else {
    println("RESULT: FAIL")
    set_exit_code(1)
    return
  }
  println("")
  println("--- 错误用例（公开 API / 实际错误消息）---")
  println("[1] 缺块长  parse_header:")
  let mut m = ""
  try {
    let _unused = @nrrd.parse_header("NRRD0005\ntype: block\ndimension: 1\nsizes: 2\nencoding: raw")
  } catch {
    @nrrd.NrrdError(e) => m = e
  }
  println(m)
  println("[2] 零块长  parse_header:")
  m = ""
  try {
    let _unused = @nrrd.parse_header(
      "NRRD0005\ntype: block\nblock size: 0\ndimension: 1\nsizes: 2\nencoding: raw",
    )
  } catch {
    @nrrd.NrrdError(e) => m = e
  }
  println(m)
  println("[3] 负块长  parse_header:")
  m = ""
  try {
    let _unused = @nrrd.parse_header(
      "NRRD0005\ntype: block\nblock size: -3\ndimension: 1\nsizes: 2\nencoding: raw",
    )
  } catch {
    @nrrd.NrrdError(e) => m = e
  }
  println(m)
  println("[4] 载荷不足  decode_block:")
  m = ""
  try {
    let h = @nrrd.parse_header(hdr1)
    let short = Bytes::from_array([b'\x00', b'\x7F', b'\xFF', b'\x10', b'\x20'])
    let _unused = @nrrd.decode_block(short, h)
  } catch {
    @nrrd.NrrdError(e) => m = e
  }
  println(m)
  println("[5] ASCII 不兼容  parse_header / decode_block:")
  m = ""
  try {
    let _unused = @nrrd.parse_header(
      "NRRD0005\ntype: block\nblock size: 3\ndimension: 1\nsizes: 2\nencoding: ascii",
    )
  } catch {
    @nrrd.NrrdError(e) => m = e
  }
  println(m)
  println("")
  println("========== 案例 2：元数据往返 + 裁剪 ==========")
  let hdr2 = join2(
    join2(
      join2(
        join2(
          join2(
            join2(
              join2(
                join2(
                  join2(
                    join2(
                      join2(
                        join2(
                          join2("NRRD0005", "# synthetic metadata round-trip case"),
                          "type: uint8",
                        ),
                        "dimension: 2",
                      ),
                      "sizes: 3 2",
                    ),
                    "encoding: raw",
                  ),
                  "space dimension: 2",
                ),
                "space origin: (10,20)",
              ),
              "space directions: (2,0) (0,3)",
            ),
            "labels: \"i\" \"j\"",
          ),
          "centers: node cell",
        ),
        "sample units: gray",
      ),
      "measurement frame: (1,0) (0,1)",
    ),
    "synthetic:=round-trip case\n# second comment",
  )
  let payload2 = Bytes::from_array([
    b'\x00',
    b'\x01',
    b'\x02',
    b'\x03',
    b'\x04',
    b'\x05',
  ])
  println("--- 输入头（合成）---")
  println(hdr2)
  println("--- 载荷（hex，3x2 uint8 轴 0 最快）---")
  println(b_hex(payload2))
  let file2 = bytes_cat(@nrrd.ascii_to_bytes(hdr2 + "\n\n"), payload2)
  let (hb2, body2) = @nrrd.split_header_body(file2)
  let h2 = @nrrd.parse_header(@nrrd.bytes_to_ascii(hb2))
  let vals = @nrrd.decode_data(body2, h2)
  println("--- 解析字段 ---")
  println("type=\{h2.type_name} dimension=\{h2.dimension} sizes=\{h2.sizes[0]} \{h2.sizes[1]}")
  println("space dimension=\{h2.space_dimension.unwrap()}")
  println("space origin=\{h2.space_origin.unwrap()[0]},\{h2.space_origin.unwrap()[1]}")
  println("labels=\{h2.labels.unwrap()[0]},\{h2.labels.unwrap()[1]}")
  println("centers=\{h2.centers.unwrap()[0]},\{h2.centers.unwrap()[1]}")
  println("sample units=\{h2.sample_units.unwrap()}")
  println(
    "measurement frame=\{h2.measurement_frame.unwrap()[0][0]},\{h2.measurement_frame.unwrap()[0][1]} \{h2.measurement_frame.unwrap()[1][0]},\{h2.measurement_frame.unwrap()[1][1]}",
  )
  println("keyvals[0]=\{h2.keyvals.unwrap()[0].0} := \{h2.keyvals.unwrap()[0].1}")
  println("comments[0]=\{h2.comments.unwrap()[0]}")
  println("comments[1]=\{h2.comments.unwrap()[1]}")
  println("values=\{vals[0]} \{vals[1]} \{vals[2]} \{vals[3]} \{vals[4]} \{vals[5]}")
  let out2 = @nrrd.assemble_attached(h2, vals)
  let (hb2b, body2b) = @nrrd.split_header_body(out2)
  let h2b = @nrrd.parse_header(@nrrd.bytes_to_ascii(hb2b))
  println("--- 写回后头（canonical，字段序可与输入不同）---")
  println(@nrrd.format_header(h2b))
  println("--- 写回载荷（hex）---")
  println(b_hex(body2b))
  println("--- 逐项比对（注释单列）---")
  let mut ok2 = true
  if !(h2b.labels == h2.labels && h2b.centers == h2.centers) {
    ok2 = false
    println("labels/centers: MISMATCH")
  } else {
    println("labels/centers: MATCH (parsed values)")
  }
  if !(h2b.sample_units == h2.sample_units) {
    ok2 = false
    println("sample units: MISMATCH")
  } else {
    println("sample units: MATCH")
  }
  if !(h2b.measurement_frame == h2.measurement_frame) {
    ok2 = false
    println("measurement frame: MISMATCH")
  } else {
    println("measurement frame: MATCH (parsed values)")
  }
  if !(h2b.keyvals == h2.keyvals) {
    ok2 = false
    println("keyvals: MISMATCH")
  } else {
    println("keyvals: MATCH (decoded key/value)")
  }
  if !(h2b.comments == h2.comments) {
    ok2 = false
    println("comments: MISMATCH")
  } else {
    println("comments: MATCH (raw-line content; header position not preserved)")
  }
  if !(b_hex(body2b) == b_hex(payload2)) {
    ok2 = false
    println("payload: MISMATCH")
  } else {
    println("payload: MATCH (raw bytes)")
  }
  if !ok2 {
    println("RESULT: FAIL")
    set_exit_code(1)
    return
  }
  let d = @nrrd.NrrdData::{ header: h2, values: vals }
  let c = @nrrd.crop_data(d, [1, 0], [2, 2])
  println("--- 裁剪 (start=(1,0), size=2x2) ---")
  println("values = \{c.values[0]} \{c.values[1]} \{c.values[2]} \{c.values[3]}")
  println("origin = \{c.header.space_origin.unwrap()[0]},\{c.header.space_origin.unwrap()[1]}")
  println(@nrrd.format_header(c.header))
  let s = @nrrd.slice_data(c, 0, 1)
  println("--- 切片 (axis=0, index=1)：被移除轴的字段与剩余轴对应 ---")
  println("values = \{s.values[0]} \{s.values[1]}")
  println("labels = \{s.header.labels.unwrap()[0]} (轴 0 的 \"i\" 随轴移除)")
  println("centers = \{s.header.centers.unwrap()[0]} (轴 0 的 \"node\" 随轴移除)")
  println("origin = \{s.header.space_origin.unwrap()[0]},\{s.header.space_origin.unwrap()[1]}")
  println(@nrrd.format_header(s.header))
  println("RESULT: PASS")
}
