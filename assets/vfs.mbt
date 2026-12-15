///|
/// Pure-MoonBit SHA-256 (FIPS 180-4) for content-addressed VFS deduplication
/// and unmodified upstream asset manifest verification (Spec Section 1 & 5).
let sha256_k : FixedArray[UInt] = [
  0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U, 0x3956c25bU, 0x59f111f1U, 0x923f82a4U, 0xab1c5ed5U,
  0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U, 0x72be5d74U, 0x80deb1feU, 0x9bdc06a7U, 0xc19bf174U,
  0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU, 0x2de92c6fU, 0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU,
  0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U, 0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U,
  0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU, 0x53380d13U, 0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U,
  0xa2bfe8a1U, 0xa81a664bU, 0xc24b8b70U, 0xc76c51a3U, 0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U,
  0x19a4c116U, 0x1e376c08U, 0x2748774cU, 0x34b0bcb5U, 0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
  0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U, 0x90befffaU, 0xa4506cebU, 0xbef9a3f7U, 0xc67178f2U,
]

///|
fn rotr32(x : UInt, n : Int) -> UInt {
  (x >> n) | (x << (32 - n))
}

///|
fn hex_nibble(n : UInt) -> Char {
  let v = (n & 0xFU).reinterpret_as_int()
  if v < 10 {
    (48 + v).unsafe_to_char()
  } else {
    (87 + v).unsafe_to_char()
  }
}

///|
/// Compute lowercase hex SHA-256 digest of a byte buffer.
pub fn sha256_hex(data : Bytes) -> String {
  let len = data.length()
  let bit_len = len.to_uint64() * 8UL
  let rem = (len + 9) % 64
  let pad_len = if rem == 0 { 0 } else { 64 - rem }
  let total = len + 9 + pad_len
  let msg = FixedArray::make(total, b'\x00')
  for i = 0; i < len; i = i + 1 {
    msg[i] = data[i]
  }
  msg[len] = b'\x80'
  for i = 0; i < 8; i = i + 1 {
    let shift = (7 - i) * 8
    msg[total - 8 + i] = ((bit_len >> shift) & 0xFFUL).to_byte()
  }

  let mut h0 = 0x6a09e667U
  let mut h1 = 0xbb67ae85U
  let mut h2 = 0x3c6ef372U
  let mut h3 = 0xa54ff53aU
  let mut h4 = 0x510e527fU
  let mut h5 = 0x9b05688cU
  let mut h6 = 0x1f83d9abU
  let mut h7 = 0x5be0cd19U

  let w = FixedArray::make(64, 0U)
  let mut offset = 0
  while offset < total {
    for i = 0; i < 16; i = i + 1 {
      let j = offset + i * 4
      w[i] = (msg[j].to_uint() << 24) |
        (msg[j + 1].to_uint() << 16) |
        (msg[j + 2].to_uint() << 8) |
        msg[j + 3].to_uint()
    }
    for i = 16; i < 64; i = i + 1 {
      let s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3)
      let s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    }
    let mut a = h0
    let mut b = h1
    let mut c = h2
    let mut d = h3
    let mut e = h4
    let mut f = h5
    let mut g = h6
    let mut h = h7
    for i = 0; i < 64; i = i + 1 {
      let s1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25)
      let ch = (e & f) ^ (e.lnot() & g)
      let temp1 = h + s1 + ch + sha256_k[i] + w[i]
      let s0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22)
      let maj = (a & b) ^ (a & c) ^ (b & c)
      let temp2 = s0 + maj
      h = g
      g = f
      f = e
      e = d + temp1
      d = c
      c = b
      b = a
      a = temp1 + temp2
    }
    h0 = h0 + a
    h1 = h1 + b
    h2 = h2 + c
    h3 = h3 + d
    h4 = h4 + e
    h5 = h5 + f
    h6 = h6 + g
    h7 = h7 + h
    offset = offset + 64
  }

  let words : FixedArray[UInt] = [h0, h1, h2, h3, h4, h5, h6, h7]
  let buf = StringBuilder()
  for wi = 0; wi < 8; wi = wi + 1 {
    let word = words[wi]
    for ni = 7; ni >= 0; ni = ni - 1 {
      buf.write_char(hex_nibble(word >> (ni * 4)))
    }
  }
  buf.to_string()
}

