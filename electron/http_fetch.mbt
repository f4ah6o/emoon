///|
#borrow(cmd)
extern "C" fn c_system(cmd : Bytes) -> Int = "system"

///|
let fetch_seq : Ref[Int] = Ref(0)

///|
fn c_string_bytes(s : String) -> Bytes {
  let buf = Buffer(capacity=s.length() + 1)
  for ch in s {
    let cp = ch.to_int()
    if cp < 0x80 {
      buf.write_byte(cp.to_byte())
    } else if cp < 0x800 {
      buf.write_byte((0xC0 | (cp >> 6)).to_byte())
      buf.write_byte((0x80 | (cp & 0x3F)).to_byte())
    } else if cp < 0x10000 {
      buf.write_byte((0xE0 | (cp >> 12)).to_byte())
      buf.write_byte((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      buf.write_byte((0x80 | (cp & 0x3F)).to_byte())
    } else {
      buf.write_byte((0xF0 | (cp >> 18)).to_byte())
      buf.write_byte((0x80 | ((cp >> 12) & 0x3F)).to_byte())
      buf.write_byte((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      buf.write_byte((0x80 | (cp & 0x3F)).to_byte())
    }
  }
  buf.write_byte(b'\x00')
  buf.contents()
}

///|
/// Validate that a URL is an `http://` or `https://` URL without control chars.
pub fn is_valid_http_url(url : String) -> Bool {
  if !(url.has_prefix("http://") || url.has_prefix("https://")) {
    return false
  }
  for ch in url {
    let code = ch.to_int()
    if code < 0x20 || code == 0x7F {
      return false
    }
  }
  true
}

///|
/// Normalize an HTTP method string against an allowlist of standard verbs.
pub fn normalize_http_method(meth : String) -> String {
  let upper = meth.trim().to_owned().to_upper()
  match upper {
    "GET" | "POST" | "PUT" | "PATCH" | "DELETE" | "HEAD" | "OPTIONS" => upper
    _ => "GET"
  }
}

///|
/// Escape a string safely for POSIX single-quoted shell arguments.
pub fn shell_quote_single(s : String) -> String {
  let buf = StringBuilder()
  buf.write_char('\'')
  for ch in s {
    if ch == '\'' {
      buf.write_string("'\\''")
    } else {
      buf.write_char(ch)
    }
  }
  buf.write_char('\'')
  buf.to_string()
}

///|
fn parse_status_code(line : String) -> Int {
  let trimmed = line.trim().to_owned()
  let mut acc = 0
  let mut any = false
  for ch in trimmed {
    if ch >= '0' && ch <= '9' {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
      any = true
    } else {
      break
    }
  }
  if any {
    acc
  } else {
    0
  }
}

///|
fn remove_quiet(path : String) -> Unit {
  try {
    @fs.remove_file(path)
  } catch {
    _ => ()
  }
}

///|
/// Perform a live OS HTTP/HTTPS request using the system `curl` transport.
/// Supports HTTP/HTTPS, redirects, standard methods, and JSON/text bodies.
pub fn live_http_fetch(
  url : String,
  meth : String,
  body : String,
  timeout_sec? : Int = 15,
) -> FetchResponse {
  if !is_valid_http_url(url) {
    return FetchResponse::new(
      400,
      "{\"error\":\"invalid or unsupported URL scheme\"}",
    )
  }
  let method_norm = normalize_http_method(meth)
  let timeout = if timeout_sec > 0 { timeout_sec } else { 15 }
  fetch_seq.val = fetch_seq.val + 1
  let seq = fetch_seq.val.to_string()
  let resp_path = "/tmp/emoon-live-fetch-" + seq + "-body.tmp"
  let meta_path = "/tmp/emoon-live-fetch-" + seq + "-meta.tmp"
  let req_path = "/tmp/emoon-live-fetch-" + seq + "-req.tmp"

  let mut has_req_file = false
  let cmd = StringBuilder()
  cmd.write_string("curl -sS -L --max-time ")
  cmd.write_string(timeout.to_string())
  cmd.write_string(" -X ")
  cmd.write_string(method_norm)
  if body != "" && method_norm != "GET" && method_norm != "HEAD" {
    try {
      @fs.write_string_to_file(req_path, body)
      has_req_file = true
      cmd.write_string(" -H 'Content-Type: application/json' --data-binary @")
      cmd.write_string(shell_quote_single(req_path))
    } catch {
      _ => ()
    }
  }
  cmd.write_string(" -o ")
  cmd.write_string(shell_quote_single(resp_path))
  cmd.write_string(" -w '%{http_code}\\n%{content_type}' ")
  cmd.write_string(shell_quote_single(url))
  cmd.write_string(" > ")
  cmd.write_string(shell_quote_single(meta_path))
  cmd.write_string(" 2>/dev/null")

  let rc = c_system(c_string_bytes(cmd.to_string()))
  let meta_raw = try {
    @fs.read_file_to_string(meta_path)
  } catch {
    _ => ""
  }
  let resp_body = try {
    @fs.read_file_to_string(resp_path)
  } catch {
    _ => ""
  }
  remove_quiet(resp_path)
  remove_quiet(meta_path)
  if has_req_file {
    remove_quiet(req_path)
  }

  let mut status = 0
  let mut content_type = "application/json"
  let mut line_idx = 0
  for line_view in meta_raw.split("\n") {
    let line = line_view.to_owned().trim().to_owned()
    if line_idx == 0 {
      status = parse_status_code(line)
    } else if line_idx == 1 && line != "" {
      content_type = line
    }
    line_idx = line_idx + 1
  }
  if rc != 0 && status == 0 {
    return FetchResponse::new(502, "{\"error\":\"network request failed\"}")
  }
  if status == 0 {
    status = 200
  }
  FetchResponse::new(status, resp_body, content_type~)
}

///|
/// Construct a `FetchHandler` backed by live OS HTTP/HTTPS requests.
pub fn live_http_fetch_handler(timeout_sec? : Int = 15) -> FetchHandler {
  fn(url, meth, body) { live_http_fetch(url, meth, body, timeout_sec~) }
}

///|
/// Return a map of all `.svg` asset paths and raw SVG XML contents in this runtime's bundle.
pub fn ElectronRuntime::svg_assets(
  self : ElectronRuntime,
) -> Map[String, String] {
  self.bundle.svg_assets()
}
