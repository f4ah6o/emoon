///|
#derive(Eq, Debug)
enum CompressionChoice {
  StoreChoice
  DeflateChoice
  ZstdChoice
}

///|
#derive(Eq, Debug)
struct Options {
  runtime : String?
  image_only : Bool
  dir : String
  out : String
  compression : CompressionChoice
  level : Int?
}

///|
#derive(Eq, Debug)
enum Command {
  ShowHelp
  PackOptions(Options)
}

///|
#derive(Eq, Debug)
suberror CliError {
  Usage(String)
  Packing(String)
}

///|
fn usage_text() -> String {
  [
    "usage: emoon-pack --runtime <file> --dir <directory> --out <file> [--compression store|deflate|zstd] [--level <n>]",
    "       emoon-pack --image-only --dir <directory> --out <file> [--compression store|deflate|zstd] [--level <n>]",
    "",
    "Pack a runtime executable and a distribution directory into one executable.",
    "With --image-only, write only the self-contained v2 image (no runtime",
    "prefix); use scripts/pack_macos_relink.mjs to inject that image into a",
    "Mach-O runtime's __EMOON,__packed section and ad-hoc sign it.",
    "",
    "Options:",
    "  --runtime <file>       Runtime executable used as the tail-append carrier (symlinks are rejected; Mach-O runtimes are rejected)",
    "  --image-only           Write only the v2 image for Mach-O relinking; cannot be combined with --runtime",
    "  --dir <directory>      Distribution root directory to scan (symlinks are rejected)",
    "  --out <file>           Output file; must be outside the distribution root and not alias the runtime (in tail-append mode)",
    "  --compression <codec>  store, deflate (default), or zstd (native libzstd backend; unavailable on non-native builds)",
    "  --level <n>            deflate: 0-9 (default 6); zstd: 1-19; store ignores the level",
    "  -h, --help             Show this help and exit",
    "",
    "Exit status: 0 success or help, 2 usage/argument error, 1 packing/validation/IO error.",
  ].join("\n")
}

///|
fn parse_compression(text : String) -> CompressionChoice? {
  if text == "store" {
    Some(StoreChoice)
  } else if text == "deflate" {
    Some(DeflateChoice)
  } else if text == "zstd" {
    Some(ZstdChoice)
  } else {
    None
  }
}

///|
/// Strict signed decimal integer parser with a small magnitude bound, so an
/// oversized `--level` is a usage error instead of wrapping.
fn parse_level_text(text : String) -> Int? {
  let length = text.length()
  if length == 0 {
    return None
  }
  let bytes = @utf8.encode(text)
  let mut index = 0
  let mut negative = false
  if bytes[0].to_int() == 0x2D || bytes[0].to_int() == 0x2B {
    negative = bytes[0].to_int() == 0x2D
    index = 1
    if index == length {
      return None
    }
  }
  let mut value = 0
  while index < length {
    let digit = bytes[index].to_int()
    if digit < 0x30 || digit > 0x39 {
      return None
    }
    value = value * 10 + (digit - 0x30)
    if value > 1000000 {
      return None
    }
    index += 1
  }
  if negative {
    Some(-value)
  } else {
    Some(value)
  }
}

///|
fn parse_args(args : Array[String]) -> Command raise CliError {
  let mut runtime : String? = None
  let mut image_only = false
  let mut dir : String? = None
  let mut out : String? = None
  let mut compression = DeflateChoice
  let mut level : Int? = None
  let mut index = 1
  while index < args.length() {
    let argument = args[index]
    if argument == "--help" || argument == "-h" {
      return ShowHelp
    } else if argument == "--image-only" {
      image_only = true
    } else if argument == "--runtime" {
      if index + 1 >= args.length() {
        raise Usage("missing value for --runtime")
      }
      index += 1
      runtime = Some(args[index])
    } else if argument == "--dir" {
      if index + 1 >= args.length() {
        raise Usage("missing value for --dir")
      }
      index += 1
      dir = Some(args[index])
    } else if argument == "--out" {
      if index + 1 >= args.length() {
        raise Usage("missing value for --out")
      }
      index += 1
      out = Some(args[index])
    } else if argument == "--compression" {
      if index + 1 >= args.length() {
        raise Usage("missing value for --compression")
      }
      index += 1
      match parse_compression(args[index]) {
        Some(parsed) => compression = parsed
        None =>
          raise Usage(
            "invalid --compression value \"\{args[index]}\": expected store, deflate, or zstd",
          )
      }
    } else if argument == "--level" {
      if index + 1 >= args.length() {
        raise Usage("missing value for --level")
      }
      index += 1
      match parse_level_text(args[index]) {
        Some(parsed) => level = Some(parsed)
        None => raise Usage("invalid --level value \"\{args[index]}\"")
      }
    } else {
      raise Usage("unknown argument: \{argument}")
    }
    index += 1
  }
  if image_only && runtime is Some(_) {
    raise Usage("--image-only cannot be combined with --runtime")
  }
  if !image_only && runtime is None {
    raise Usage("missing required argument --runtime (or use --image-only)")
  }
  let dir_value = match dir {
    Some(value) => value
    None => raise Usage("missing required argument --dir")
  }
  let out_value = match out {
    Some(value) => value
    None => raise Usage("missing required argument --out")
  }
  PackOptions({
    runtime,
    image_only,
    dir: dir_value,
    out: out_value,
    compression,
    level,
  })
}

