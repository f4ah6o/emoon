// Thin bounded Zstandard FFI boundary for packed v2 chunks and legacy v1
// entry frames. All format policy, hashing, metadata and error classification
// stay in MoonBit; this file only calls libzstd and reports a stable error
// category plus a human-readable message.
#ifndef _FILE_OFFSET_BITS
#define _FILE_OFFSET_BITS 64
#endif
#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE
#endif

#include <moonbit.h>

#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "zstd.h"

#define EMOON_ZSTD_MAX_PLAINTEXT 4194304u
#define EMOON_ZSTD_MAX_STORED 8388608u
#define EMOON_ZSTD_IO_CHUNK 65536u

// Stable status categories shared with packed/zstd/*_impl.mbt.
enum {
  EMOON_ZSTD_OK = 0,
  EMOON_ZSTD_INVALID_ARGUMENT = 1,
  EMOON_ZSTD_PLAINTEXT_TOO_LARGE = 2,
  EMOON_ZSTD_STORED_TOO_LARGE = 3,
  EMOON_ZSTD_OUTPUT_TOO_LARGE = 4,
  EMOON_ZSTD_FRAME_MALFORMED = 5,
  EMOON_ZSTD_TRUNCATED = 6,
  EMOON_ZSTD_TRAILING_DATA = 7,
  EMOON_ZSTD_DICTIONARY_REQUIRED = 8,
  EMOON_ZSTD_CHECKSUM_MISMATCH = 9,
  EMOON_ZSTD_COMPRESS_FAILED = 10,
  EMOON_ZSTD_DECOMPRESS_FAILED = 11,
  EMOON_ZSTD_IO_FAILED = 12,
  EMOON_ZSTD_OUT_OF_MEMORY = 13
};

static _Thread_local int g_zstd_code = EMOON_ZSTD_OK;
static _Thread_local char g_zstd_error[512];

static void zstd_set_error(int code, const char *message) {
  g_zstd_code = code;
  (void)snprintf(g_zstd_error, sizeof(g_zstd_error), "%s", message ? message : "zstd error");
}

int32_t emoon_packed_zstd_last_code(void) {
  return g_zstd_code;
}

moonbit_bytes_t emoon_packed_zstd_last_error(void) {
  size_t length = strlen(g_zstd_error);
  if (length > (size_t)INT32_MAX) {
    length = (size_t)INT32_MAX;
  }
  moonbit_bytes_t result = moonbit_make_bytes((int32_t)length, 0);
  if (length > 0) {
    memcpy(result, g_zstd_error, length);
  }
  return result;
}

int32_t emoon_packed_zstd_runtime_version(void) {
  return (int32_t)ZSTD_versionNumber();
}

static const uint8_t kZstdMagic[4] = {0x28, 0xb5, 0x2f, 0xfd};
static const uint8_t kEmptyByte = 0;

static int classify_zstd_error_code(ZSTD_ErrorCode code) {
  switch (code) {
    case ZSTD_error_dictionary_wrong:
    case ZSTD_error_dictionary_corrupted:
    case ZSTD_error_dictionaryCreation_failed:
      return EMOON_ZSTD_DICTIONARY_REQUIRED;
    case ZSTD_error_checksum_wrong:
      return EMOON_ZSTD_CHECKSUM_MISMATCH;
    case ZSTD_error_dstSize_tooSmall:
      return EMOON_ZSTD_OUTPUT_TOO_LARGE;
    case ZSTD_error_srcSize_wrong:
      return EMOON_ZSTD_TRUNCATED;
    case ZSTD_error_frameParameter_windowTooLarge:
      return EMOON_ZSTD_OUTPUT_TOO_LARGE;
    default:
      return EMOON_ZSTD_DECOMPRESS_FAILED;
  }
}

static void set_zstd_failure(const char *operation, size_t result) {
  int category;
  if (ZSTD_isError(result)) {
    ZSTD_ErrorCode code = ZSTD_getErrorCode(result);
    category = classify_zstd_error_code(code);
    char buffer[512];
    (void)snprintf(buffer, sizeof(buffer), "%s: %s", operation, ZSTD_getErrorName(result));
    zstd_set_error(category, buffer);
  } else {
    zstd_set_error(EMOON_ZSTD_DECOMPRESS_FAILED, operation);
  }
}

