fn plan_error(entries : Array[@builder.SourceEntry]) -> String {
  try {
    ignore(@builder.plan_entries(entries))
    "NO_ERROR"
  } catch {
    @builder.BuildError(message) => message
  }
}

fn builder_new_error(
  plan : Array[@builder.PlannedEntry],
  level : Int,
) -> String {
  try {
    ignore(@builder.StreamBuilder::new(plan, level=level))
    "NO_ERROR"
  } catch {
    @builder.BuildError(message) => message
  }
}

fn stream_error(_builder : @builder.StreamBuilder, action : () -> Unit raise @builder.BuildError) -> String {
  try {
    action()
    "NO_ERROR"
  } catch {
    @builder.BuildError(message) => message
  }
}

test "plan_entries sorts bytewise by UTF-8 path and preserves flags" {
  let entries : Array[@builder.SourceEntry] = [
    @builder.SourceEntry::new("z.txt"),
    @builder.SourceEntry::new("a/b.txt", executable=true),
    @builder.SourceEntry::new("a-2.txt"),
    @builder.SourceEntry::new(".hidden"),
    @builder.SourceEntry::new("B.txt"),
  ]
  let plan = @builder.plan_entries(entries) catch {
    @builder.BuildError(message) => fail("unexpected plan error: \{message}")
  }
  let paths : Array[String] = []
  for item in plan {
    paths.push(item.path)
  }
  assert_eq(
    paths,
    [".hidden", "B.txt", "a-2.txt", "a/b.txt", "z.txt"],
  )
  assert_false(plan[0].executable)
  assert_true(plan[3].executable)
  assert_false(plan[4].executable)
  // The caller's input array is not reordered.
  assert_eq(entries[0].path_bytes, @utf8.encode("z.txt"))
}

test "plan_entries rejects duplicate paths" {
  let message = plan_error([
    @builder.SourceEntry::new("same.txt"),
    @builder.SourceEntry::new("same.txt"),
  ])
  assert_true(message.contains("duplicate path"))
}

test "plan_entries rejects caseless collisions" {
  let message = plan_error([
    @builder.SourceEntry::new("Readme"),
    @builder.SourceEntry::new("readme"),
  ])
  assert_true(message.contains("caseless path collision"))
  let folded = plan_error([
    @builder.SourceEntry::new("Stra\u{00DF}e"),
    @builder.SourceEntry::new("STRASSE"),
  ])
  assert_true(folded.contains("caseless path collision"))
}

test "plan_entries rejects directory and file conflicts" {
  let message = plan_error([
    @builder.SourceEntry::new("a"),
    @builder.SourceEntry::new("a/b"),
  ])
  assert_true(message.contains("directory/file conflict"))
  // Plain prefix sharing is allowed: a and ab are distinct files.
  let plan = @builder.plan_entries([
    @builder.SourceEntry::new("a"),
    @builder.SourceEntry::new("ab"),
  ]) catch {
    @builder.BuildError(message) => fail("unexpected conflict error: \{message}")
  }
  assert_eq(plan.length(), 2)
}

test "plan_entries rejects non-NFC, invalid UTF-8, and control characters" {
  let nfd = plan_error([@builder.SourceEntry::new("cafe\u{0301}")])
  assert_true(nfd.contains("PathNotNfc"))
  let nfc = @builder.plan_entries([@builder.SourceEntry::new("caf\u{00E9}")]) catch {
    @builder.BuildError(message) => fail("unexpected NFC error: \{message}")
  }
  assert_eq(nfc.length(), 1)

  let invalid_utf8 = @builder.SourceEntry::raw(
    Bytes::from_array([b'a', b'\xff', b'b']),
  )
  let invalid = plan_error([invalid_utf8])
  assert_true(invalid.contains("PathInvalidUtf8"))

  let control = plan_error([@builder.SourceEntry::new("bad\nname")])
  assert_true(control.contains("PathAsciiControl"))
  let backslash = plan_error([@builder.SourceEntry::new("bad\\name")])
  assert_true(backslash.contains("PathBackslash"))
  let absolute = plan_error([@builder.SourceEntry::new("/etc/passwd")])
  assert_true(absolute.contains("PathAbsolute"))
  let dotdot = plan_error([@builder.SourceEntry::new("../escape")])
  assert_true(dotdot.contains("PathDotComponent"))
}

