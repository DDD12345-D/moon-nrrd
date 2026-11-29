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

version = "0.5.0"

readme = "README.mbt.md"

repository = "https://github.com/DDD12345-D/moon-nrrd.git"

license = "Apache-2.0"

keywords = ["nrrd", "nhdr", "scientific", "imaging", "voxel", "grid", "teem", "parse", "encode"]

preferred_target = "wasm"

description = "Pure MoonBit NRRD0005 read-write library: ten numeric types and opaque blocks, raw LE/BE, ASCII, hex, gzip, and bzip2, attached and detached layouts including LIST and filename sequences, metadata round-trip, and spatial crop/slice"

import {
  "moonbitlang/x@0.5.7",
}