// Compress one bounded plaintext chunk into one regular zstd frame with a
// recorded content size and frame checksum, and no dictionary ID.
// Input: 0..=4 MiB, level 1..=19. Output must be 1..=8 MiB.
moonbit_bytes_t emoon_packed_zstd_compress(moonbit_bytes_t src, int32_t src_len, int32_t level) {
  zstd_set_error(EMOON_ZSTD_OK, "");
  if (src_len < 0 || (uint32_t)src_len > EMOON_ZSTD_MAX_PLAINTEXT) {
    zstd_set_error(EMOON_ZSTD_PLAINTEXT_TOO_LARGE, "zstd plaintext exceeds the 4 MiB limit");
    return moonbit_make_bytes(0, 0);
  }
  if (level < 1 || level > 19) {
    char buffer[128];
    (void)snprintf(buffer, sizeof(buffer), "invalid zstd compression level %d: expected 1-19", (int)level);
    zstd_set_error(EMOON_ZSTD_INVALID_ARGUMENT, buffer);
    return moonbit_make_bytes(0, 0);
  }
  if (src == NULL && src_len > 0) {
    zstd_set_error(EMOON_ZSTD_INVALID_ARGUMENT, "zstd plaintext pointer is null");
    return moonbit_make_bytes(0, 0);
  }
  const void *input = src_len > 0 ? (const void *)src : (const void *)&kEmptyByte;
  ZSTD_CCtx *cctx = ZSTD_createCCtx();
  if (cctx == NULL) {
    zstd_set_error(EMOON_ZSTD_OUT_OF_MEMORY, "failed to allocate zstd compression context");
    return moonbit_make_bytes(0, 0);
  }
  size_t result = ZSTD_CCtx_setParameter(cctx, ZSTD_c_compressionLevel, (int)level);
  if (!ZSTD_isError(result)) {
    result = ZSTD_CCtx_setParameter(cctx, ZSTD_c_checksumFlag, 1);
  }
  if (!ZSTD_isError(result)) {
    result = ZSTD_CCtx_setParameter(cctx, ZSTD_c_contentSizeFlag, 1);
  }
  if (!ZSTD_isError(result)) {
    result = ZSTD_CCtx_setParameter(cctx, ZSTD_c_dictIDFlag, 0);
  }
  if (ZSTD_isError(result)) {
    ZSTD_ErrorCode code = ZSTD_getErrorCode(result);
    int category = code == ZSTD_error_parameter_outOfBound || code == ZSTD_error_parameter_unsupported
                       ? EMOON_ZSTD_INVALID_ARGUMENT
                       : EMOON_ZSTD_COMPRESS_FAILED;
    char buffer[512];
    (void)snprintf(buffer, sizeof(buffer), "zstd compress parameter: %s", ZSTD_getErrorName(result));
    zstd_set_error(category, buffer);
    ZSTD_freeCCtx(cctx);
    return moonbit_make_bytes(0, 0);
  }
  size_t bound = ZSTD_compressBound((size_t)src_len);
  if (ZSTD_isError(bound)) {
    set_zstd_failure("zstd compressBound", bound);
    ZSTD_freeCCtx(cctx);
    return moonbit_make_bytes(0, 0);
  }
  size_t capacity = bound;
  if (capacity > (size_t)EMOON_ZSTD_MAX_STORED) {
    capacity = (size_t)EMOON_ZSTD_MAX_STORED;
  }
  if (capacity == 0) {
    capacity = 1;
  }
  uint8_t *output = (uint8_t *)malloc(capacity);
  if (output == NULL) {
    zstd_set_error(EMOON_ZSTD_OUT_OF_MEMORY, "failed to allocate zstd compression buffer");
    ZSTD_freeCCtx(cctx);
    return moonbit_make_bytes(0, 0);
  }
  result = ZSTD_compress2(cctx, output, capacity, input, (size_t)src_len);
  (void)ZSTD_freeCCtx(cctx);
  if (ZSTD_isError(result)) {
    ZSTD_ErrorCode code = ZSTD_getErrorCode(result);
    int category = code == ZSTD_error_dstSize_tooSmall
                       ? EMOON_ZSTD_OUTPUT_TOO_LARGE
                       : (code == ZSTD_error_parameter_outOfBound || code == ZSTD_error_parameter_unsupported
                              ? EMOON_ZSTD_INVALID_ARGUMENT
                              : EMOON_ZSTD_COMPRESS_FAILED);
    char buffer[512];
    (void)snprintf(buffer, sizeof(buffer), "zstd compress: %s", ZSTD_getErrorName(result));
    zstd_set_error(category, buffer);
    free(output);
    return moonbit_make_bytes(0, 0);
  }
  if (result == 0 || result > (size_t)EMOON_ZSTD_MAX_STORED) {
    zstd_set_error(EMOON_ZSTD_OUTPUT_TOO_LARGE, "zstd compressed output exceeds the 8 MiB stored limit");
    free(output);
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)result, 0);
  memcpy(bytes, output, result);
  free(output);
  return bytes;
}

