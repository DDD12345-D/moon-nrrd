# moon-nrrd

Pure MoonBit NRRD read-write library. Parses NRRD0005 headers and decodes
data payloads, and symmetrically serializes headers with encoded payloads.
Values ≤32-bit are exchanged as `Double` in file linear order (`sizes[0]` =
fastest axis); 64-bit integers use native `Int64` / `UInt64` (no Double
intermediary). The core layer performs no file IO — assembly APIs return
bytes and strings only.

## Current development scope

Published version 0.4.0 covers raw and ASCII. This development checkout also
includes hex, gzip, and bzip2.

- **Types**: int8 / uint8 / int16 / uint16 / int32 / uint32 / float / double
  via `Double` carrier; int64 / uint64 via native `decode_int64` /
  `decode_uint64` / `encode_int64` / `encode_uint64` (raw / hex / gzip / bzip2 LE/BE + ascii,
  lossless round-trip verified for 2^53+1, INT64_MIN/MAX, UINT64_MAX);
  **block (standard fixed-size opaque elements, spec §5)** via
  `decode_block` / `encode_block` / `assemble_attached_blocks` /
  `assemble_detached_blocks` (`Array[Bytes]` carrier, verbatim bytes with raw, hex, gzip, or bzip2)
- **Encodings**: raw, hex, gzip, and bzip2 (little/big endian), and ASCII. The development
  branch reads and writes attached, single-file detached, LIST, and formatted
  sequence layouts, with per-file line and byte skips.
  Block elements use raw, hex, gzip, or bzip2.
- **Read**: strict magic line match (NRRD0005 only); standard fields normalized
  by alias/case and unique (duplicates rejected); `key:=value` custom keys
  follow the spec (last value wins, §1.2 unescaping on read); comments stored
  as raw lines (zero-length comment strings ignored per spec)
- **Multi-file layouts**: `data file: LIST [subdim]` and
  `data file: fmt min max step [subdim]`. Shard validation checks raw, hex, gzip, or bzip2 byte
  lengths and ASCII token counts. The implicit subdim for a 1-D array gives
  one value per file. Teem-style sequences support one `%d` conversion,
  optional decimal width (up to 1024), and `%%`. Expanded filenames are
  bounded to a 1 MiB budget. LIST preserves spaces and leading hash signs
  in filenames.
- **Write**: `format_header` / `encode_data` / `assemble_attached` /
  `assemble_detached` (no IO, symmetric attached/detached output, NRRD0005);
  `format_keyval_line` provides spec-escaped key:=value tooling (key edge
  whitespace is part of the key and preserved; keys may share names with
  standard fields — distinct namespaces per spec §1.2); keyvals and
  comments are replayed in canonical order, ahead of a terminal LIST
  when present.
- **Metadata fidelity**: labels / kinds / centers / space units / sample units
  / measurement frame / key:=value / comments round-trip by field meaning
  (comments by raw line content). `NrrdHeader.metadata` also carries
  min/max, old min/old max, spacings, thicknesses, axis mins/axis maxs,
  and axis units.
- **Data ops**: Dimension-preserving crops and dimension-reducing slices
  support Double, native Int64 and UInt64, and fixed-width opaque blocks.
  Both operations update the shape and space origin.
  Slice removes the sliced axis's per-axis entries (labels/kinds/centers/
  directions); world-component fields (sample units, measurement frame) stay
- **Write strings are ASCII-only** (v1 contract): non-ASCII code points are
  rejected with `NrrdError`, never silently truncated (prevents header
  injection)
- **float32 semantics**: stored value is the nearest binary32 (ties-to-even);
  ASCII special-value detection applies to the narrowed stored value (negative
  underflow like -1.0e-50 emits "-0.0", not "0")

## Verified scope quick reference

Use the installed MoonBit toolchain. Run from the repository root:

