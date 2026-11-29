# Vendored bzip2 codec

The synchronous bzip2 codec is adapted from [bikallem/compress v0.3.4](https://github.com/bikallem/compress/tree/c020d620a7dabf41149f065a8d041078fdebf365/bzip2), commit `c020d620a7dabf41149f065a8d041078fdebf365`. The upstream README and module manifest declare Apache-2.0. The repository's top-level LICENSE contains that license.

Moon NRRD retains the upstream BWT, SA-IS, MTF, Huffman, bit framing, and CRC algorithms. This copy contains the synchronous encoder and decoder. It uses the fixed MoonBit toolchain's core buffer and fixed arrays in place of the upstream blit dependency. It uses the current package manifest and MoonBit syntax.

Local changes keep first-stage run expansion within a 16 KiB emission buffer, check per-block and combined CRCs, bound Huffman and run-length state, and drive decoder phases iteratively. The decoder reports the byte boundary of each stream so the NRRD layer can consume concatenated streams. The encoder limits each source block to accommodate first-stage run-length growth. The NRRD layer provides layout, endianness, skip handling, and allocation budgets separately.

The decoder accepts BZh1 through BZh9. The NRRD writer emits BZh1. As in the pinned upstream version, legacy randomized blocks are rejected.