// Decode exactly one complete regular zstd frame from memory into exactly
// expected_len bytes (0..=4 MiB). Rejects dictionaries, checksum errors,
// skippable first frames, concatenated/trailing bytes, truncation, and output
// larger than expected_len. Returns an empty byte sequence on both success for
// expected_len == 0 and errors; callers must inspect last_code().
moonbit_bytes_t emoon_packed_zstd_decompress(moonbit_bytes_t src, int32_t src_len, int32_t expected_len) {
  zstd_set_error(EMOON_ZSTD_OK, "");
  if (src_len < 0 || (uint32_t)src_len > EMOON_ZSTD_MAX_STORED) {
    zstd_set_error(EMOON_ZSTD_STORED_TOO_LARGE, "zstd stored input exceeds the 8 MiB limit");
    return moonbit_make_bytes(0, 0);
  }
  if (expected_len < 0 || (uint32_t)expected_len > EMOON_ZSTD_MAX_PLAINTEXT) {
    zstd_set_error(EMOON_ZSTD_OUTPUT_TOO_LARGE, "zstd expected plaintext length is outside 0..=4 MiB");
    return moonbit_make_bytes(0, 0);
  }
  if (src == NULL || src_len < 4) {
    zstd_set_error(EMOON_ZSTD_FRAME_MALFORMED, "zstd frame is shorter than its 4-byte magic");
    return moonbit_make_bytes(0, 0);
  }
  if (memcmp(src, kZstdMagic, 4) != 0) {
    zstd_set_error(EMOON_ZSTD_FRAME_MALFORMED, "input does not start with regular zstd frame magic");
    return moonbit_make_bytes(0, 0);
  }
  unsigned long long frame_size = ZSTD_getFrameContentSize(src, (size_t)src_len);
  if (frame_size == ZSTD_CONTENTSIZE_ERROR) {
    zstd_set_error(EMOON_ZSTD_FRAME_MALFORMED, "zstd frame header is malformed");
    return moonbit_make_bytes(0, 0);
  }
  if (frame_size == ZSTD_CONTENTSIZE_UNKNOWN) {
    zstd_set_error(EMOON_ZSTD_FRAME_MALFORMED, "zstd frame does not record its content size");
    return moonbit_make_bytes(0, 0);
  }
  if (frame_size != (unsigned long long)(uint32_t)expected_len) {
    zstd_set_error(EMOON_ZSTD_FRAME_MALFORMED, "zstd frame content size does not match the declared plaintext length");
    return moonbit_make_bytes(0, 0);
  }
  ZSTD_DCtx *dctx = ZSTD_createDCtx();
  if (dctx == NULL) {
    zstd_set_error(EMOON_ZSTD_OUT_OF_MEMORY, "failed to allocate zstd decompression context");
    return moonbit_make_bytes(0, 0);
  }
  // One extra byte of capacity lets the decoder reveal output beyond the
  // declared plaintext length without ever writing past this allocation.
  size_t capacity = (size_t)expected_len + 1u;
  uint8_t *output = (uint8_t *)malloc(capacity);
  if (output == NULL) {
    zstd_set_error(EMOON_ZSTD_OUT_OF_MEMORY, "failed to allocate zstd decompression buffer");
    ZSTD_freeDCtx(dctx);
    return moonbit_make_bytes(0, 0);
  }
  ZSTD_inBuffer in;
  in.src = src;
  in.size = (size_t)src_len;
  in.pos = 0;
  size_t produced = 0;
  int finished = 0;
  for (;;) {
    if (produced > (size_t)expected_len) {
      zstd_set_error(EMOON_ZSTD_OUTPUT_TOO_LARGE, "zstd output exceeds the declared plaintext length");
      break;
    }
    ZSTD_outBuffer out;
    out.dst = output + produced;
    out.size = capacity - produced;
    out.pos = 0;
    size_t before = in.pos;
    size_t result = ZSTD_decompressStream(dctx, &out, &in);
    if (ZSTD_isError(result)) {
      set_zstd_failure("zstd decompress", result);
      break;
    }
    produced += out.pos;
    if (produced > (size_t)expected_len) {
      zstd_set_error(EMOON_ZSTD_OUTPUT_TOO_LARGE, "zstd decompressed output exceeds the declared plaintext length");
      break;
    }
    if (result == 0) {
      if (in.pos != in.size) {
        zstd_set_error(EMOON_ZSTD_TRAILING_DATA, "zstd frame is followed by extra or concatenated frame bytes");
        break;
      }
      finished = 1;
      break;
    }
    if (in.pos == in.size && out.pos == 0) {
      zstd_set_error(EMOON_ZSTD_TRUNCATED, "zstd frame is truncated");
      break;
    }
    if (in.pos == before && out.pos == 0) {
      zstd_set_error(EMOON_ZSTD_DECOMPRESS_FAILED, "zstd decompression made no progress");
      break;
    }
  }
  (void)ZSTD_freeDCtx(dctx);
  if (finished && produced == (size_t)expected_len) {
    moonbit_bytes_t bytes = moonbit_make_bytes(expected_len, 0);
    if (expected_len > 0) {
      memcpy(bytes, output, (size_t)expected_len);
    }
    free(output);
    return bytes;
  }
  if (finished && produced != (size_t)expected_len) {
    zstd_set_error(EMOON_ZSTD_FRAME_MALFORMED, "zstd decompressed size does not match the declared plaintext length");
  }
  free(output);
  return moonbit_make_bytes(0, 0);
}

