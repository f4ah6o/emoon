///|
enum Command {
  ShowHelp
  BadUsage(String)
  Classify(String)
  Extract(String, String?)
}

///|
fn usage_text() -> String {
  [
    "usage: emoon-unpack-probe <packed-file> [cache-base]",
    "       emoon-unpack-probe --probe <packed-file>",
    "       emoon-unpack-probe --help",
    "",
    "Extract a v2 packed image through the Pure MoonBit extractor.",
    "",
    "Arguments:",
    "  <packed-file>   Supported strict carrier: ELF64 runtime with exact v2 overlay, or thin arm64 Mach-O with exact __EMOON,__packed section",
    "  [cache-base]    Absolute cache base; when omitted XDG_CACHE_HOME/HOME select it",
    "  --probe         Classify the image (valid/bare/invalid) and verify its payload without extracting",
    "  -h, --help      Show this help and exit",
    "",
    "On success prints the absolute extraction root path and exits 0.",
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
    return Extract(first, None)
  }
  if count == 3 {
    if args[1] == "--probe" {
      return Classify(args[2])
    }
    if args[1] == "--help" || args[1] == "-h" {
      return BadUsage("--help takes no other arguments")
    }
    return Extract(args[1], Some(args[2]))
  }
  BadUsage("expected <packed-file> [cache-base] or --probe <packed-file>")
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
