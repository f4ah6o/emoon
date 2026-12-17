///|
test "overlapping variable cycles include fallback edges but exclude quoted strings" {
  let bad = cyclic_names({
    "--a": variable_edges("var(--b, var(--c))"),
    "--b": ["--a"], "--c": ["--b"], "--d": ["--a"],
    "--e": variable_edges("\"var(--e)\""),
  })
  assert_eq(bad.length(), 3)
  assert_true(bad.contains("--c"))
  assert_eq(cycle_fallback("var(--a,var(--c,rgb(1,2,3)))", bad), Some("rgb(1,2,3)"))
  assert_eq(cycle_fallback("var(--a,1px) var(--b,2px)", bad), None)
}
