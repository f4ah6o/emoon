///|
pub fn fmt_num(v : Double) -> String {
  let scaled = (v * 10.0 + (if v >= 0.0 { 0.5 } else { -0.5 })).to_int()
  let neg = scaled < 0
  let abs_s = if neg { -scaled } else { scaled }
  let whole = abs_s / 10
  let frac = abs_s % 10
  let prefix = if neg { "-" } else { "" }
  if frac == 0 {
    prefix + whole.to_string()
  } else {
    prefix + whole.to_string() + "." + frac.to_string()
  }
}
