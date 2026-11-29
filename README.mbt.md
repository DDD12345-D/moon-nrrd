# moon-nrrd

Pure MoonBit NRRD read-write library. Parses NRRD0005 headers and decodes
data payloads, and symmetrically serializes headers with encoded payloads.
Values ≤32-bit are exchanged as `Double` in file linear order (`sizes[0]` =
fastest axis); 64-bit integers use native `Int64` / `UInt64` (no Double
intermediary). The core layer performs no file IO — assembly APIs return
bytes and strings only.

## Installation and quick start

Follow the [official MoonBit installation guide](https://www.moonbitlang.com/download).
Repository CI pins `moonc v1.0.0-rc1+3c0520448`. Check it with `moonc -v`.
On Linux, install the exact version with the official installer.

```sh
curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash -s -- '1.0.0-rc1+3c0520448'
moonc -v
```

Create a directory outside the source checkout and any Moon workspace.
Save these three files in the new directory.

`moon.mod`

```moonbit
name = "example/nrrd-reader"
```

`moon.pkg`

```moonbit
import { "DDD12345-D/moon-nrrd" @nrrd }
pkgtype(kind: "executable")
```

`main.mbt`

```moonbit
fn main raise {
  let file = b"NRRD0005\ntype: uint8\ndimension: 1\nsizes: 1\nencoding: raw\n\n\x2a"
  let (head, body) = @nrrd.split_header_body(file)
  let header = @nrrd.parse_header(@nrrd.bytes_to_ascii(head))
  let values = @nrrd.read_data(body, header)
  assert_eq(values, [42.0])
  println("PASS value=42")
}
```

Install the exact published version and run the example from that directory.
The JS target uses Node.js. CI pins Node.js 24.21.0.

```sh
moon add DDD12345-D/moon-nrrd@0.6.1
moon run --target js .
moon run --target wasm .
```

Both targets print `PASS value=42`. To reproduce the two acceptance cases,
run `moon run --target js cmd/case-probe` from the source repository root.

## Versions and supported formats

**Version 0.6.1** fixes `kinds` after cropping fixed-length axes. A fully
retained axis keeps its kind. A shortened axis gets the kind that describes
its remaining components when one applies, or `???` otherwise. A two-channel
crop of an RGB axis uses `???`, while all three channels retain `RGB-color`.

**Version 0.6.0** preserves explicit zero skips and omitted skip fields.
It also fixes quoted tabs and literal backslashes on write, floating-point
specials in header fields, 16-bit integer aliases, literal `:=` in field
values, and space-direction token validation. See the migration notes below
for the two fields required in complete `NrrdHeader` literals.

**Version 0.5.1** fixes gzip decoder compatibility with the Mooncakes
toolchain. Incremental decoding still checks CRC-32 and ISIZE per member
and supports concatenated members and per-file skips.

**Version 0.5.0** adds LIST writing, formatted filename sequence read/write,
per-file skips, crop/slice for 64-bit integers and opaque blocks, nine standard
metadata fields, and hex, gzip, and bzip2. Version 0.4.0 covered raw and ASCII,
attached and single-file detached read/write, LIST reading, and the original
crop and slice operations. Run the commands below from the repository root.

- **Types**: int8 / uint8 / int16 / uint16 / int32 / uint32 / float / double
  via `Double` carrier; int64 / uint64 via native `decode_int64` /
  `decode_uint64` / `encode_int64` / `encode_uint64` (raw / hex / gzip / bzip2 LE/BE + ascii,
  lossless round-trip verified for 2^53+1, INT64_MIN/MAX, UINT64_MAX);
  **block (standard fixed-size opaque elements, spec §5)** via
  `decode_block` / `encode_block` / `assemble_attached_blocks` /
  `assemble_detached_blocks` (`Array[Bytes]` carrier, verbatim bytes with raw, hex, gzip, or bzip2)
- **Encodings**: raw, hex, gzip, and bzip2 (little/big endian), and ASCII. The library
  reads and writes attached, single-file detached, LIST, and formatted
  sequence layouts, with per-file line and byte skips.
  Block elements use raw, hex, gzip, or bzip2.
- **Read**: strict magic line match (NRRD0005 only); standard fields normalized
  by alias/case and unique (duplicates rejected); `key:=value` custom keys
  follow the spec (last value wins, §1.2 unescaping on read); comments stored
  as raw lines (zero-length comment strings ignored per spec)
- **Multi-file layouts**: `data file: LIST [subdim]` and
  `data file: fmt min max step [subdim]`. Shard validation checks raw, hex, gzip, or bzip2 byte
  lengths and ASCII token counts. The implicit subdim for a 1-D array gives
  one value per file. Interoperability with Teem 1.11.0 was verified for
  `%d`, `%3d`, `%03d`, and `%%` combined with `%03d`. The width limit
  is 1024 and the expanded filename budget is 1 MiB. The library rejects
  `%+03d`, `%-3d`, `%.3d`, `%i`, `%u`, and `%x` as sequence formats.
  Teem treated each of those declarations with a range as one literal filename.
  LIST preserves spaces and leading hash signs
  in filenames.
- **Write**: `format_header` / `encode_data` / `assemble_attached` /
  `assemble_detached` (no IO, symmetric attached/detached output, NRRD0005);
  `format_keyval_line` provides spec-escaped key:=value tooling (key edge
  whitespace is part of the key and preserved; keys may share names with
  standard fields). Standard field values can contain literal `:=` text.
  The writer rejects custom keys that begin with a standard field and its
  separator, such as `content: detail`. Keyvals and
  comments are replayed in canonical order, ahead of a terminal LIST
  when present. Explicit zero line and byte skips are preserved independently.
  An omitted skip remains omitted, and both forms use the same data offset.
- **Metadata fidelity**: labels / kinds / centers / space units / sample units
  / measurement frame / key:=value / comments round-trip by field meaning
  (comments by raw line content). `NrrdHeader.metadata` also carries
  min/max, old min/old max, spacings, thicknesses, axis mins/axis maxs,
  and axis units. Quoted labels and units preserve literal horizontal tabs
  and non-final backslashes.
  A final backslash would escape the closing quote and is rejected on write.
  Readers that collapse consecutive backslashes may interpret those strings differently.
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
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file list_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file list_test.mbt
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file multi_file_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file multi_file_test.mbt

# Generate synthetic files for an independent reader
mkdir b2-fixtures
moon run --target js cmd/multi-file-probe -- b2-fixtures

# Per-file skips and padded output
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file skip_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file skip_test.mbt
mkdir b3-fixtures
moon run --target js cmd/multi-file-probe -- b3-fixtures skip

# Native 64-bit and block operations, with fixtures for Teem
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file typed_data_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file typed_data_test.mbt
mkdir b5-fixtures
moon run --target js cmd/multi-file-probe -- b5-fixtures crop

# Standard metadata round-trips and crop/slice fixtures
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file metadata_test.mbt
moon test --deny-warn --target wasm --package DDD12345-D/moon-nrrd --file metadata_test.mbt
mkdir d-fixtures
moon run --target js cmd/multi-file-probe -- d-fixtures metadata

# 2. int64/uint64 lossless round-trip (20/20) — 0.3.0 round
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file int64_test.mbt

# 3. Case 1: block fixed-size round trip + 5 error cases (9/9)
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file block_test.mbt

# 4. Case 2: metadata round trip + crop + slice axis mapping (6/6)
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file meta_case_test.mbt

# 5. key:=value full-file round-trip regression (11/11)
#    edge-whitespace keys preserved, standard-field-name keys coexist,
#    spec-escaped keys/values round-trip
moon test --deny-warn --target js --package DDD12345-D/moon-nrrd --file keyval_test.mbt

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

### Migrating from 0.4.0

Add `metadata: None` to existing complete `NrrdHeader::{ ... }` literals.
When migrating from 0.5.1, also add `line_skip_zero_explicit: false` and
`byte_skip_zero_explicit: false` to complete literals. Use `true` on the
corresponding flag to deliberately write a zero skip. The integer fields
still determine the data offset, with zero for either absent or explicit zero.
Parsed headers and record updates (`{ ..header, ... }`) carry the flags.
Headers returned by `parse_header` can be used directly. To set new fields,
start with `NrrdMetadata::empty()`, update the desired fields, and set
`metadata: Some(...)`. Update existing metadata directly when present.

Run `moon run --target js cmd/crop-example` for the complete migrated
literal. It prints sizes `1 2 2`, origin `11.5 -3 2.5`, and values
`110 120 111 121`.

## Planned (not yet implemented)

- world-coordinate API (`world = origin + Σ idx·dir`)


## Known limitations

- ASCII float32 decimal parsing is **decimal → binary32 direct correct
  rounding** (nearest, ties-to-even, single final rounding — no binary64
  intermediate step); correctly rounded for all decimal tokens up to 64 bytes
- ASCII numeric token length capped at 64 bytes (implementation limit, not
  spec)
- Headers use canonical field order and normalized numeric text. Comments
  retain their content and follow the ordinary fields, before the filename
  list in LIST headers. Unknown `field: desc` specifications are ignored.
  Custom `key:=value` escaping is regenerated per §1.2.
- NaN payload/signaling bits are not preserved (semantic nan==nan only)

## Usage

For attached numeric data carried as `Double`, use these APIs inside a
function that propagates `NrrdError`. Here `file` holds the complete file bytes.

```moonbit nocheck
let (head, body) = @moon-nrrd.split_header_body(file)
let header = @moon-nrrd.parse_header(@moon-nrrd.bytes_to_ascii(head))
let values = @moon-nrrd.read_data(body, header)
let attached = @moon-nrrd.assemble_attached(header, values)
```

Use the typed integer and block entry points for those data types.

## Source and license

The project implements NRRD reads, writes, layouts, crop/slice, and spatial
metadata. Gzip uses `moonbitlang/core/compress/gzip`. The synchronous bzip2
codec is adapted from `bikallem/compress v0.3.4` under Apache-2.0. The pinned
revision and local changes are recorded in the [bzip2 notice](internal/bzip2/NOTICE.md).
AI tools assisted project development. The project is licensed under
[Apache-2.0](LICENSE).

## Reference

Format spec: <https://teem.sourceforge.net/nrrd/format.html> (NRRD0005)