///|
/// Validate the compression/level combination before any filesystem access.
/// Store ignores a numeric level; deflate accepts 0-9; zstd accepts 1-19 and
/// is then rejected as an unavailable backend rather than silently mapped.
fn resolve_codec(
  options : Options,
) -> (@format.Codec, Int) raise CliError {
  let requested_level = match options.level {
    Some(value) => value
    None => 6
  }
  match options.compression {
    StoreChoice => (@format.Codec::Store, 6)
    DeflateChoice => {
      if requested_level < 0 || requested_level > 9 {
        raise Usage(
          "invalid --level \{requested_level} for deflate: expected 0-9",
        )
      }
      (@format.Codec::Deflate, requested_level)
    }
    ZstdChoice => {
      if requested_level < 1 || requested_level > 19 {
        raise Usage("invalid --level \{requested_level} for zstd: expected 1-19")
      }
      (@format.Codec::Zstd, requested_level)
    }
  }
}

///|
fn stream_one_file(
  root : @platform.Root,
  path : String,
  stream : @builder.StreamBuilder,
  output : @platform.Output,
  buffer : Bytes,
) -> Unit raise CliError {
  let source = root.open_source(path) catch {
    @platform.PlatformError(message) => raise Packing(message)
  }
  defer source.close()
  stream.begin_file() catch {
    @builder.BuildError(message) => raise Packing(message)
  }
  let max_chunk = @compression.max_chunk_plaintext
  while true {
    let count = source.read_chunk(buffer, max_chunk) catch {
      @platform.PlatformError(message) =>
        raise Packing("cannot read distribution member '\{path}': \{message}")
    }
    if count == 0 {
      break
    }
    let stored = stream.feed_chunk(buffer[:count]) catch {
      @builder.BuildError(message) =>
        raise Packing("cannot pack distribution member '\{path}': \{message}")
    }
    output.write_all(stored) catch {
      @platform.PlatformError(message) => raise Packing(message)
    }
  }
  stream.end_file() catch {
    @builder.BuildError(message) =>
      raise Packing("cannot finish distribution member '\{path}': \{message}")
  }
}

///|
fn verify_bytes_segment(
  reader : @platform.Reader,
  expected : Bytes,
  buffer : Bytes,
) -> Unit raise CliError {
  let max_chunk = @compression.max_chunk_plaintext
  let mut offset = 0
  while offset < expected.length() {
    let remaining = expected.length() - offset
    let want = if remaining < max_chunk { remaining } else { max_chunk }
    let count = reader.read_chunk(buffer, want) catch {
      @platform.PlatformError(message) =>
        raise Packing("cannot verify staged output: \{message}")
    }
    if count != want {
      raise Packing("cannot verify staged output: truncated metadata bytes")
    }
    let mut index = 0
    while index < count {
      if buffer[index] != expected[offset + index] {
        raise Packing("cannot verify staged output: metadata bytes differ from encoded bytes")
      }
      index += 1
    }
    offset += count
  }
}