static int pread_exact(int fd, uint8_t *buffer, size_t length, uint64_t offset) {
  size_t completed = 0;
  while (completed < length) {
    ssize_t count = pread(fd, buffer + completed, length - completed, (off_t)(offset + completed));
    if (count < 0) {
      if (errno == EINTR) {
        continue;
      }
      char message[256];
      (void)snprintf(message, sizeof(message), "compressed payload read failed: %s", strerror(errno));
      zstd_set_error(EMOON_ZSTD_IO_FAILED, message);
      return 0;
    }
    if (count == 0) {
      zstd_set_error(EMOON_ZSTD_IO_FAILED, "compressed payload read returned a short count before the extent end");
      return 0;
    }
    completed += (size_t)count;
  }
  return 1;
}

static int write_all_fd(int fd, const uint8_t *buffer, size_t length) {
  size_t written = 0;
  while (written < length) {
    ssize_t count = write(fd, buffer + written, length - written);
    if (count < 0) {
      if (errno == EINTR) {
        continue;
      }
      char message[256];
      (void)snprintf(message, sizeof(message), "plaintext write failed: %s", strerror(errno));
      zstd_set_error(EMOON_ZSTD_IO_FAILED, message);
      return 0;
    }
    if (count == 0) {
      zstd_set_error(EMOON_ZSTD_IO_FAILED, "plaintext write returned zero bytes");
      return 0;
    }
    written += (size_t)count;
  }
  return 1;
}