///|
/// Expected upstream file integrity record (relative path, byte length, SHA-256).
#derive(Eq)
pub(all) struct ManifestEntry {
  relative_path : String
  byte_length : Int
  sha256 : String
}

///|
/// Index entry in the content-addressed read-only VFS.
#derive(Eq)
pub struct VfsEntry {
  path : String
  sha256 : String
  byte_length : Int
}

///|
/// Content-addressed read-only virtual filesystem.
/// Identical file payloads across packages/plugins share one stored blob by SHA-256.
pub struct Vfs {
  entries : Map[String, VfsEntry]
  blobs : Map[String, Bytes]
}

///|
pub fn Vfs::new() -> Vfs {
  { entries: {}, blobs: {} }
}

///|
/// Insert a file into the read-only VFS, deduplicating identical byte payloads by SHA-256.
pub fn Vfs::add_bytes(self : Vfs, path : String, data : Bytes) -> Vfs {
  let norm = normalize_path(path)
  let hash = sha256_hex(data)
  if !self.blobs.contains(hash) {
    self.blobs.set(hash, data)
  }
  self.entries.set(norm, { path: norm, sha256: hash, byte_length: data.length() })
  self
}

///|
pub fn Vfs::add_utf8(self : Vfs, path : String, text : String) -> Vfs {
  self.add_bytes(path, @utf8.encode(text))
}

///|
pub fn Vfs::get_bytes(self : Vfs, path : String) -> Bytes? {
  let norm = normalize_path(path)
  match self.entries.get(norm) {
    Some(entry) => self.blobs.get(entry.sha256)
    None => None
  }
}

///|
pub fn Vfs::get_utf8(self : Vfs, path : String) -> String? {
  match self.get_bytes(path) {
    Some(b) => Some(@utf8.decode_lossy(b[:]))
    None => None
  }
}

///|
pub fn Vfs::stat(self : Vfs, path : String) -> VfsEntry? {
  self.entries.get(normalize_path(path))
}

///|
pub fn Vfs::file_count(self : Vfs) -> Int {
  self.entries.length()
}

///|
/// Number of unique deduplicated byte blobs stored.
pub fn Vfs::unique_blob_count(self : Vfs) -> Int {
  self.blobs.length()
}

///|
/// Verify strict bidirectional manifest integrity:
/// 1. Rejects empty manifests (`files: []`)
/// 2. Rejects duplicate normalized paths inside the manifest
/// 3. Verifies every manifest entry exists in VFS with exact byte length and SHA-256
/// 4. Rejects any unexpected extra file present in VFS that is absent from the manifest
pub fn Vfs::verify_manifest(
  self : Vfs,
  expected : Array[ManifestEntry],
) -> Result[Unit, Array[String]] {
  let mismatches : Array[String] = []
  if expected.is_empty() {
    mismatches.push("empty manifest rejected")
    return Err(mismatches)
  }
  let seen : Map[String, Bool] = Map([])
  for item in expected {
    let norm = normalize_path(item.relative_path)
    if seen.contains(norm) {
      mismatches.push("duplicate normalized path in manifest: " + norm)
      continue
    }
    seen.set(norm, true)
    match self.entries.get(norm) {
      None => mismatches.push("missing: " + norm)
      Some(actual) => {
        if actual.byte_length != item.byte_length {
          mismatches.push(
            "length mismatch for " +
            norm +
            ": expected " +
            item.byte_length.to_string() +
            ", got " +
            actual.byte_length.to_string(),
          )
        }
        if actual.sha256 != item.sha256 {
          mismatches.push(
            "sha256 mismatch for " +
            norm +
            ": expected " +
            item.sha256 +
            ", got " +
            actual.sha256,
          )
        }
      }
    }
  }
  for path, _ in self.entries {
    if !seen.contains(path) {
      mismatches.push("unexpected extra file in VFS: " + path)
    }
  }
  if mismatches.is_empty() {
    Ok(())
  } else {
    Err(mismatches)
  }
}