///|
/// Re-read the staged temporary file through a fresh read-only descriptor and
/// verify its total size, payload SHA-256, exact manifest and footer bytes,
/// and EOF before the builder permits publication.
fn verify_staged_output(
  output : @platform.Output,
  runtime_size : UInt64,
  payload_size : UInt64,
  metadata : @format.EncodedMetadata,
  buffer : Bytes,
) -> Unit raise CliError {
  let reader = output.open_staged_reader() catch {
    @platform.PlatformError(message) =>
      raise Packing("cannot verify staged output: \{message}")
  }
  defer reader.close()
  let manifest_size = metadata.manifest_bytes.length().to_uint64()
  let footer_size = metadata.footer_bytes.length().to_uint64()
  let total_size = runtime_size + payload_size + manifest_size + footer_size
  if reader.size() != total_size {
    raise Packing(
      "cannot verify staged output: expected \{total_size} bytes, found \{reader.size()}",
    )
  }
  let max_chunk = @compression.max_chunk_plaintext
  let mut skip_remaining = runtime_size
  while skip_remaining > 0UL {
    let want = if skip_remaining < max_chunk.to_uint64() {
      skip_remaining.to_int()
    } else {
      max_chunk
    }
    let count = reader.read_chunk(buffer, want) catch {
      @platform.PlatformError(message) =>
        raise Packing("cannot verify staged output: \{message}")
    }
    if count != want {
      raise Packing("cannot verify staged output: runtime prefix is truncated")
    }
    skip_remaining = skip_remaining - count.to_uint64()
  }
  let payload_hasher = @compression.Sha256::new()
  let mut payload_remaining = payload_size
  while payload_remaining > 0UL {
    let want = if payload_remaining < max_chunk.to_uint64() {
      payload_remaining.to_int()
    } else {
      max_chunk
    }
    let count = reader.read_chunk(buffer, want) catch {
      @platform.PlatformError(message) =>
        raise Packing("cannot verify staged output: \{message}")
    }
    if count != want {
      raise Packing("cannot verify staged output: payload is truncated")
    }
    payload_hasher.update(buffer[:count]) catch {
      _ => raise Packing("cannot verify staged output: payload hash update failed")
    }
    payload_remaining = payload_remaining - count.to_uint64()
  }
  let payload_digest = payload_hasher.finalize() catch {
    _ => raise Packing("cannot verify staged output: payload hash finalization failed")
  }
  let expected_payload_digest = metadata.footer_bytes[72:104].to_owned()
  if payload_digest != expected_payload_digest {
    raise Packing("cannot verify staged output: payload SHA-256 mismatch")
  }
  verify_bytes_segment(reader, metadata.manifest_bytes, buffer)
  verify_bytes_segment(reader, metadata.footer_bytes, buffer)
  let extra = reader.read_chunk(buffer, max_chunk) catch {
    @platform.PlatformError(message) =>
      raise Packing("cannot verify staged output: \{message}")
  }
  if extra != 0 {
    raise Packing("cannot verify staged output: trailing bytes after footer")
  }
}

///|
/// Recognise the Mach-O/fat container magic family so a Mach-O runtime can
/// never be silently tail-appended. Arbitrary/non-Mach-O test runtimes remain
/// accepted by the legacy tail-append mode.
fn is_macho_runtime_prefix(buffer : Bytes, count : Int) -> Bool {
  if count < 4 {
    return false
  }
  let magic = buffer[0].to_int() |
    (buffer[1].to_int() << 8) |
    (buffer[2].to_int() << 16) |
    (buffer[3].to_int() << 24)
  // Thin 32/64-bit Mach-O, both endiannesses, and 32/64-bit fat headers.
  magic == 0xfeedfacf ||
  magic == 0xfeedface ||
  magic == 0xcffaedfe ||
  magic == 0xcefaedfe ||
  magic == 0xbebafeca ||
  magic == 0xcafebabe ||
  magic == 0xbfbafeca ||
  magic == 0xcafebabf
}

