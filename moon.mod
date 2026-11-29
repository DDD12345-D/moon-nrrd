// Learn more about moon.mod configuration:
// https://docs.moonbitlang.com/en/latest/toolchain/moon/module.html
//
// To add a dependency, run this command in your terminal:
//   moon add moonbitlang/x
//
// Or manually declare it in `import`, for example:
// import {
//   "moonbitlang/x@0.4.6",
// }

name = "DDD12345-D/moon-nrrd"

version = "0.6.0"

readme = "README.mbt.md"

repository = "https://github.com/DDD12345-D/moon-nrrd.git"

license = "Apache-2.0"

keywords = ["nrrd", "nhdr", "scientific", "imaging", "voxel", "grid", "teem", "parse", "encode"]

preferred_target = "wasm"

description = "Pure MoonBit NRRD0005 I/O for numeric arrays and opaque blocks. Supports raw, ASCII, hex, gzip, bzip2, attached and detached data, LIST and decimal filename sequences, metadata round-tripping, and spatial crop and slice."

import {
  "moonbitlang/x@0.5.7",
}
