///|
/// Raw DEFLATE vectors produced by Python 3 zlib.compressobj(level,
/// zlib.DEFLATED, -15) via tools/gen_golden.py. They are independent of
/// MoonBit's own encoder and verify cross-implementation interop in the
/// Python -> MoonBit direction. The reverse MoonBit -> Python direction was
/// checked during Phase 2 verification by decompressing MoonBit-emitted raw
/// DEFLATE hex with Python zlib (wbits=-15) for every level/payload pair.
test "MoonBit decodes Python zlib raw DEFLATE vectors (wbits=-15)" {
  // ("abc", level 6) -> 5 stored bytes
  let abc_hex = "4b4c4a0600"
  // interop_text(), level 6 -> 69 stored bytes
  let text_hex = "edcac10980301044d1bb600f53831d2d6602a2664308dabe3d78feeffc7c6736f5d84f173d9b46bc2aae574ceb68d323fbba98442291482412894422914824128944fa973e"
  // interop_binary(), level 9 -> 309 stored bytes
  let binary_hex = "6360646266616563e7e0e4e2e6e1e5e3171014121611151397909492969195935750545256515553d7d0d4d2d6d1d5d33730343236313533b7b0b4b2b6b1b5b37770747276717573f7f0f4f2f6f1f5f30f080c0a0e090d0b8f888c8a8e898d8b4f484c4a4e494d4bcfc8cccacec9cdcb2f282c2a2e292d2bafa8acaaaea9adab6f686c6a6e696d6befe8eceaeee9edeb9f3071d2e42953a74d9f3173d6ec3973e7cd5fb070d1e2254b972d5fb172d5ea356bd7addfb071d3e62d5bb76ddfb173d7ee3d7bf7ed3f70f0d0e123478f1d3f71f2d4e93367cf9dbf70f1d2e52b57af5dbf71f3d6ed3b77efdd7ff0f0d1e3274f9f3d7ff1f2d5eb376fdfbdfff0f1d3e72f5fbf7dfff1f3d7ef3f7ffffd6718f5ffa8ff47fd3feaff51ff8ffa7fd4ffa3fe1ff5ffa8ff47fd3feaff51ff8ffa7f04f81f00"
  // interop_zeros(65536), level 6 -> 78 stored bytes
  let zeros_hex = "edc101010000008090feafee080a0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000006a"
  let abc = b"abc"
  let text = interop_text()
  let binary = interop_binary()
  let zeros = interop_zeros(65536)
  // Test helpers reproduce the exact oracle payloads (and their hashes).
  let text_hasher = @compression.Sha256::new()
  text_hasher.update(text)
  assert_eq(
    @compression.digest_to_hex(text_hasher.finalize()),
    "f0a05ab47081ed75f9100abac1fc541f1f46fbda04517225ce48b4ac67358a4b",
  )
  let binary_hasher = @compression.Sha256::new()
  binary_hasher.update(binary)
  assert_eq(
    @compression.digest_to_hex(binary_hasher.finalize()),
    "c8f5d0341d54d951a71b136e6e2afcb14d11ed8489a7ae126a8fee0df6ecf193",
  )
  let zeros_hasher = @compression.Sha256::new()
  zeros_hasher.update(zeros)
  assert_eq(
    @compression.digest_to_hex(zeros_hasher.finalize()),
    "de2f256064a0af797747c2b97505dc0b9f3df0de4f489eac731c23ae9ca9cc31",
  )
  // Decode every independent Python vector.
  let vectors : Array[(Bytes, Bytes, Bytes, String, Int32)] = [
    (
      from_hex(abc_hex),
      abc,
      from_hex(
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
      ),
      "7ce573d21753aedbe7d6d1f5893e3f1265a35b9b51e42a154174a4ce9602ae39",
      5,
    ),
    (
      from_hex(text_hex),
      text,
      from_hex(
        "f0a05ab47081ed75f9100abac1fc541f1f46fbda04517225ce48b4ac67358a4b",
      ),
      "8c26ef4d514ec4d025df6f22254d507a642266a1fe0f5dab7245eb4c4155e1ae",
      69,
    ),
    (
      from_hex(binary_hex),
      binary,
      from_hex(
        "c8f5d0341d54d951a71b136e6e2afcb14d11ed8489a7ae126a8fee0df6ecf193",
      ),
      "fc631b9d4f2e81803571041ff7fd35280811147e08cee8164b27621e3470663e",
      309,
    ),
    (
      from_hex(zeros_hex),
      zeros,
      from_hex(
        "de2f256064a0af797747c2b97505dc0b9f3df0de4f489eac731c23ae9ca9cc31",
      ),
      "66e67866f6186b1cbfbbd4ef3fab21dbd19d66bec2e13e15c9b267761c4160da",
      78,
    ),
  ]
  for vector in vectors {
    let (stored, plaintext, plain_sha, stored_sha, expected_length) = vector
    assert_eq(stored.length(), expected_length)
    let hasher = @compression.Sha256::new()
    hasher.update(stored)
    assert_eq(@compression.digest_to_hex(hasher.finalize()), stored_sha)
    let plain_hasher = @compression.Sha256::new()
    plain_hasher.update(plaintext)
    assert_eq(hex_of(plain_hasher.finalize()), hex_of(plain_sha))
    assert_eq(
      @compression.decode_stored(
        @format.Codec::Deflate,
        stored,
        plaintext.length(),
      ),
      plaintext,
    )
    assert_eq(
      @compression.decode_stored(
        @format.Codec::Deflate,
        stored,
        plaintext.length(),
        max_output_bytes=plaintext.length(),
      ),
      plaintext,
    )
    assert_eq(
      @compression.decode_stored_byte(2U.to_byte(), stored, plaintext.length()),
      plaintext,
    )
  }
  // The Python text vector also flows through the verified chunk pipeline
  // using the Python-computed plaintext/stored digests as metadata.
  let stored_text = from_hex(text_hex)
  let chunk = @format.Chunk::new(
    codec=@format.Codec::Deflate,
    stored_offset=0UL,
    stored_length=stored_text.length().to_uint64(),
    plaintext_length=text.length().to_uint64().to_uint(),
    plaintext_sha256=from_hex(
      "f0a05ab47081ed75f9100abac1fc541f1f46fbda04517225ce48b4ac67358a4b",
    ),
    stored_sha256=from_hex(
      "8c26ef4d514ec4d025df6f22254d507a642266a1fe0f5dab7245eb4c4155e1ae",
    ),
  )
  assert_eq(@compression.decode_chunk_verified(chunk, stored_text), text)
  // The Python zeros bomb still obeys strict bounds.
  let stored_zeros = from_hex(zeros_hex)
  assert_eq(
    catch_decode_stored_default(@format.Codec::Deflate, stored_zeros, 4096),
    Some(@compression.CompressionError::OutputTooLarge),
  )
}