```sh
# LIST and formatted-sequence regressions
moon test --target js list_test.mbt
moon test --target wasm list_test.mbt
moon test --target js multi_file_test.mbt
moon test --target wasm multi_file_test.mbt

# Generate synthetic files for an independent reader
mkdir b2-fixtures
moon run --target js cmd/multi-file-probe -- b2-fixtures

# Per-file skips and padded output
moon test --target js skip_test.mbt
moon test --target wasm skip_test.mbt
mkdir b3-fixtures
moon run --target js cmd/multi-file-probe -- b3-fixtures skip

# Native 64-bit and block operations, with fixtures for Teem
moon test --target js typed_data_test.mbt
moon test --target wasm typed_data_test.mbt
mkdir b5-fixtures
moon run --target js cmd/multi-file-probe -- b5-fixtures crop

# Standard metadata round-trips and crop/slice fixtures
moon test --target js metadata_test.mbt
moon test --target wasm metadata_test.mbt
mkdir d-fixtures
moon run --target js cmd/multi-file-probe -- d-fixtures metadata

# 2. int64/uint64 lossless round-trip (20/20) — 0.3.0 round
moon test --target js int64_test.mbt

# 3. Case 1: block fixed-size round trip + 5 error cases (9/9)
moon test --target js block_test.mbt

# 4. Case 2: metadata round trip + crop + slice axis mapping (6/6)
moon test --target js meta_case_test.mbt

# 5. key:=value full-file round-trip regression (7/7)
#    edge-whitespace keys preserved, standard-field-name keys coexist,
#    spec-escaped keys/values round-trip
moon test --target js keyval_test.mbt

# Human-readable evidence report for cases 1 and 2
moon run --target js cmd/case-probe
```

Full suite: `moon test --target js`, `moon test --target wasm` and
`moon check --deny-warn`.

For multi-file input, parse the header and call `multi_file_names(header)`.
Pass the bytes read in that order to `read_multi_file_data(chunks, header)`,
then use the corresponding decoder. To write, encode the values and call
`assemble_multi_file(header, payload)`. The host writes the returned header
and ordered filename/bytes pairs. The host also owns path resolution.

Skips count LF/CRLF lines in each file or attached body. In compressed files,
byte skip counts decompressed bytes. Other supported encodings skip file bytes.
For raw `byte skip: -1`, the declared data ends at EOF. The multi-file
reader takes the declared data from each file and ignores positive-offset
trailers. `reassemble_multi_file_data` and `reassemble_list_data` require
exact shard lengths or counts after skipping. All three return compact
bytes for the decoder and retain the original header. For an attached
body or one detached file, use `read_data`, `read_int64`, `read_uint64`, or `read_block`.
These read the declared number of values after skipping the prefix.
The ASCII and hex `decode_*` payload APIs check the exact token or byte count.

Hex accepts two case-insensitive digits per byte and ignores the six
ASCII whitespace characters. Multi-byte numbers retain the header's byte
order, and opaque blocks retain their original bytes. The encoders write
at most 70 digits per line and end the last line with LF. LIST and sequence
writers wrap each shard separately. Low-level single-file assembly validates
and preserves an already encoded body.

```sh
mkdir -p hex-fixtures
moon run --target js cmd/multi-file-probe -- hex-fixtures hex
moon run --target js cmd/probe -- hex-fixtures/hex-u64-big.nrrd hex-fixtures/hex-mixed-list.nhdr
```

`encode_*` returns compact data. `assemble_attached_payload`,
`assemble_detached_payload`, and `assemble_multi_file` write the
declared skips with LF and zero padding, capped at 16 MiB per assembly.

Gzip accepts `gzip` and `gz`, writes `gzip`, and checks the CRC-32 and ISIZE
of every member. Shards are compressed independently. A file's line prefix
stays outside gzip and its byte prefix goes inside. Concatenated members are
accepted. File reads discard excess decompressed data after validating it.
Strict payload APIs reject excess decompressed bytes. Both reject non-member
bytes after gzip. Retained payload bytes are bounded to 128 MiB across all
shards, and decoded skip prefixes to 16 MiB. Element budgets still apply.