test "StreamBuilder validates sortedness and level" {
  let unsorted : Array[@builder.PlannedEntry] = [
    { path: "b", executable: false },
    { path: "a", executable: false },
  ]
  assert_true(
    builder_new_error(unsorted, 6).contains("not sorted bytewise"),
  )
  let duplicate : Array[@builder.PlannedEntry] = [
    { path: "a", executable: false },
    { path: "a", executable: false },
  ]
  assert_true(builder_new_error(duplicate, 6).contains("duplicate path"))
  let valid : Array[@builder.PlannedEntry] = [
    { path: "a", executable: false },
  ]
  assert_true(builder_new_error(valid, -1).contains("invalid deflate level"))
  assert_true(builder_new_error(valid, 10).contains("invalid deflate level"))
  ignore(
    @builder.StreamBuilder::new(valid, level=0) catch {
      @builder.BuildError(message) => fail("level 0 should be accepted: \{message}")
    },
  )
  ignore(
    @builder.StreamBuilder::new(valid, level=9) catch {
      @builder.BuildError(message) => fail("level 9 should be accepted: \{message}")
    },
  )
}

test "StreamBuilder enforces streaming state and chunk rules" {
  let plan = @builder.plan_entries([
    @builder.SourceEntry::new("a.bin"),
    @builder.SourceEntry::new("b.bin"),
  ]) catch {
    @builder.BuildError(message) => fail("unexpected plan error: \{message}")
  }
  let builder = @builder.StreamBuilder::new(plan)
  let small = @utf8.encode("small")
  assert_true(
    stream_error(builder, () => { ignore(builder.feed_chunk(small[:])) })
      .contains("no file is open"),
  )
  assert_true(
    stream_error(builder, () => { builder.end_file() }).contains("no file is open"),
  )
  assert_true(
    stream_error(builder, () => { ignore(builder.finish()) }).contains("not all planned files"),
  )
  builder.begin_file() catch {
    @builder.BuildError(message) => fail("begin_file failed: \{message}")
  }
  assert_true(
    stream_error(builder, () => { builder.begin_file() }).contains("already open"),
  )
  assert_true(
    stream_error(builder, () => { ignore(builder.feed_chunk(Bytes::make(0, b'\x00')[:])) })
      .contains("must not be empty"),
  )
  let oversized = Bytes::make(@compression.max_chunk_plaintext + 1, b'x')
  assert_true(
    stream_error(builder, () => { ignore(builder.feed_chunk(oversized[:])) })
      .contains("exceeds the 4 MiB limit"),
  )
  ignore(
    builder.feed_chunk(small[:]) catch {
      @builder.BuildError(message) => fail("feed failed: \{message}")
    },
  )
  // A second chunk after a short chunk would make the first non-final chunk
  // shorter than 4 MiB.
  assert_true(
    stream_error(builder, () => { ignore(builder.feed_chunk(small[:])) })
      .contains("non-final chunk is shorter than 4 MiB"),
  )
  assert_true(
    stream_error(builder, () => { ignore(builder.finish()) }).contains("still open"),
  )
}

fn sha256_of(parts : Array[Bytes]) -> Bytes raise @compression.CompressionError {
  let hasher = @compression.Sha256::new()
  for part in parts {
    hasher.update(part[:])
  }
  hasher.finalize()
}

