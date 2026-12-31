/* Pure C11 unit & adversarial tests for emoon_unpack.c (ASan/UBSan-safe, zero C++). */
#include "emoon_unpack.c"

#include <stdio.h>

static int g_failures = 0;

static void check(bool cond, const char* msg) {
  if (cond) {
    printf("PASS: %s\n", msg);
  } else {
    fprintf(stderr, "FAIL: %s\n", msg);
    g_failures++;
  }
}

static void put_u32le(uint8_t* out, uint32_t v) {
  out[0] = (uint8_t)(v & 0xffU);
  out[1] = (uint8_t)((v >> 8U) & 0xffU);
  out[2] = (uint8_t)((v >> 16U) & 0xffU);
  out[3] = (uint8_t)((v >> 24U) & 0xffU);
}

static void put_u64le(uint8_t* out, uint64_t v) {
  for (unsigned int i = 0; i < 8; ++i) {
    out[i] = (uint8_t)((v >> (i * 8U)) & 0xffU);
  }
}

static void test_path_validation(void) {
  check(valid_relative_path("a.txt", 5), "simple filename accepted");
  check(valid_relative_path("dir/sub/file.bin", 16), "nested relative path accepted");
  check(!valid_relative_path("", 0), "empty path rejected");
  check(!valid_relative_path("/abs/path", 9), "leading slash rejected");
  check(!valid_relative_path("dir/", 4), "trailing slash rejected");
  check(!valid_relative_path("a//b", 4), "empty component rejected");
  check(!valid_relative_path(".", 1), "dot component rejected");
  check(!valid_relative_path("..", 2), "dotdot component rejected");
  check(!valid_relative_path("a/../b", 6), "mid-path traversal rejected");
  check(!valid_relative_path("a/./b", 5), "mid-path dot rejected");
  check(!valid_relative_path("../escape", 9), "leading traversal rejected");
  const char with_nul[5] = {'a', '\0', 'b', 'c', '\0'};
  check(!valid_relative_path(with_nul, 4), "embedded NUL rejected");

  char norm[MAX_PATH_LENGTH + 1];
  check(normalize_absolute_path("/tmp/cache///sub/", norm, sizeof(norm)) &&
            strcmp(norm, "/tmp/cache/sub") == 0,
        "normalize_absolute_path collapses slashes");
  check(!normalize_absolute_path("relative/path", norm, sizeof(norm)),
        "normalize_absolute_path rejects relative path");
  check(!normalize_absolute_path("/tmp/../etc", norm, sizeof(norm)),
        "normalize_absolute_path rejects traversal");
}

static void test_footer_and_manifest_decode(void) {
  uint8_t fbytes[FOOTER_LENGTH];
  memset(fbytes, 0, sizeof(fbytes));
  memcpy(fbytes, kFooterMagic, 8);
  put_u32le(fbytes + 8, FORMAT_VERSION);
  put_u32le(fbytes + 12, FOOTER_LENGTH);
  put_u64le(fbytes + 16, 4096);
  put_u64le(fbytes + 24, 20);
  put_u64le(fbytes + 32, 4116);
  put_u64le(fbytes + 40, 24);
  put_u64le(fbytes + 112, 0);
  put_u64le(fbytes + 120, 0);

  Sha256Digest csum;
  check(sha256_bytes(fbytes, 128, &csum), "sha256_bytes succeeds on footer");
  memcpy(fbytes + 128, csum.bytes, SHA256_LEN);

  Footer f;
  check(decode_footer(fbytes, &f) && f.payload_offset == 4096 && f.payload_length == 20,
        "valid footer decodes");
  check(validate_footer_geometry(&f, 4096 + 20 + 24 + FOOTER_LENGTH),
        "valid footer geometry passes");
  check(!validate_footer_geometry(&f, 4096 + 20 + 24 + FOOTER_LENGTH + 1),
        "trailing byte after footer rejected");

  fbytes[50] ^= 0x01;
  check(!decode_footer(fbytes, &f), "corrupt footer checksum rejected");
  fbytes[50] ^= 0x01;

  Footer bad_f = f;
  bad_f.payload_offset = UINT64_MAX - 10;
  bad_f.payload_length = 20;
  check(!validate_footer_geometry(&bad_f, UINT64_MAX),
        "overflowing footer geometry rejected");

  uint8_t empty_m[MANIFEST_HEADER_LENGTH];
  memset(empty_m, 0, sizeof(empty_m));
  memcpy(empty_m, kManifestMagic, 8);
  put_u32le(empty_m + 8, FORMAT_VERSION);
  put_u32le(empty_m + 12, 0);
  put_u64le(empty_m + 16, 0);
  ManifestEntry* entries = NULL;
  size_t count = 99;
  check(decode_manifest(empty_m, sizeof(empty_m), 0, 0, &entries, &count) &&
            entries == NULL && count == 0,
        "empty manifest decodes cleanly");

  const char* evil_path = "../etc/passwd";
  size_t evil_len = strlen(evil_path);
  uint8_t evil_m[MANIFEST_HEADER_LENGTH + MANIFEST_ENTRY_FIXED_LENGTH + 32];
  memset(evil_m, 0, sizeof(evil_m));
  memcpy(evil_m, kManifestMagic, 8);
  put_u32le(evil_m + 8, FORMAT_VERSION);
  put_u32le(evil_m + 12, 0);
  put_u64le(evil_m + 16, 1);
  uint8_t* ent = evil_m + MANIFEST_HEADER_LENGTH;
  put_u32le(ent, (uint32_t)evil_len);
  put_u32le(ent + 4, 0);
  put_u64le(ent + 8, 10);
  put_u64le(ent + 16, 0);
  put_u64le(ent + 24, 16);
  memcpy(ent + MANIFEST_ENTRY_FIXED_LENGTH, evil_path, evil_len);
  check(!decode_manifest(evil_m, MANIFEST_HEADER_LENGTH + MANIFEST_ENTRY_FIXED_LENGTH + evil_len,
                         16, 1, &entries, &count),
        "manifest with path traversal entry is rejected");

  const char* ok_path = "safe.txt";
  size_t ok_len = strlen(ok_path);
  put_u32le(ent, (uint32_t)ok_len);
  put_u32le(ent + 4, 2);
  memcpy(ent + MANIFEST_ENTRY_FIXED_LENGTH, ok_path, ok_len);
  check(!decode_manifest(evil_m, MANIFEST_HEADER_LENGTH + MANIFEST_ENTRY_FIXED_LENGTH + ok_len,
                         16, 1, &entries, &count),
        "manifest with non-boolean executable bit is rejected");

  put_u32le(ent + 4, 1);
  check(decode_manifest(evil_m, MANIFEST_HEADER_LENGTH + MANIFEST_ENTRY_FIXED_LENGTH + ok_len,
                        16, 1, &entries, &count) &&
            count == 1 && entries != NULL && entries[0].executable &&
            strcmp(entries[0].path, "safe.txt") == 0,
        "valid single-entry manifest decodes cleanly");
  if (entries != NULL) {
    free(entries[0].path);
    free(entries);
  }
}

int main(void) {
  test_path_validation();
  test_footer_and_manifest_decode();
  if (g_failures != 0) {
    fprintf(stderr, "%d C11 unpack unit test(s) failed\n", g_failures);
    return 1;
  }
  printf("all C11 unpack unit tests passed\n");
  return 0;
}
