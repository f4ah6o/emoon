///|
/// Execution API call trace recorder with automatic secret redaction
/// (Spec Section 4: record caller, event order, support status, and NEVER log secrets).
#derive(Eq, Debug)
pub(all) struct ApiTraceEntry {
  seq : Int
  module_name : String
  api_name : String
  caller : String
  supported : Bool
  safe_summary : String
}

///|
pub struct ApiTraceRecorder {
  entries : Array[ApiTraceEntry]
  mut next_seq : Int
}

///|
pub fn ApiTraceRecorder::new() -> ApiTraceRecorder {
  { entries: [], next_seq: 1 }
}

///|
/// Redact any key-value summary that appears to reference credentials or tokens.
pub fn redact_sensitive_summary(raw : String) -> String {
  let lower = raw.to_lower()
  if lower.contains("token") ||
    lower.contains("cookie") ||
    lower.contains("secret") ||
    lower.contains("password") ||
    lower.contains("authorization") ||
    lower.contains("session=") {
    "[REDACTED]"
  } else {
    raw
  }
}

///|
pub fn ApiTraceRecorder::record(
  self : ApiTraceRecorder,
  module_name : String,
  api_name : String,
  caller : String,
  supported : Bool,
  summary : String,
) -> ApiTraceEntry {
  let entry : ApiTraceEntry = {
    seq: self.next_seq,
    module_name,
    api_name,
    caller,
    supported,
    safe_summary: redact_sensitive_summary(summary),
  }
  self.next_seq = self.next_seq + 1
  self.entries.push(entry)
  entry
}

///|
pub fn ApiTraceRecorder::len(self : ApiTraceRecorder) -> Int {
  self.entries.length()
}

///|
pub fn ApiTraceRecorder::unsupported_count(self : ApiTraceRecorder) -> Int {
  let mut count = 0
  for e in self.entries {
    if !e.supported {
      count = count + 1
    }
  }
  count
}
