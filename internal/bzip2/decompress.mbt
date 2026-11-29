// Adapted from bikallem/compress v0.3.4 (Apache-2.0). See NOTICE.md.

///|
/// Performs inverse Burrows-Wheeler Transform.
/// Builds LF mapping in-place: tt[i] = (lf[i] << 8) | byte_value,
/// then walks the merged array to produce the output.
fn inverse_bwt(
  data : FixedArray[Int32],
  length : Int32,
  orig_ptr : Int32,
) -> Bytes {
  // Count occurrences of each byte value
  let counts = FixedArray::make(256, 0)
  for i in 0..<length {
    counts.unsafe_set(
      data.unsafe_get(i),
      counts.unsafe_get(data.unsafe_get(i)) + 1,
    )
  }
  // Compute cumulative counts (starting positions in F column)
  let cum = FixedArray::make(256, 0)
  for i = 0, total = 0; i < 256; i = i + 1 {
    cum.unsafe_set(i, total)
    continue i + 1, total + counts.unsafe_get(i)
  }
  // Build merged TT in-place: tt[i] = (lf_pos << 8) | byte_value
  // This avoids allocating separate lf and tt_merged arrays.
  let occ = FixedArray::make(256, 0)
  for i in 0..<length {
    let c = data.unsafe_get(i)
    let lf_pos = cum.unsafe_get(c) + occ.unsafe_get(c)
    occ.unsafe_set(c, occ.unsafe_get(c) + 1)
    data.unsafe_set(i, (lf_pos << 8) | c)
  }
  // Walk the merged TT to produce output
  let output = FixedArray::make(length, b'\x00')
  let mut pos = orig_ptr
  for i = length - 1; i >= 0; i = i - 1 {
    let entry = data.unsafe_get(pos)
    output.unsafe_set(i, (entry & 0xFF).to_byte())
    pos = entry >> 8
  }
  output.unsafe_reinterpret_as_bytes()
}

///|
/// Expand the first run-length encoding in bounded chunks. The BZh block
/// size bounds the transformed bytes, not the number of expanded bytes.
priv struct BlockOutput {
  encoded : Bytes
  mut at : Int32
  mut remaining : Int32
  mut byte : Byte
  mut crc : UInt32
}

///|
fn BlockOutput::new(encoded : Bytes) -> BlockOutput {
  { encoded, at: 0, remaining: 0, byte: b'\x00', crc: 0xffffffffU, }
}

///|
fn BlockOutput::done(self : BlockOutput) -> Bool {
  self.remaining == 0 && self.at == self.encoded.length()
}

///|
fn BlockOutput::read(
  self : BlockOutput,
  destination : FixedArray[Byte],
) -> Int32 raise Bzip2Error {
  let mut written = 0
  while written < destination.length() && !self.done() {
    if self.remaining == 0 {
      let byte = self.encoded[self.at]
      self.at += 1
      let mut run = 1
      while run < 4 &&
            self.at < self.encoded.length() &&
            self.encoded[self.at] == byte {
        self.at += 1
        run += 1
      }
      if run == 4 {
        if self.at == self.encoded.length() {
          raise Bzip2Error::CorruptData("unexpected end of RLE1 data")
        }
        run += self.encoded[self.at].to_int()
        self.at += 1
      }
      self.byte = byte
      self.remaining = run
    }
    let n = self.remaining.min(destination.length() - written)
    let byte = self.byte
    for i in written..<(written + n) {
      destination[i] = byte
      let index = ((self.crc >> 24) ^ byte.to_uint()) & 0xffU
      self.crc = (self.crc << 8) ^ bzip2_crc_table[index.reinterpret_as_int()]
    }
    self.remaining -= n
    written += n
  }
  written
}

///|
/// bzip2 CRC-32 (non-reflected polynomial 0x04C11DB7).
let bzip2_crc_table : FixedArray[UInt32] = {
  let t = FixedArray::make(256, 0U)
  for i in 0..<256 {
    let mut crc = i.reinterpret_as_uint() << 24
    for _ in 0..<8 {
      if (crc & 0x80000000U) != 0U {
        crc = (crc << 1) ^ 0x04C11DB7U
      } else {
        crc = crc << 1
      }
    }
    t.unsafe_set(i, crc)
  }
  t
}
