///|
fn test_concat_parts(parts : Array[Bytes]) -> Bytes {
  let out : Array[Byte] = []
  for part in parts {
    for byte in part {
      out.push(byte)
    }
  }
  Bytes::from_array(out)
}

///|
fn test_patch_byte(data : Bytes, index : Int, value : Int) -> Bytes {
  let array = data.to_array()
  array[index] = value.to_byte()
  Bytes::from_array(array)
}

///|
fn test_flip_byte(data : Bytes, index : Int) -> Bytes {
  let array = data.to_array()
  array[index] = (array[index].to_int() ^ 0xFF).to_byte()
  Bytes::from_array(array)
}

///|
fn expect_cache_base_ok(raw : String, expected : String) -> Unit raise {
  let actual = @extractor.normalize_cache_base(raw) catch {
    error => abort("expected valid cache base, got \{error.message()}")
  }
  assert_eq(actual, expected)
}

///|
fn expect_cache_base_error(raw : String) -> Unit raise {
  let rejected = try {
    ignore(@extractor.normalize_cache_base(raw))
    false
  } catch {
    @extractor.CacheError(_) => true
    _ => false
  }
  assert_true(rejected)
}

///|
test "cache base normalization accepts absolute paths and rejects unsafe ones" {
  expect_cache_base_ok("/tmp/cache", "/tmp/cache")
  expect_cache_base_ok("/tmp/cache/", "/tmp/cache")
  expect_cache_base_ok("///tmp//cache///x", "/tmp/cache/x")
  expect_cache_base_ok("/", "/")
  expect_cache_base_error("")
  expect_cache_base_error("relative/cache")
  expect_cache_base_error("./cache")
  expect_cache_base_error("/tmp/./cache")
  expect_cache_base_error("/tmp/../cache")
  expect_cache_base_error("/tmp/..")
  expect_cache_base_error("/tmp/.")
  let with_nul = @utf8.decode(b"/tmp/a\x00b", ignore_bom=false) catch {
    _ => abort("literal decode failed")
  }
  expect_cache_base_error(with_nul)
}

///|
test "cache base environment resolution for macOS and Linux" {
  let mac_home = @extractor.cache_base_from_env_values(None, Some("/Users/me"), 0) catch {
    error => abort("unexpected error: \{error.message()}")
  }
  assert_eq(mac_home, "/Users/me/Library/Caches")
  let linux_home = @extractor.cache_base_from_env_values(None, Some("/home/me"), 1) catch {
    error => abort("unexpected error: \{error.message()}")
  }
  assert_eq(linux_home, "/home/me/.cache")
  let xdg_mac = @extractor.cache_base_from_env_values(
    Some("/xdg/cache"),
    Some("/Users/me"),
    0,
  ) catch {
    error => abort("unexpected error: \{error.message()}")
  }
  assert_eq(xdg_mac, "/xdg/cache")
  let xdg_linux = @extractor.cache_base_from_env_values(
    Some("/xdg/cache/"),
    Some("/home/me"),
    1,
  ) catch {
    error => abort("unexpected error: \{error.message()}")
  }
  assert_eq(xdg_linux, "/xdg/cache")
  // Empty XDG falls back to the platform HOME default.
  let empty_xdg = @extractor.cache_base_from_env_values(Some(""), Some("/home/me"), 1)
    catch {
    error => abort("unexpected error: \{error.message()}")
  }
  assert_eq(empty_xdg, "/home/me/.cache")
  let root_home = @extractor.cache_base_from_env_values(None, Some("/"), 0) catch {
    error => abort("unexpected error: \{error.message()}")
  }
  assert_eq(root_home, "/Library/Caches")
  // Invalid relative or traversal values are rejected rather than falling back.
  let rejected_xdg = try {
    ignore(@extractor.cache_base_from_env_values(Some("relative"), Some("/home/me"), 1))
    false
  } catch {
    @extractor.CacheError(_) => true
    _ => false
  }
  assert_true(rejected_xdg)
  let rejected_home = try {
    ignore(@extractor.cache_base_from_env_values(None, Some("relative/home"), 0))
    false
  } catch {
    @extractor.CacheError(_) => true
    _ => false
  }
  assert_true(rejected_home)
  let rejected_traversal = try {
    ignore(@extractor.cache_base_from_env_values(None, Some("/home/../me"), 1))
    false
  } catch {
    @extractor.CacheError(_) => true
    _ => false
  }
  assert_true(rejected_traversal)
  let rejected_missing = try {
    ignore(@extractor.cache_base_from_env_values(None, None, 0))
    false
  } catch {
    @extractor.CacheError(_) => true
    _ => false
  }
  assert_true(rejected_missing)
}

