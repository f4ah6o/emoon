test "scan listing length prefix decodes as little-endian u32" {
  let bytes = Bytes::from_array([b'\x04', b'\x03', b'\x02', b'\x01'])
  assert_eq(read_u32_le(bytes, 0), 0x01020304)
  let count = Bytes::from_array([b'\x05', b'\x00', b'\x00', b'\x00'])
  assert_eq(read_u32_le(count, 0), 5)
}
