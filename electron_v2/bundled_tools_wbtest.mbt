///|
test "BundledToolRegistry classifies Prototype vs CompleteCompat and blocks tool-Node for runtime roles (Spec 5.3)" {
  let proto = BundledToolRegistry::new()
  assert_eq(proto.compatibility_label(), BuildCompatibilityLabel::Prototype)
  proto.add({
    name: "python",
    version: "3.12",
    role: ToolRole::UserToolOnly,
    packed_bytes: 15_000_000,
    unpacked_bytes: 45_000_000,
    present: false,
  })
  assert_eq(proto.compatibility_label(), BuildCompatibilityLabel::Prototype)

  let full = BundledToolRegistry::new()
  full.add({
    name: "python",
    version: "3.12",
    role: ToolRole::UserToolOnly,
    packed_bytes: 15_000_000,
    unpacked_bytes: 45_000_000,
    present: true,
  })
  full.add({
    name: "pnpm",
    version: "11.28.5",
    role: ToolRole::PackageManager,
    packed_bytes: 3_000_000,
    unpacked_bytes: 9_000_000,
    present: true,
  })
  assert_eq(full.compatibility_label(), BuildCompatibilityLabel::CompleteCompat)
  assert_eq(full.total_unpacked_bytes(), 54_000_000)

  // Bundled tool Node must NEVER run Main, Renderer, or Host
  assert_true(allow_tool_for_runtime_role("tool-node", "main") is Err(_))
  assert_true(allow_tool_for_runtime_role("tool-node", "renderer") is Err(_))
  assert_true(allow_tool_for_runtime_role("tool-node", "host") is Err(_))
  assert_true(allow_tool_for_runtime_role("tool-node", "plugin-install") is Ok(_))
}