///|
test "cache key and staging name grammar" {
  let key = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  assert_true(@extractor.is_cache_key(key))
  assert_false(@extractor.is_cache_key("0123"))
  assert_false(
    @extractor.is_cache_key(
      "0123456789ABCDEF0123456789abcdef0123456789abcdef0123456789abcdef",
    ),
  )
  assert_eq(@extractor.hex_lower(b"\x00\x0f\xa5\xff"), "000fa5ff")
  let random = b"\x01\x23\x45\x67\x89\xab\xcd\xef\xfe\xdc\xba\x98\x76\x54\x32\x10"
  let name = @extractor.make_staging_name(key, 4321, random)
  assert_eq(name, ".tmp-\{key}-4321-0123456789abcdeffedcba9876543210")
  assert_true(@extractor.is_staging_name_for_key(name, key))
  let other_key = "1123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  assert_false(@extractor.is_staging_name_for_key(name, other_key))
  assert_false(@extractor.is_staging_name_for_key(".\{name}", key))
  assert_false(@extractor.is_staging_name_for_key(name + "0", key))
  assert_false(@extractor.is_staging_name_for_key(name + ".lock", key))
  assert_true(
    @extractor.is_staging_name_for_key(
      ".tmp-\{key}-1-abcdefabcdefabcdefabcdefabcdefab",
      key,
    ),
  )
  // Leading-zero pid, nonnumeric pid, uppercase or short random are unrelated.
  assert_false(
    @extractor.is_staging_name_for_key(
      ".tmp-\{key}-0123-0123456789abcdeffedcba9876543210",
      key,
    ),
  )
  assert_false(
    @extractor.is_staging_name_for_key(
      ".tmp-\{key}-abc-0123456789abcdeffedcba9876543210",
      key,
    ),
  )
  assert_false(
    @extractor.is_staging_name_for_key(
      ".tmp-\{key}-42-0123456789ABCDEFFEDCBA9876543210",
      key,
    ),
  )
  assert_false(
    @extractor.is_staging_name_for_key(
      ".tmp-\{key}-42-0123456789abcdeffedcba987654321",
      key,
    ),
  )
  assert_false(@extractor.is_staging_name_for_key("keepme", key))
  assert_false(@extractor.is_staging_name_for_key(".\{key}-42-0123456789abcdeffedcba9876543210", key))
  assert_false(@extractor.is_staging_name_for_key("", key))
}

///|
priv struct TestFile {
  path : String
  data : Bytes
  executable : Bool
}

///|
priv struct TestImage {
  bytes : Bytes
  runtime_size : Int
  payload_size : Int
  manifest_size : Int
}

///|
fn build_test_image(
  files : Array[TestFile],
  runtime : Bytes,
) -> TestImage {
  let entries : Array[@format.Entry] = []
  let chunks : Array[@format.Chunk] = []
  let payload_parts : Array[Bytes] = []
  let payload_hasher = @compression.Sha256::new()
  let mut offset : UInt64 = 0UL
  for file in files {
    let data = file.data
    if data.length() == 0 {
      entries.push(
        @format.Entry::new(
          path=file.path,
          executable=file.executable,
          plaintext_size=0UL,
          plaintext_sha256=@format.sha256_empty,
          first_chunk=0UL,
          chunk_count=0UL,
        ),
      )
    } else {
      let first_chunk = chunks.length().to_uint64()
      let mut chunk_count = 0UL
      let mut position = 0
      while position < data.length() {
        let remaining = data.length() - position
        let take = if remaining > 4194304 {
          4194304
        } else {
          remaining
        }
        let slice : BytesView = data[position:position + take]
        let encoded = @compression.encode_chunk_best(slice, offset) catch {
          error => abort("test encode failed: \{@debug.to_string(error)}")
        }
        chunks.push(encoded.chunk)
        payload_parts.push(encoded.stored_bytes)
        payload_hasher.update(encoded.stored_bytes) catch {
          _ => abort("test payload hash update failed")
        }
        offset = offset + encoded.stored_bytes.length().to_uint64()
        chunk_count += 1UL
        position += take
      }
      entries.push(
        @format.Entry::new(
          path=file.path,
          executable=file.executable,
          plaintext_size=data.length().to_uint64(),
          plaintext_sha256=@format.sha256_bytes(data),
          first_chunk~,
          chunk_count~,
        ),
      )
    }
  }
  let payload_sha = payload_hasher.finalize() catch {
    _ => abort("test payload hash finalize failed")
  }
  let manifest = @format.Manifest::new(entries~, chunks~)
  let metadata = @format.encode_metadata(manifest, payload_sha) catch {
    error => abort("test metadata encode failed: \{@debug.to_string(error)}")
  }
  let payload = test_concat_parts(payload_parts)
  let bytes = test_concat_parts(
    [runtime, payload, metadata.manifest_bytes, metadata.footer_bytes],
  )
  {
    bytes,
    runtime_size: runtime.length(),
    payload_size: payload.length(),
    manifest_size: metadata.manifest_bytes.length(),
  }
}