// Stream one legacy v1 zstd frame from the exact compressed extent
// [src_offset, src_offset + src_len) of src_fd into dst_fd, requiring the
// frame to end exactly at the extent end, consume all input, produce exactly
// expected_len plaintext bytes (0..=UINT64_MAX), and never write more than
// expected_len. The decoder uses a fresh context without a dictionary.
// Returns 0 on success and a negative value on failure; details are available
// through emoon_packed_zstd_last_code/emoon_packed_zstd_last_error.
int64_t emoon_packed_zstd_decode_fd(int32_t src_fd, uint64_t src_offset, uint64_t src_len, int32_t dst_fd,
                                    uint64_t expected_len) {
  zstd_set_error(EMOON_ZSTD_OK, "");
  if (src_fd < 0 || dst_fd < 0) {
    zstd_set_error(EMOON_ZSTD_INVALID_ARGUMENT, "invalid source or destination descriptor");
    return -1;
  }
  if (src_len < 4) {
    zstd_set_error(EMOON_ZSTD_FRAME_MALFORMED, "compressed extent is shorter than regular zstd magic");
    return -1;
  }
  if (src_offset > UINT64_MAX - src_len) {
    zstd_set_error(EMOON_ZSTD_INVALID_ARGUMENT, "compressed extent overflows 64 bits");
    return -1;
  }
  uint8_t magic[4];
  if (!pread_exact(src_fd, magic, 4, src_offset)) {
    // IO error already recorded; distinguish an actual read failure from a
    // plain wrong-magic extent in the caller's message.
    return -1;
  }
  if (memcmp(magic, kZstdMagic, 4) != 0) {
    zstd_set_error(EMOON_ZSTD_FRAME_MALFORMED, "compressed extent does not start with regular zstd frame magic");
    return -1;
  }
  ZSTD_DCtx *dctx = ZSTD_createDCtx();
  if (dctx == NULL) {
    zstd_set_error(EMOON_ZSTD_OUT_OF_MEMORY, "failed to allocate zstd decompression context");
    return -1;
  }
  size_t input_capacity = EMOON_ZSTD_IO_CHUNK;
  size_t output_capacity = ZSTD_DStreamOutSize();
  if (output_capacity < 131072u) {
    output_capacity = 131072u;
  }
  uint8_t *input_buffer = (uint8_t *)malloc(input_capacity);
  uint8_t *output_buffer = (uint8_t *)malloc(output_capacity);
  if (input_buffer == NULL || output_buffer == NULL) {
    zstd_set_error(EMOON_ZSTD_OUT_OF_MEMORY, "failed to allocate zstd streaming buffers");
    free(input_buffer);
    free(output_buffer);
    ZSTD_freeDCtx(dctx);
    return -1;
  }
  uint64_t position = src_offset;
  uint64_t remaining = src_len;
  size_t in_size = 0;
  size_t in_pos = 0;
  uint64_t produced = 0;
  int finished = 0;
  int ok = 0;
  for (;;) {
    if (in_pos == in_size) {
      if (remaining == 0) {
        zstd_set_error(EMOON_ZSTD_TRUNCATED, "compressed extent contains a truncated zstd frame");
        break;
      }
      size_t wanted = remaining < (uint64_t)input_capacity ? (size_t)remaining : input_capacity;
      if (!pread_exact(src_fd, input_buffer, wanted, position)) {
        break;
      }
      position += (uint64_t)wanted;
      remaining -= (uint64_t)wanted;
      in_size = wanted;
      in_pos = 0;
    }
    ZSTD_inBuffer in;
    in.src = input_buffer;
    in.size = in_size;
    in.pos = in_pos;
    ZSTD_outBuffer out;
    out.dst = output_buffer;
    out.size = output_capacity;
    out.pos = 0;
    size_t before = in.pos;
    size_t result = ZSTD_decompressStream(dctx, &out, &in);
    in_pos = in.pos;
    if (ZSTD_isError(result)) {
      set_zstd_failure("zstd decompress", result);
      break;
    }
    if (out.pos > 0) {
      if ((uint64_t)out.pos > expected_len - produced) {
        zstd_set_error(EMOON_ZSTD_OUTPUT_TOO_LARGE, "zstd decompressed file exceeds the manifest plaintext size");
        break;
      }
      if (!write_all_fd(dst_fd, output_buffer, out.pos)) {
        break;
      }
      produced += (uint64_t)out.pos;
    }
    if (result == 0) {
      if (in_pos != in_size || remaining != 0) {
        zstd_set_error(EMOON_ZSTD_TRAILING_DATA, "compressed extent contains bytes after the zstd frame");
        break;
      }
      finished = 1;
      ok = 1;
      break;
    }
    if (in_pos == before && out.pos == 0) {
      zstd_set_error(EMOON_ZSTD_DECOMPRESS_FAILED, "zstd decompression made no progress");
      break;
    }
  }
  free(input_buffer);
  free(output_buffer);
  (void)ZSTD_freeDCtx(dctx);
  if (ok) {
    if (!finished) {
      zstd_set_error(EMOON_ZSTD_TRUNCATED, "compressed extent contains a truncated zstd frame");
      return -1;
    }
    if (produced != expected_len) {
      char message[256];
      (void)snprintf(message, sizeof(message), "decompressed file size mismatch: expected %llu, produced %llu",
                     (unsigned long long)expected_len, (unsigned long long)produced);
      zstd_set_error(EMOON_ZSTD_FRAME_MALFORMED, message);
      return -1;
    }
    return 0;
  }
  return -1;
}
