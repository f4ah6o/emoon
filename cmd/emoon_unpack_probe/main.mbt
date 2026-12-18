///|
enum Command {
  ShowHelp
  BadUsage(String)
  Classify(String)
  Extract(String, String?)
  ClassifyV1(String)
  ExtractV1(String, String?)
}

///|
fn usage_text() -> String {
  [
    "usage: emoon-unpack-probe <packed-file> [cache-base]",
    "       emoon-unpack-probe --probe <packed-file>",
    "       emoon-unpack-probe --probe-v1 <packed-file>",
    "       emoon-unpack-probe --extract-v1 <packed-file> [cache-base]",
    "       emoon-unpack-probe --help",
    "",
    "Extract a v2 packed image, or read/extract a legacy v1 packed ELF, through the Pure MoonBit extractor.",
    "",
    "Arguments:",
    "  <packed-file>   Supported strict carrier: ELF64 runtime with exact v2 overlay, or thin arm64 Mach-O with exact __EMOON,__packed section (v2); ELF64 runtime with exact Packed Format v1 tail overlay (--probe-v1/--extract-v1)",
    "  [cache-base]    Absolute cache base; when omitted XDG_CACHE_HOME/HOME select it (v1 default follows the existing v2 platform rule; cache namespace is emoon/packed-v1/<key>)",
    "  --probe         Classify the v2 image (valid/bare/invalid) and verify its payload without extracting",
    "  --probe-v1      Read-only legacy v1 probe: footer/manifest/payload hashes and strict ELF64 carrier (valid/bare/invalid), never extracts",
    "  --extract-v1    Extract a legacy v1 image into emoon/packed-v1/<manifest-sha256> (cold/warm cache) using the native zstd backend",
    "  -h, --help      Show this help and exit",
    "",
    "On success prints the absolute extraction root path (or 'valid' for probes) and exits 0.",
    "Exit status: 0 success/probe valid, 3 bare image, 1 invalid image or error, 2 usage error.",
  ].join("\n")
}

///|
fn parse_args(args : Array[String]) -> Command {
  let count = args.length()
  if count == 2 {
    let first = args[1]
    if first == "--help" || first == "-h" {
      return ShowHelp
    }
    if first == "--probe" {
      return BadUsage("missing <packed-file> after --probe")
    }
    if first == "--probe-v1" {
      return BadUsage("missing <packed-file> after --probe-v1")
    }
    if first == "--extract-v1" {
      return BadUsage("missing <packed-file> after --extract-v1")
    }
    return Extract(first, None)
  }
  if count == 3 {
    if args[1] == "--probe" {
      return Classify(args[2])
    }
    if args[1] == "--probe-v1" {
      return ClassifyV1(args[2])
    }
    if args[1] == "--extract-v1" {
      return ExtractV1(args[2], None)
    }
    if args[1] == "--help" || args[1] == "-h" {
      return BadUsage("--help takes no other arguments")
    }
    if args[1] == "--probe" || args[1] == "--probe-v1" {
      return BadUsage("missing probe path")
    }
    return Extract(args[1], Some(args[2]))
  }
  if count == 4 && args[1] == "--extract-v1" {
    return ExtractV1(args[2], Some(args[3]))
  }
  BadUsage(
    "expected <packed-file> [cache-base], --probe <packed-file>, --probe-v1 <packed-file>, or --extract-v1 <packed-file> [cache-base]",
  )
}

///|
fn run_classify(path : String) -> Int {
  match @extractor.probe_file(path) {
    @extractor.Bare => {
      eprintln("emoon-unpack-probe: bare")
      3
    }
    @extractor.Invalid(message) => {
      eprintln("emoon-unpack-probe: invalid packed image: \{message}")
      1
    }
    @extractor.Valid => {
      println("valid")
      0
    }
  }
}

///|
fn run_classify_v1(path : String) -> Int {
  match @extractor.probe_legacy_file(path) {
    @extractor.LegacyBare => {
      eprintln("emoon-unpack-probe: bare")
      3
    }
    @extractor.LegacyInvalid(message) => {
      eprintln("emoon-unpack-probe: invalid legacy v1 packed image: \{message}")
      1
    }
    @extractor.LegacyValid => {
      println("valid")
      0
    }
  }
}

///|
fn main {
  // Disk-full simulations with RLIMIT_FSIZE must surface EFBIG as an error
  // instead of terminating the process on SIGXFSZ.
  @platform.ignore_sigxfsz()
  let command = parse_args(@env.args())
  let code = match command {
    ShowHelp => {
      println(usage_text())
      0
    }
    BadUsage(message) => {
      eprintln("emoon-unpack-probe: \{message}")
      eprintln(usage_text())
      2
    }
    Classify(path) => run_classify(path)
    ClassifyV1(path) => run_classify_v1(path)
    ExtractV1(path, base) => {
      try {
        let root = match base {
          Some(cache_base) => @extractor.extract_legacy_file(path, cache_base)
          None => @extractor.extract_legacy_file_from_env(path)
        }
        println(root)
        0
      } catch {
        @extractor.BareImage => {
          eprintln("emoon-unpack-probe: bare")
          3
        }
        @extractor.InvalidImage(message) => {
          eprintln("emoon-unpack-probe: invalid legacy v1 packed image: \{message}")
          1
        }
        @extractor.CacheError(message) => {
          eprintln("emoon-unpack-probe: error: \{message}")
          1
        }
        @extractor.IoError(message) => {
          eprintln("emoon-unpack-probe: error: \{message}")
          1
        }
      }
    }
    Extract(path, base) => {
      try {
        let root = match base {
          Some(cache_base) => @extractor.extract_file(path, cache_base)
          None => @extractor.extract_file_from_env(path)
        }
        println(root)
        0
      } catch {
        @extractor.BareImage => {
          eprintln("emoon-unpack-probe: bare")
          3
        }
        @extractor.InvalidImage(message) => {
          eprintln("emoon-unpack-probe: invalid packed image: \{message}")
          1
        }
        @extractor.CacheError(message) => {
          eprintln("emoon-unpack-probe: error: \{message}")
          1
        }
        @extractor.IoError(message) => {
          eprintln("emoon-unpack-probe: error: \{message}")
          1
        }
      }
    }
  }
  @env.exit(code)
}