```sh
mkdir -p gzip-fixtures
moon run --target js cmd/multi-file-probe -- gzip-fixtures gzip
moon run --target js cmd/probe -- gzip-fixtures/gzip-u64-big.nrrd gzip-fixtures/gzip-block-list.nhdr
```

Bzip2 accepts `bz2` and `bzip2`, writes `bzip2` with the `BZh1` marker, and
reads `BZh1` through `BZh9`. It applies the same per-file skip order and
budgets as gzip. Both multi-block streams and concatenated streams are
supported. Block CRCs and the combined CRC of each stream are checked.
Ordinary reads discard excess verified plaintext, while strict reads require
the exact declared length. Trailing bytes outside a stream and legacy
randomized blocks produce an error. See the [codec provenance and changes](internal/bzip2/NOTICE.md).

```sh
mkdir -p bzip2-fixtures
moon run --target js cmd/multi-file-probe -- bzip2-fixtures bzip2
moon run --target js cmd/probe -- bzip2-fixtures/bzip2-u64-big.nrrd bzip2-fixtures/bzip2-block-list.nhdr
```

Double-carrier datasets use `crop_data` and `slice_data`. For native
elements, use `crop_int64` / `slice_int64`, `crop_uint64` / `slice_uint64`,
or `crop_block` / `slice_block`. These APIs accept a header and a value
array in first-axis-fastest order, then return the transformed header and
the selected values. Block operations select whole blocks. Cropping or
slicing a multi-file dataset clears the source shard layout in the output
header.

Standard metadata keeps missing fields absent. A `None` entry in a present
numeric axis list writes as `nan`. Scalar NaN is treated as absent.
Known spacings, endpoints and nonempty axis units are allowed on axes
without a space direction. Thickness can coexist with a direction.
Cropping and slicing clear current min/max and retain old min/old max.
Crops use the node or cell interval for known endpoint pairs, or the
given spacing when available. Undetermined moved endpoints become unknown.
Slices remove the chosen axis from all five lists and retain space units.

Add `metadata: None` to existing complete `NrrdHeader::{ ... }` literals.
Run `moon run --target js cmd/crop-example` for a migrated example.
Headers returned by `parse_header` can be used directly or updated with a
`NrrdMetadata` value built from `NrrdMetadata::empty()`.

## Planned (not yet implemented)

- world-coordinate API (`world = origin + Σ idx·dir`)
- Unknown `field: desc` compatibility policy pending acceptance confirmation


## Known limitations

- ASCII float32 decimal parsing is **decimal → binary32 direct correct
  rounding** (nearest, ties-to-even, single final rounding — no binary64
  intermediate step); correctly rounded for all decimal tokens up to 64 bytes
- ASCII numeric token length capped at 64 bytes (implementation limit, not
  spec)
- Metadata round-trip is semantic, not raw-byte: canonical field order
  (spec §1.5 allows "up to field specification ordering"), spatial vectors
  printed in normalized `x.0` decimal (parsed values unchanged), comments
  placed before the filename list for LIST, key:=value escaping regenerated
  per §1.2
- NaN payload/signaling bits are not preserved (semantic nan==nan only)

## Usage

```moonbit nocheck
// Parse a header + data from bytes
let hdr = @moon-nrrd.parse_header(buf)?
let data = @moon-nrrd.decode_data(buf, hdr)?

// Serialize
let header_str = @moon-nrrd.format_header(hdr)?
let payload = @moon-nrrd.encode_data(data, hdr)?
let attached = @moon-nrrd.assemble_attached(hdr, payload)?
```

## License

Apache-2.0

## Reference

Format spec: <https://teem.sourceforge.net/nrrd/format.html> (NRRD0005)