test "streaming pack produces verified metadata, chunk mapping, and empty files" {
  let plan = @builder.plan_entries([
    @builder.SourceEntry::new("z/last.txt", executable=false),
    @builder.SourceEntry::new("a.txt", executable=false),
    @builder.SourceEntry::new("empty.bin", executable=false),
    @builder.SourceEntry::new("run.sh", executable=true),
    @builder.SourceEntry::new("big.bin", executable=false),
  ]) catch {
    @builder.BuildError(message) => fail("unexpected plan error: \{message}")
  }
  assert_eq(
    plan.map(fn(entry) { entry.path }),
    ["a.txt", "big.bin", "empty.bin", "run.sh", "z/last.txt"],
  )
  let builder = @builder.StreamBuilder::new(plan, level=6)
  let stored_parts : Array[Bytes] = []
  let plaintext_parts : Array[Bytes] = []
  let plaintext_shas : Array[Bytes] = []
  let first = @utf8.encode("hello world\n")
  let second = @utf8.encode("compress me: " + "abcabcabc".repeat(50))
  let third = @utf8.encode("#!/bin/sh\necho hi\n")
  let tail = @utf8.encode("tail")
  let big_first = Bytes::make(@compression.max_chunk_plaintext, b'A')
  let expected_plaintext : Array[Array[Bytes]] = [
    [first],
    [big_first, tail],
    [],
    [third],
    [second],
  ]
  let mut file_index = 0
  for chunks in expected_plaintext {
    builder.begin_file() catch {
      @builder.BuildError(message) => fail("begin_file failed: \{message}")
    }
    for chunk in chunks {
      let stored = builder.feed_chunk(chunk[:]) catch {
        @builder.BuildError(message) => fail("feed_chunk failed: \{message}")
      }
      stored_parts.push(stored)
      plaintext_parts.push(chunk)
    }
    builder.end_file() catch {
      @builder.BuildError(message) => fail("end_file failed: \{message}")
    }
    plaintext_shas.push(
      sha256_of(chunks) catch {
        _ => fail("plaintext sha failed")
      },
    )
    file_index += 1
  }
  assert_eq(file_index, 5)
  let encoded = builder.finish() catch {
    @builder.BuildError(message) => fail("finish failed: \{message}")
  }
  assert_true(builder.is_finished())
  assert_eq(encoded.footer_bytes.length(), 256)
  assert_eq(encoded.manifest_bytes.length().to_uint64(), {
    let decoded = @format.decode_metadata(encoded.footer_bytes, encoded.manifest_bytes) catch {
      _ => fail("decode_metadata failed")
    }
    decoded.footer.manifest_size
  })
  let metadata = @format.decode_metadata(encoded.footer_bytes, encoded.manifest_bytes) catch {
    _ => fail("decode_metadata failed")
  }
  let footer = metadata.footer
  let manifest = metadata.manifest
  assert_eq(manifest.entries.length(), 5)
  // a.txt, run.sh, and z/last.txt each use one chunk; big.bin uses two;
  // empty.bin uses zero. Total chunks = 5.
  assert_eq(manifest.chunks.length(), 5)
  assert_eq(footer.entry_count, 5UL)
  assert_eq(footer.chunk_count, 5UL)
  assert_eq(footer.payload_offset, 0UL)
  assert_eq(footer.manifest_offset, footer.payload_size)
  assert_eq(
    footer.image_size,
    footer.payload_size + footer.manifest_size + 256UL,
  )
  let payload_digest = sha256_of(stored_parts) catch {
    _ => fail("payload sha failed")
  }
  assert_eq(footer.payload_sha256, payload_digest)
  assert_eq(builder.payload_size(), footer.payload_size)
  let expected_uncompressed = first.length().to_uint64() +
    big_first.length().to_uint64() + tail.length().to_uint64() +
    third.length().to_uint64() + second.length().to_uint64()
  assert_eq(builder.uncompressed_size(), expected_uncompressed)

  // Chunk records are contiguous from zero and each stored part decodes back
  // to its exact plaintext chunk.
  let mut expected_offset : UInt64 = 0UL
  let mut part_index = 0
  let mut global_chunk = 0
  let mut entry_index = 0
  for entry in manifest.entries {
    let expected_chunks = expected_plaintext[entry_index]
    assert_eq(entry.plaintext_size, {
      let mut size : UInt64 = 0UL
      for part in expected_chunks {
        size += part.length().to_uint64()
      }
      size
    })
    assert_eq(entry.plaintext_sha256, plaintext_shas[entry_index])
    if entry.plaintext_size == 0UL {
      assert_eq(entry.first_chunk, 0UL)
      assert_eq(entry.chunk_count, 0UL)
      assert_eq(entry.plaintext_sha256, @format.sha256_empty)
    } else {
      assert_eq(entry.first_chunk, global_chunk.to_uint64())
      assert_eq(entry.chunk_count, expected_chunks.length().to_uint64())
      let mut sum : UInt64 = 0UL
      let mut local_idx = 0
      while local_idx < entry.chunk_count.to_int() {
        let chunk = manifest.chunks[global_chunk]
        assert_eq(chunk.stored_offset, expected_offset)
        expected_offset += chunk.stored_length
        sum += chunk.plaintext_length.to_uint64()
        let plain = @compression.decode_chunk_verified(chunk, stored_parts[part_index][:]) catch {
          _ => fail("decode_chunk_verified failed")
        }
        assert_eq(plain, plaintext_parts[part_index])
        part_index += 1
        global_chunk += 1
        local_idx += 1
      }
      assert_eq(sum, entry.plaintext_size)
    }
    entry_index += 1
  }
  assert_eq(part_index, stored_parts.length())
  assert_eq(global_chunk, manifest.chunks.length())
  assert_eq(expected_offset, footer.payload_size)
  assert_true(
    manifest.entries.any(fn(entry) { entry.path == "run.sh" && entry.executable }),
  )
  assert_true(
    manifest.entries.any(fn(entry) { entry.path == "a.txt" && !entry.executable }),
  )
  assert_true(
    manifest.entries.any(fn(entry) { entry.path == "empty.bin" && entry.plaintext_size == 0UL }),
  )

  // Per-chunk best-of selection: compressible input becomes deflate, while
  // tiny/incompressible chunks fall back to store.
  let big_chunk = manifest.chunks[1]
  assert_eq(big_chunk.codec, @format.Codec::Deflate)
  assert_true(big_chunk.stored_length < big_chunk.plaintext_length.to_uint64())
  let tiny_chunk = manifest.chunks[0]
  assert_eq(tiny_chunk.codec, @format.Codec::Store)
  assert_eq(tiny_chunk.stored_length, tiny_chunk.plaintext_length.to_uint64())
}