///|
fn run_pack(options : Options) -> Unit raise CliError {
  let (codec, level) = resolve_codec(options)
  if !@compression.supports_codec(codec) {
    raise Packing("zstd compression backend is unavailable")
  }
  let root = @platform.open_root(options.dir) catch {
    @platform.PlatformError(message) => raise Packing(message)
  }
  defer root.close()
  let runtime : @platform.Reader? = if options.image_only {
    None
  } else {
    match options.runtime {
      Some(path) =>
        Some(
          @platform.open_runtime(path) catch {
            @platform.PlatformError(message) => raise Packing(message)
          },
        )
      None => raise Packing("missing runtime for tail-append packing")
    }
  }
  defer {
    match runtime {
      Some(reader) => reader.close()
      None => ()
    }
  }

  let scanned = root.scan() catch {
    @platform.PlatformError(message) => raise Packing(message)
  }
  let sources : Array[@builder.SourceEntry] = []
  for entry in scanned {
    sources.push(
      @builder.SourceEntry::raw(entry.path_bytes, executable=entry.executable),
    )
  }
  let plan = @builder.plan_entries(sources) catch {
    @builder.BuildError(message) => raise Packing(message)
  }
  let stream = @builder.StreamBuilder::new(plan, level=level, codec=codec) catch {
    @builder.BuildError(message) => raise Packing(message)
  }

  // Output validation happens before any byte is written; the temporary
  // sibling is created outside the input tree and is unlinked on every
  // failure path by the deferred abort below.
  let output = if options.image_only {
    @platform.create_image_output(root, options.out) catch {
      @platform.PlatformError(message) => raise Packing(message)
    }
  } else {
    match runtime {
      Some(reader) =>
        @platform.create_output(root, reader, options.out) catch {
          @platform.PlatformError(message) => raise Packing(message)
        }
      None => raise Packing("missing runtime for tail-append packing")
    }
  }
  defer output.abort()

  let max_chunk = @compression.max_chunk_plaintext
  let buffer = Bytes::make(max_chunk, b'\x00')
  let runtime_size = match runtime {
    Some(reader) => reader.size()
    None => 0UL
  }
  let mut copied : UInt64 = 0UL
  match runtime {
    Some(reader) => {
      let first = reader.read_chunk(buffer, max_chunk) catch {
        @platform.PlatformError(message) =>
          raise Packing("cannot read runtime executable: \{message}")
      }
      if first > 0 && is_macho_runtime_prefix(buffer, first) {
        raise Packing(
          "Mach-O runtimes cannot be tail-appended; use --image-only and scripts/pack_macos_relink.mjs to relink with -sectcreate __EMOON __packed",
        )
      }
      if first > 0 {
        output.write(buffer, 0, first) catch {
          @platform.PlatformError(message) => raise Packing(message)
        }
        copied = copied + first.to_uint64()
      }
      while true {
        let count = reader.read_chunk(buffer, max_chunk) catch {
          @platform.PlatformError(message) =>
            raise Packing("cannot read runtime executable: \{message}")
        }
        if count == 0 {
          break
        }
        output.write(buffer, 0, count) catch {
          @platform.PlatformError(message) => raise Packing(message)
        }
        copied = copied + count.to_uint64()
      }
      if copied == 0UL {
        raise Packing("runtime copy is empty")
      }
      if copied != runtime_size {
        raise Packing("runtime executable changed size while copying")
      }
    }
    None => ()
  }

  let mut index = 0
  while index < plan.length() {
    let entry = plan[index]
    stream_one_file(root, entry.path, stream, output, buffer)
    index += 1
  }

  let metadata = stream.finish() catch {
    @builder.BuildError(message) => raise Packing(message)
  }
  output.write_all(metadata.manifest_bytes) catch {
    @platform.PlatformError(message) => raise Packing(message)
  }
  output.write_all(metadata.footer_bytes) catch {
    @platform.PlatformError(message) => raise Packing(message)
  }
  verify_staged_output(output, runtime_size, stream.payload_size(), metadata, buffer)
  match runtime {
    Some(reader) =>
      output.finish(reader.mode()) catch {
        @platform.PlatformError(message) => raise Packing(message)
      }
    None =>
      output.finish_exact(0o600) catch {
        @platform.PlatformError(message) => raise Packing(message)
      }
  }

  let payload_bytes = stream.payload_size()
  let uncompressed_bytes = stream.uncompressed_size()
  let output_bytes = runtime_size +
    payload_bytes +
    metadata.manifest_bytes.length().to_uint64() +
    metadata.footer_bytes.length().to_uint64()
  if options.image_only {
    println(
      "wrote v2 image: \{plan.length()} files, \{uncompressed_bytes} uncompressed bytes, payload \{payload_bytes} bytes, image \{output_bytes} bytes",
    )
  } else {
    println(
      "packed \{plan.length()} files, \{uncompressed_bytes} uncompressed bytes, payload \{payload_bytes} bytes, output \{output_bytes} bytes",
    )
  }
}

///|
fn run_cli(args : Array[String]) -> Unit raise CliError {
  let command = parse_args(args)
  match command {
    ShowHelp => println(usage_text())
    PackOptions(options) => run_pack(options)
  }
}

///|
fn main {
  let args = @env.args()
  let code = try {
    run_cli(args)
    0
  } catch {
    Usage(message) => {
      eprintln("emoon-pack: \{message}")
      2
    }
    Packing(message) => {
      eprintln("emoon-pack: \{message}")
      1
    }
  }
  @env.exit(code)
}