///|
fn sample_test_image() -> TestImage {
  let runtime = @utf8.encode("DUMMY-RUNTIME-PREFIX-0123456789")
  let repeated = "hello packed v2 world! ".repeat(40)
  let files : Array[TestFile] = [
    { path: "a-empty.txt", data: Bytes::make(0, b'\x00'), executable: false },
    { path: "a.txt", data: @utf8.encode("hello store\n"), executable: false },
    {
      path: "bin/tool.sh",
      data: @utf8.encode("#!/bin/sh\necho hi\n"),
      executable: true,
    },
    { path: "repeat.txt", data: @utf8.encode(repeated), executable: false },
    {
      path: "日本語/émoji 🚀.txt",
      data: @utf8.encode("unicode content"),
      executable: false,
    },
  ]
  build_test_image(files, runtime)
}

///|
fn memory_probe(bytes : Bytes) -> @extractor.ProbeResult {
  let source = @extractor.MemorySource::new(bytes)
  let trait_source : &@extractor.ImageSource = source
  let result = @extractor.probe_source(trait_source)
  trait_source.close()
  result
}

///|
fn load_tail_result(bytes : Bytes) -> @extractor.TailLoad {
  let source = @extractor.MemorySource::new(bytes)
  let trait_source : &@extractor.ImageSource = source
  @extractor.load_tail_image(trait_source)
}

///|
test "tail loader accepts a complete in-memory v2 image and verifies carrier" {
  let image = sample_test_image()
  let loaded = load_tail_result(image.bytes)
  match loaded {
    @extractor.TailValid(packed) => {
      assert_eq(packed.footer().footer_sha256.length(), 32)
      assert_eq(packed.manifest().entries.length(), 5)
      assert_eq(packed.manifest_bytes().length(), image.manifest_size)
      assert_eq(packed.footer_bytes().length(), 256)
      assert_eq(packed.footer().payload_size, image.payload_size.to_uint64())
      assert_eq(packed.image_start(), image.runtime_size.to_uint64())
      let key = packed.cache_key()
      assert_true(@extractor.is_cache_key(key))
      assert_eq(key, @format.sha256_hex(packed.manifest_bytes()))
      @extractor.verify_carrier(packed) catch {
        error => abort("unexpected carrier failure: \{error.message()}")
      }
      packed.close()
    }
    _ => abort("expected @extractor.TailValid for complete image")
  }
  assert_eq(memory_probe(image.bytes), @extractor.Valid)
}

///|
test "tail reader classifies bare runtimes without a v2 footer" {
  let short_runtime = @utf8.encode("tiny bare runtime")
  assert_eq(memory_probe(short_runtime), @extractor.Bare)
  match load_tail_result(short_runtime) {
    @extractor.TailBare => ()
    _ => abort("expected @extractor.TailBare for short runtime")
  }
  let long_runtime = Bytes::make(4096, b'\x5a')
  assert_eq(memory_probe(long_runtime), @extractor.Bare)
  match load_tail_result(long_runtime) {
    @extractor.TailBare => ()
    _ => abort("expected @extractor.TailBare for long unstructured runtime")
  }
}

