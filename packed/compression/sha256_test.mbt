///|
/// Published FIPS 180-4 SHA-256 vectors, independently verified with Python
/// hashlib by tools/gen_golden.py.
test "sha256 NIST vectors including empty, abc, multi-block, and 1,000,000 bytes" {
  let abc_hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
  let empty_hex = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  let nist_448_hex = "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
  let nist_896_hex = "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1"
  let million_a_hex = "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
  let cases : Array[(Bytes, String)] = [
    (b"", empty_hex),
    (b"abc", abc_hex),
    (b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", nist_448_hex),
    (
      b"abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
      nist_896_hex,
    ),
    (Bytes::make(1000000, b'a'), million_a_hex),
  ]
  for case in cases {
    let (data, expected_hex) = case
    let hasher = @compression.Sha256::new()
    hasher.update(data)
    let digest = hasher.finalize()
    assert_eq(digest.length(), @compression.sha256_digest_size)
    assert_eq(digest.length(), 32)
    assert_eq(@compression.digest_to_hex(digest), expected_hex)
    assert_eq(@format.digest_to_hex(digest), expected_hex)
    assert_true(digest == @format.sha256_bytes(data))
    assert_eq(hex_of(digest), expected_hex)
    // Lowercase only: hex must equal its own lowercase form and contain no A-F.
    assert_eq(expected_hex.to_lower(), expected_hex)
    // Independent instance with finalize_hex consumes the hasher once.
    let hasher2 = @compression.Sha256::new()
    hasher2.update(data)
    assert_eq(hasher2.finalize_hex(), expected_hex)
  }
}

///|
/// Boundary lengths 55/56/63/64/65 (plus 119/120/127/128/129/1000) against
/// Python hashlib expectations for pattern_bytes(n).
test "sha256 padding block boundaries match independent Python hashlib oracle" {
  let cases : Array[(Int32, String)] = [
    (0, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
    (1, "e7cf46a078fed4fafd0b5e3aff144802b853f8ae459a4f0c14add3314b7cc3a6"),
    (3, "b39fad1a1075f64570b3226d339ea818f9c66ecd2f1c59fd8b9c5a32b54c513f"),
    (55, "2900465fcb533e05a158fd2b3be0e5e3b03740d83060aa3580e0d98a96bf2384"),
    (56, "31454ff48ef36af2f08fd511bdc37d9d5855ac23e992e5ff5445cb6b7674a674"),
    (63, "5f6401b96532c36de4e65beec0409b69b1d181864c8009b7a04f43e5d56350d1"),
    (64, "94eb5de4943613fd048dc93393ab06877405faa39c11f53e9386083339833e7e"),
    (65, "fc518669b6eb4b4dd91827ecacef86689c725bd5bab888fd3b26dbb196eec954"),
    (119, "b0dc41b1a384e2f1203f0351b38fbeaafceef577ce1191d5bfc25da39f721eae"),
    (120, "5df24dd802ac26132ce608dcb5f09841eef039ee0f152acf98d26d17fe4e88e6"),
    (127, "0fe729ff19257bd6fec853acc2ea355f6b34b58e6c0f684c3e188fcdfcd9baae"),
    (128, "0aedd4856f8eba0963627336ad5144a9a7dbe12498e6066f0165fc97d8ddee4c"),
    (129, "4f1757ae4bffbae86d775b831765b75af154d52f7deaa46dd378051a2d3ad57f"),
    (1000, "57799de80e3dd6e2ac4d40c41a150d1662f7f87d0d994776a2fdc37c39b0ea4e"),
  ]
  for case in cases {
    let (length, expected_hex) = case
    let data = pattern_bytes(length)
    // One-shot update.
    let whole = @compression.Sha256::new()
    whole.update(data)
    let whole_digest = whole.finalize()
    assert_eq(@compression.digest_to_hex(whole_digest), expected_hex)
    assert_eq(whole_digest.length(), 32)
    // Every two-way split, including empty prefix and empty suffix.
    for split = 0; split <= length; split = split + 1 {
      let hasher = @compression.Sha256::new()
      hasher.update(data[:split])
      hasher.update(data[split:])
      assert_eq(hasher.finalize_hex(), expected_hex)
    }
    // Byte-by-byte update with interleaved empty views.
    let bytewise = @compression.Sha256::new()
    for i = 0; i < length; i = i + 1 {
      bytewise.update(b"")
      bytewise.update(data[i:i + 1])
    }
    bytewise.update(b"")
    assert_eq(bytewise.finalize_hex(), expected_hex)
    // Three-way split with empty updates around boundaries.
    let third = length / 3
    let two_thirds = length - length / 3
    let three = @compression.Sha256::new()
    three.update(b"")
    three.update(data[:third])
    three.update(data[third:two_thirds])
    three.update(b"")
    three.update(data[two_thirds:])
    three.update(b"")
    assert_eq(three.finalize_hex(), expected_hex)
    // A sub-view of a larger buffer hashes exactly the selected bytes.
    let buffer = concat_bytes(
      pattern_bytes(23),
      concat_bytes(data, pattern_bytes(19)),
    )
    let subview = @compression.Sha256::new()
    subview.update(buffer[23:23 + length])
    assert_eq(subview.finalize_hex(), expected_hex)
  }
}

///|
/// Large input split into many streaming updates must match one-shot hashing
/// and the NIST 1,000,000 x "a" expected digest.
test "sha256 large streaming input matches NIST and one-shot hashing" {
  let big = Bytes::make(1000000, b'a')
  let expected = "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
  let one_shot = @compression.Sha256::new()
  one_shot.update(big)
  assert_eq(one_shot.finalize_hex(), expected)
  let chunk_sizes : Array[Int32] = [63, 64, 65, 4096, 65537, 999983]
  for chunk_size in chunk_sizes {
    let hasher = @compression.Sha256::new()
    let mut offset = 0
    while offset < big.length() {
      let end = (offset + chunk_size).min(big.length())
      hasher.update(big[offset:end])
      offset = end
    }
    assert_eq(hasher.finalize_hex(), expected)
  }
}

///|
test "sha256 streaming matches @format one-shot for every length 0..200" {
  let hasher = @compression.Sha256::new()
  assert_eq(hasher.finalize_hex(), @format.sha256_hex(b""))
  for length = 0; length <= 200; length = length + 1 {
    let data = pattern_bytes(length)
    let streamed = @compression.Sha256::new()
    let mut offset = 0
    let mut step = 1
    while offset < length {
      let end = (offset + step).min(length)
      streamed.update(data[offset:end])
      offset = end
      step = (step * 3 + 1) % 17 + 1
    }
    let digest = streamed.finalize()
    assert_eq(digest.length(), 32)
    assert_true(digest == @format.sha256_bytes(data))
    assert_eq(@compression.digest_to_hex(digest), @format.sha256_hex(data))
  }
}

///|
test "sha256 finalize is single-use and update after finalize is rejected" {
  let abc_hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
  let hasher = @compression.Sha256::new()
  hasher.update(b"abc")
  let digest = hasher.finalize()
  assert_eq(@compression.digest_to_hex(digest), abc_hex)
  assert_eq(
    catch_sha_finalize(hasher),
    Some(@compression.CompressionError::HashAlreadyFinalized),
  )
  assert_eq(
    catch_sha_finalize_hex(hasher),
    Some(@compression.CompressionError::HashAlreadyFinalized),
  )
  assert_eq(
    catch_sha_update(hasher, b"abc"),
    Some(@compression.CompressionError::HashAlreadyFinalized),
  )
  assert_eq(
    catch_sha_update(hasher, b""),
    Some(@compression.CompressionError::HashAlreadyFinalized),
  )
  // finalize_hex consumes the hasher as well.
  let hasher_hex = @compression.Sha256::new()
  hasher_hex.update(b"abc")
  assert_eq(hasher_hex.finalize_hex(), abc_hex)
  assert_eq(
    catch_sha_finalize(hasher_hex),
    Some(@compression.CompressionError::HashAlreadyFinalized),
  )
  assert_eq(
    catch_sha_finalize_hex(hasher_hex),
    Some(@compression.CompressionError::HashAlreadyFinalized),
  )
  assert_eq(
    catch_sha_update(hasher_hex, b""),
    Some(@compression.CompressionError::HashAlreadyFinalized),
  )
  // Separate instances do not share state.
  let a = @compression.Sha256::new()
  let b = @compression.Sha256::new()
  a.update(b"abc")
  b.update(b"abc")
  assert_true(a.finalize() == b.finalize())
}

///|
test "@compression.digest_to_hex uses lowercase hex and matches @format formatting" {
  assert_eq(@compression.digest_to_hex(b""), "")
  assert_eq(@compression.digest_to_hex(b"\x00\x0f\xa5\xff"), "000fa5ff")
  assert_eq(
    @compression.digest_to_hex(@format.sha256_empty),
    @format.sha256_hex(b""),
  )
  assert_eq(
    @compression.digest_to_hex(@format.sha256_empty),
    @format.digest_to_hex(@format.sha256_empty),
  )
  let hasher = @compression.Sha256::new()
  assert_eq(hasher.finalize_hex(), @format.sha256_hex(b""))
  let upper_hex = "BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD"
  let abc_hasher = @compression.Sha256::new()
  abc_hasher.update(b"abc")
  let lower_hex = abc_hasher.finalize_hex()
  assert_eq(lower_hex, upper_hex.to_lower())
  assert_false(lower_hex == upper_hex)
  assert_eq(lower_hex.length(), 64)
}
