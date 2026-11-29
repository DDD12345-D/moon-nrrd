// Adapted from bikallem/compress v0.3.4 (Apache-2.0). See NOTICE.md.

///|
/// Bzip2Error represents errors during bzip2 decompression.
pub(all) suberror Bzip2Error {
  InvalidHeader(String)
  CorruptData(String)
  ChecksumMismatch(expected~ : UInt32, got~ : UInt32)
  UnexpectedEOF
}

///|
// bzip2 magic bytes: "BZ"
const BZIP2_MAGIC1 : Byte = b'B'

///|
const BZIP2_MAGIC2 : Byte = b'Z'

///|
/// Decoder signals — returned by Inflater::decode().
pub(all) enum Decode {
  /// Need input. Call src(bytes) then decode() again.
  Await
  /// Produced output. Consume the borrowed view before calling decode() again.
  Data(BytesView)
  /// Stream complete.
  End
  /// Unrecoverable format error.
  Error(Bzip2Error)
}