///|
test "tail reader never degrades a corrupt footer or manifest to bare" {
  let image = sample_test_image()
  let bytes = image.bytes
  let footer_start = bytes.length() - 256
  let manifest_start = footer_start - image.manifest_size
  // Corrupt footer hash only.
  let bad_footer_hash = test_flip_byte(bytes, footer_start + 216)
  match load_tail_result(bad_footer_hash) {
    @extractor.TailInvalid(_) => ()
    _ => abort("corrupt footer hash must be @extractor.TailInvalid")
  }
  let probe_footer = memory_probe(bad_footer_hash)
  match probe_footer {
    Invalid(_) => ()
    _ => abort("corrupt footer hash must probe Invalid")
  }
  // Corrupt only magic_start: magic_end still identifies a packed tail.
  let bad_magic_start = test_patch_byte(bytes, footer_start, 0x00)
  match load_tail_result(bad_magic_start) {
    @extractor.TailInvalid(_) => ()
    _ => abort("corrupt magic_start must not be bare")
  }
  // Corrupt only magic_end.
  let bad_magic_end = test_flip_byte(bytes, footer_start + 255)
  match load_tail_result(bad_magic_end) {
    @extractor.TailInvalid(_) => ()
    _ => abort("corrupt magic_end must not be bare")
  }
  // Corrupt both magics while fixed footer fields survive.
  let both_magics = test_patch_byte(
    test_patch_byte(bytes, footer_start, 0x00),
    footer_start + 255,
    0x00,
  )
  match load_tail_result(both_magics) {
    @extractor.TailInvalid(_) => ()
    _ => abort("surviving footer layout must not be bare")
  }
  // Corrupt footer image_size field (also covered by footer_sha256).
  let bad_size = test_flip_byte(bytes, footer_start + 64)
  match load_tail_result(bad_size) {
    @extractor.TailInvalid(_) => ()
    _ => abort("corrupt image_size must be @extractor.TailInvalid")
  }
  // Corrupt one manifest byte: manifest SHA-256 check rejects it.
  let bad_manifest = test_flip_byte(bytes, manifest_start + 40)
  match load_tail_result(bad_manifest) {
    @extractor.TailInvalid(_) => ()
    _ => abort("corrupt manifest must be @extractor.TailInvalid")
  }
  match memory_probe(bad_manifest) {
    Invalid(_) => ()
    _ => abort("corrupt manifest must probe Invalid")
  }
  // Truncate the image: footer no longer ends at EOF.
  let truncated = bytes[0:bytes.length() - 1].to_owned()
  match load_tail_result(truncated) {
    @extractor.TailInvalid(_) => ()
    _ => abort("truncated image must be @extractor.TailInvalid")
  }
}

///|
test "tail reader rejects corrupt payload through probe and carrier verification" {
  let image = sample_test_image()
  let bytes = image.bytes
  assert_true(image.payload_size > 0)
  // Flip a payload byte inside the runtime-prefixed image payload region.
  let bad_payload = test_flip_byte(bytes, image.runtime_size + 1)
  // Metadata itself still loads; global payload verification must fail.
  match load_tail_result(bad_payload) {
    @extractor.TailValid(packed) => {
      let rejected = try {
        @extractor.verify_carrier(packed)
        false
      } catch {
        @extractor.InvalidImage(_) => true
        _ => false
      }
      assert_true(rejected)
      packed.close()
    }
    _ => abort("metadata should still load when only payload is damaged")
  }
  match memory_probe(bad_payload) {
    Invalid(_) => ()
    _ => abort("corrupt payload must probe Invalid")
  }
}

///|
test "@extractor.split_path_bytes mirrors manifest path defense checks" {
  let parts = @extractor.split_path_bytes("a/b/日本語.txt") catch {
    error => abort("unexpected split failure: \{error.message()}")
  }
  assert_eq(parts.length(), 3)
  assert_eq(parts[0], @utf8.encode("a"))
  assert_eq(parts[2], @utf8.encode("日本語.txt"))
  let rejects = [
    "", "/a", "a/", "a//b", "a/./b", "a/../b", ".",
  ]
  for bad in rejects {
    let rejected = try {
      ignore(@extractor.split_path_bytes(bad))
      false
    } catch {
      @extractor.InvalidImage(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}