test "streaming pack with store level and empty plan round-trips" {
  let empty_plan = @builder.plan_entries([]) catch {
    @builder.BuildError(message) => fail("unexpected empty plan error: \{message}")
  }
  let empty_builder = @builder.StreamBuilder::new(empty_plan)
  let empty_encoded = empty_builder.finish() catch {
    @builder.BuildError(message) => fail("empty finish failed: \{message}")
  }
  let empty_meta = @format.decode_metadata(empty_encoded.footer_bytes, empty_encoded.manifest_bytes) catch {
    _ => fail("empty metadata failed decode")
  }
  assert_eq(empty_meta.manifest.entries.length(), 0)
  assert_eq(empty_meta.manifest.chunks.length(), 0)
  assert_eq(empty_meta.footer.payload_size, 0UL)
  assert_eq(empty_meta.footer.payload_sha256, @compression.Sha256::new().finalize() catch {
    _ => fail("sha empty failed")
  })

  let plan = @builder.plan_entries([
    @builder.SourceEntry::new("empty"),
    @builder.SourceEntry::new("random.bin"),
  ]) catch {
    @builder.BuildError(message) => fail("unexpected plan error: \{message}")
  }
  let builder = @builder.StreamBuilder::new(plan, level=0)
  builder.begin_file() catch {
    @builder.BuildError(message) => fail("begin empty failed: \{message}")
  }
  builder.end_file() catch {
    @builder.BuildError(message) => fail("end empty failed: \{message}")
  }
  builder.begin_file() catch {
    @builder.BuildError(message) => fail("begin random failed: \{message}")
  }
  let mut state : UInt64 = 0x9E3779B97F4A7C15UL
  let random = Bytes::makei(4096, fn(_i) {
    state = state * 6364136223846793005UL + 1442695040888963407UL
    (state >> 33).to_byte()
  })
  let stored = builder.feed_chunk(random[:]) catch {
    @builder.BuildError(message) => fail("feed random failed: \{message}")
  }
  builder.end_file() catch {
    @builder.BuildError(message) => fail("end random failed: \{message}")
  }
  let encoded = builder.finish() catch {
    @builder.BuildError(message) => fail("finish store failed: \{message}")
  }
  let meta = @format.decode_metadata(encoded.footer_bytes, encoded.manifest_bytes) catch {
    _ => fail("store metadata decode failed")
  }
  assert_eq(meta.manifest.chunks.length(), 1)
  let chunk = meta.manifest.chunks[0]
  assert_eq(chunk.codec, @format.Codec::Store)
  assert_eq(chunk.stored_offset, 0UL)
  assert_eq(chunk.stored_length, 4096UL)
  assert_eq(stored, random)
  assert_eq(meta.manifest.entries[0].plaintext_size, 0UL)
  assert_eq(meta.manifest.entries[1].first_chunk, 0UL)
  assert_eq(meta.manifest.entries[1].chunk_count, 1UL)
  assert_eq(meta.footer.payload_sha256, @format.sha256_bytes(random[:]))

  // Forced store ignores the numeric deflate level and always emits store,
  // even for highly compressible input.
  let store_plan = @builder.plan_entries([
    @builder.SourceEntry::new("compressible.txt"),
  ]) catch {
    @builder.BuildError(message) => fail("unexpected store plan error: \{message}")
  }
  let store_builder = @builder.StreamBuilder::new(
    store_plan,
    level=99,
    codec=@format.Codec::Store,
  ) catch {
    @builder.BuildError(message) => fail("store builder should ignore level: \{message}")
  }
  store_builder.begin_file() catch {
    @builder.BuildError(message) => fail("begin store failed: \{message}")
  }
  let compressible = Bytes::make(4096, b'A')
  let store_bytes = store_builder.feed_chunk(compressible[:]) catch {
    @builder.BuildError(message) => fail("feed store failed: \{message}")
  }
  store_builder.end_file() catch {
    @builder.BuildError(message) => fail("end store failed: \{message}")
  }
  let store_encoded = store_builder.finish() catch {
    @builder.BuildError(message) => fail("finish forced store failed: \{message}")
  }
  let store_meta = @format.decode_metadata(store_encoded.footer_bytes, store_encoded.manifest_bytes) catch {
    _ => fail("forced store metadata decode failed")
  }
  assert_eq(store_meta.manifest.chunks.length(), 1)
  assert_eq(store_meta.manifest.chunks[0].codec, @format.Codec::Store)
  assert_eq(store_bytes, compressible)
  assert_eq(store_meta.footer.payload_size, 4096UL)
}
