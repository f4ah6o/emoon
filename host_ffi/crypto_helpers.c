#ifdef __APPLE__
#define _DARWIN_C_SOURCE 1
#else
#define _XOPEN_SOURCE 700
#endif

#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#endif
#include "moonbit.h"

/*
 * Pure C11 cryptographic primitives & OS-keyring-backed safeStorage helpers
 * for emoon (zero C++ dependencies, zero plaintext fallback).
 */

static inline uint32_t rotl32(uint32_t x, uint32_t n) {
  return (x << n) | (x >> (32 - n));
}
static inline uint32_t rotr32(uint32_t x, uint32_t n) {
  return (x >> n) | (x << (32 - n));
}
static inline uint64_t rotr64(uint64_t x, uint64_t n) {
  return (x >> n) | (x << (64 - n));
}

static void secure_zero(void* ptr, size_t n) {
  volatile uint8_t* p = (volatile uint8_t*)ptr;
  while (n--) *p++ = 0;
}

static int ct_memeq(const uint8_t* a, const uint8_t* b, size_t n) {
  uint8_t diff = 0;
  for (size_t i = 0; i < n; i++) diff |= (uint8_t)(a[i] ^ b[i]);
  return diff == 0;
}

static int csprng_fill(uint8_t* out, size_t n) {
  if (n == 0) return 1;
  FILE* f = fopen("/dev/urandom", "rb");
  if (!f) return 0;
  size_t got = fread(out, 1, n, f);
  fclose(f);
  return got == n;
}

/* ---------- MD5 (RFC 1321) ---------- */
static void md5_compute(const uint8_t* data, size_t len, uint8_t out[16]) {
  static const uint32_t k[64] = {
    0xd76aa478u,0xe8c7b756u,0x242070dbu,0xc1bdceeeu,0xf57c0fafu,0x4787c62au,0xa8304613u,0xfd469501u,
    0x698098d8u,0x8b44f7afu,0xffff5bb1u,0x895cd7beu,0x6b901122u,0xfd987193u,0xa679438eu,0x49b40821u,
    0xf61e2562u,0xc040b340u,0x265e5a51u,0xe9b6c7aau,0xd62f105du,0x02441453u,0xd8a1e681u,0xe7d3fbc8u,
    0x21e1cde6u,0xc33707d6u,0xf4d50d87u,0x455a14edu,0xa9e3e905u,0xfcefa3f8u,0x676f02d9u,0x8d2a4c8au,
    0xfffa3942u,0x8771f681u,0x6d9d6122u,0xfde5380cu,0xa4beea44u,0x4bdecfa9u,0xf6bb4b60u,0xbebfbc70u,
    0x289b7ec6u,0xeaa127fau,0xd4ef3085u,0x04881d05u,0xd9d4d039u,0xe6db99e5u,0x1fa27cf8u,0xc4ac5665u,
    0xf4292244u,0x432aff97u,0xab9423a7u,0xfc93a039u,0x655b59c3u,0x8f0ccc92u,0xffeff47du,0x85845dd1u,
    0x6fa87e4fu,0xfe2ce6e0u,0xa3014314u,0x4e0811a1u,0xf7537e82u,0xbd3af235u,0x2ad7d2bbu,0xeb86d391u
  };
  static const uint32_t r[64] = {
    7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
    5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
    4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
    6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21
  };
  uint32_t h0 = 0x67452301u, h1 = 0xefcdab89u, h2 = 0x98badcfeu, h3 = 0x10325476u;
  size_t new_len = len + 1;
  while (new_len % 64 != 56) new_len++;
  size_t total = new_len + 8;
  uint8_t* msg = (uint8_t*)calloc(1, total);
  if (!msg) { memset(out, 0, 16); return; }
  if (len > 0) memcpy(msg, data, len);
  msg[len] = 0x80;
  uint64_t bits = (uint64_t)len * 8ULL;
  for (int i = 0; i < 8; i++) msg[new_len + i] = (uint8_t)(bits >> (i * 8));
  for (size_t off = 0; off < total; off += 64) {
    uint32_t w[16];
    for (int i = 0; i < 16; i++) {
      w[i] = (uint32_t)msg[off + i * 4] | ((uint32_t)msg[off + i * 4 + 1] << 8) |
             ((uint32_t)msg[off + i * 4 + 2] << 16) | ((uint32_t)msg[off + i * 4 + 3] << 24);
    }
    uint32_t a = h0, b = h1, c = h2, d = h3;
    for (int i = 0; i < 64; i++) {
      uint32_t f, g;
      if (i < 16) { f = (b & c) | ((~b) & d); g = (uint32_t)i; }
      else if (i < 32) { f = (d & b) | ((~d) & c); g = (uint32_t)((5 * i + 1) % 16); }
      else if (i < 48) { f = b ^ c ^ d; g = (uint32_t)((3 * i + 5) % 16); }
      else { f = c ^ (b | (~d)); g = (uint32_t)((7 * i) % 16); }
      uint32_t tmp = d;
      d = c; c = b;
      b = b + rotl32(a + f + k[i] + w[g], r[i]);
      a = tmp;
    }
    h0 += a; h1 += b; h2 += c; h3 += d;
  }
  free(msg);
  uint32_t hs[4] = {h0, h1, h2, h3};
  for (int i = 0; i < 4; i++) {
    out[i * 4] = (uint8_t)(hs[i] & 0xff);
    out[i * 4 + 1] = (uint8_t)((hs[i] >> 8) & 0xff);
    out[i * 4 + 2] = (uint8_t)((hs[i] >> 16) & 0xff);
    out[i * 4 + 3] = (uint8_t)((hs[i] >> 24) & 0xff);
  }
}

/* ---------- SHA-1 (FIPS 180-4) ---------- */
static void sha1_compute(const uint8_t* data, size_t len, uint8_t out[20]) {
  uint32_t h0 = 0x67452301u, h1 = 0xefcdab89u, h2 = 0x98badcfeu, h3 = 0x10325476u, h4 = 0xc3d2e1f0u;
  size_t new_len = len + 1;
  while (new_len % 64 != 56) new_len++;
  size_t total = new_len + 8;
  uint8_t* msg = (uint8_t*)calloc(1, total);
  if (!msg) { memset(out, 0, 20); return; }
  if (len > 0) memcpy(msg, data, len);
  msg[len] = 0x80;
  uint64_t bits = (uint64_t)len * 8ULL;
  for (int i = 0; i < 8; i++) msg[new_len + 7 - i] = (uint8_t)(bits >> (i * 8));
  for (size_t off = 0; off < total; off += 64) {
    uint32_t w[80];
    for (int i = 0; i < 16; i++) {
      w[i] = ((uint32_t)msg[off + i * 4] << 24) | ((uint32_t)msg[off + i * 4 + 1] << 16) |
             ((uint32_t)msg[off + i * 4 + 2] << 8) | (uint32_t)msg[off + i * 4 + 3];
    }
    for (int i = 16; i < 80; i++) w[i] = rotl32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    uint32_t a = h0, b = h1, c = h2, d = h3, e = h4;
    for (int i = 0; i < 80; i++) {
      uint32_t f, k;
      if (i < 20) { f = (b & c) | ((~b) & d); k = 0x5a827999u; }
      else if (i < 40) { f = b ^ c ^ d; k = 0x6ed9eba1u; }
      else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8f1bbcdcu; }
      else { f = b ^ c ^ d; k = 0xca62c1d6u; }
      uint32_t tmp = rotl32(a, 5) + f + e + k + w[i];
      e = d; d = c; c = rotl32(b, 30); b = a; a = tmp;
    }
    h0 += a; h1 += b; h2 += c; h3 += d; h4 += e;
  }
  free(msg);
  uint32_t hs[5] = {h0, h1, h2, h3, h4};
  for (int i = 0; i < 5; i++) {
    out[i * 4] = (uint8_t)(hs[i] >> 24);
    out[i * 4 + 1] = (uint8_t)(hs[i] >> 16);
    out[i * 4 + 2] = (uint8_t)(hs[i] >> 8);
    out[i * 4 + 3] = (uint8_t)hs[i];
  }
}

/* ---------- SHA-256 (FIPS 180-4) ---------- */
static void sha256_block(uint32_t st[8], const uint8_t b[64]) {
  static const uint32_t k[64] = {
    0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
    0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
    0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
    0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
    0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
    0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
    0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
    0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
  };
  uint32_t w[64];
  for (int i = 0; i < 16; i++) {
    w[i] = ((uint32_t)b[i * 4] << 24) | ((uint32_t)b[i * 4 + 1] << 16) |
           ((uint32_t)b[i * 4 + 2] << 8) | (uint32_t)b[i * 4 + 3];
  }
  for (int i = 16; i < 64; i++) {
    uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
    uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }
  uint32_t a = st[0], bb = st[1], c = st[2], d = st[3], e = st[4], f = st[5], g = st[6], h = st[7];
  for (int i = 0; i < 64; i++) {
    uint32_t S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
    uint32_t ch = (e & f) ^ ((~e) & g);
    uint32_t t1 = h + S1 + ch + k[i] + w[i];
    uint32_t S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
    uint32_t maj = (a & bb) ^ (a & c) ^ (bb & c);
    uint32_t t2 = S0 + maj;
    h = g; g = f; f = e; e = d + t1; d = c; c = bb; bb = a; a = t1 + t2;
  }
  st[0] += a; st[1] += bb; st[2] += c; st[3] += d;
  st[4] += e; st[5] += f; st[6] += g; st[7] += h;
}

static void sha256_compute(const uint8_t* data, size_t len, uint8_t out[32]) {
  uint32_t st[8] = {
    0x6a09e667u,0xbb67ae85u,0x3c6ef372u,0xa54ff53au,
    0x510e527fu,0x9b05688cu,0x1f83d9abu,0x5be0cd19u
  };
  size_t pos = 0;
  while (pos + 64 <= len) { sha256_block(st, data + pos); pos += 64; }
  uint8_t tail[128];
  memset(tail, 0, sizeof(tail));
  size_t rem = len - pos;
  if (rem > 0) memcpy(tail, data + pos, rem);
  tail[rem] = 0x80;
  size_t pad = (rem < 56) ? 64 : 128;
  uint64_t bits = (uint64_t)len * 8ULL;
  for (int i = 0; i < 8; i++) tail[pad - 1 - i] = (uint8_t)(bits >> (i * 8));
  sha256_block(st, tail);
  if (pad == 128) sha256_block(st, tail + 64);
  for (int i = 0; i < 8; i++) {
    out[i * 4] = (uint8_t)(st[i] >> 24);
    out[i * 4 + 1] = (uint8_t)(st[i] >> 16);
    out[i * 4 + 2] = (uint8_t)(st[i] >> 8);
    out[i * 4 + 3] = (uint8_t)st[i];
  }
}

/* ---------- SHA-512 (FIPS 180-4) ---------- */
static void sha512_block(uint64_t st[8], const uint8_t b[128]) {
  static const uint64_t k[80] = {
    0x428a2f98d728ae22ULL,0x7137449123ef65cdULL,0xb5c0fbcfec4d3b2fULL,0xe9b5dba58189dbbcULL,
    0x3956c25bf348b538ULL,0x59f111f1b605d019ULL,0x923f82a4af194f9bULL,0xab1c5ed5da6d8118ULL,
    0xd807aa98a3030242ULL,0x12835b0145706fbeULL,0x243185be4ee4b28cULL,0x550c7dc3d5ffb4e2ULL,
    0x72be5d74f27b896fULL,0x80deb1fe3b1696b1ULL,0x9bdc06a725c71235ULL,0xc19bf174cf692694ULL,
    0xe49b69c19ef14ad2ULL,0xefbe4786384f25e3ULL,0x0fc19dc68b8cd5b5ULL,0x240ca1cc77ac9c65ULL,
    0x2de92c6f592b0275ULL,0x4a7484aa6ea6e483ULL,0x5cb0a9dcbd41fbd4ULL,0x76f988da831153b5ULL,
    0x983e5152ee66dfabULL,0xa831c66d2db43210ULL,0xb00327c898fb213fULL,0xbf597fc7beef0ee4ULL,
    0xc6e00bf33da88fc2ULL,0xd5a79147930aa725ULL,0x06ca6351e003826fULL,0x142929670a0e6e70ULL,
    0x27b70a8546d22ffcULL,0x2e1b21385c26c926ULL,0x4d2c6dfc5ac42aedULL,0x53380d139d95b3dfULL,
    0x650a73548baf63deULL,0x766a0abb3c77b2a8ULL,0x81c2c92e47edaee6ULL,0x92722c851482353bULL,
    0xa2bfe8a14cf10364ULL,0xa81a664bbc423001ULL,0xc24b8b70d0f89791ULL,0xc76c51a30654be30ULL,
    0xd192e819d6ef5218ULL,0xd69906245565a910ULL,0xf40e35855771202aULL,0x106aa07032bbd1b8ULL,
    0x19a4c116b8d2d0c8ULL,0x1e376c085141ab53ULL,0x2748774cdf8eeb99ULL,0x34b0bcb5e19b48a8ULL,
    0x391c0cb3c5c95a63ULL,0x4ed8aa4ae3418acbULL,0x5b9cca4f7763e373ULL,0x682e6ff3d6b2b8a3ULL,
    0x748f82ee5defb2fcULL,0x78a5636f43172f60ULL,0x84c87814a1f0ab72ULL,0x8cc702081a6439ecULL,
    0x90befffa23631e28ULL,0xa4506cebde82bde9ULL,0xbef9a3f7b2c67915ULL,0xc67178f2e372532bULL,
    0xca273eceea26619cULL,0xd186b8c721c0c207ULL,0xeada7dd6cde0eb1eULL,0xf57d4f7fee6ed178ULL,
    0x06f067aa72176fbaULL,0x0a637dc5a2c898a6ULL,0x113f9804bef90daeULL,0x1b710b35131c471bULL,
    0x28db77f523047d84ULL,0x32caab7b40c72493ULL,0x3c9ebe0a15c9bebcULL,0x431d67c49c100d4cULL,
    0x4cc5d4becb3e42b6ULL,0x597f299cfc657e2aULL,0x5fcb6fab3ad6faecULL,0x6c44198c4a475817ULL
  };
  uint64_t w[80];
  for (int i = 0; i < 16; i++) {
    w[i] = ((uint64_t)b[i * 8] << 56) | ((uint64_t)b[i * 8 + 1] << 48) |
           ((uint64_t)b[i * 8 + 2] << 40) | ((uint64_t)b[i * 8 + 3] << 32) |
           ((uint64_t)b[i * 8 + 4] << 24) | ((uint64_t)b[i * 8 + 5] << 16) |
           ((uint64_t)b[i * 8 + 6] << 8) | (uint64_t)b[i * 8 + 7];
  }
  for (int i = 16; i < 80; i++) {
    uint64_t s0 = rotr64(w[i - 15], 1) ^ rotr64(w[i - 15], 8) ^ (w[i - 15] >> 7);
    uint64_t s1 = rotr64(w[i - 2], 19) ^ rotr64(w[i - 2], 61) ^ (w[i - 2] >> 6);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }
  uint64_t a = st[0], bb = st[1], c = st[2], d = st[3], e = st[4], f = st[5], g = st[6], h = st[7];
  for (int i = 0; i < 80; i++) {
    uint64_t S1 = rotr64(e, 14) ^ rotr64(e, 18) ^ rotr64(e, 41);
    uint64_t ch = (e & f) ^ ((~e) & g);
    uint64_t t1 = h + S1 + ch + k[i] + w[i];
    uint64_t S0 = rotr64(a, 28) ^ rotr64(a, 34) ^ rotr64(a, 39);
    uint64_t maj = (a & bb) ^ (a & c) ^ (bb & c);
    uint64_t t2 = S0 + maj;
    h = g; g = f; f = e; e = d + t1; d = c; c = bb; bb = a; a = t1 + t2;
  }
  st[0] += a; st[1] += bb; st[2] += c; st[3] += d;
  st[4] += e; st[5] += f; st[6] += g; st[7] += h;
}

static void sha512_compute(const uint8_t* data, size_t len, uint8_t out[64]) {
  uint64_t st[8] = {
    0x6a09e667f3bcc908ULL,0xbb67ae8584caa73bULL,0x3c6ef372fe94f82bULL,0xa54ff53a5f1d36f1ULL,
    0x510e527fade682d1ULL,0x9b05688c2b3e6c1fULL,0x1f83d9abfb41bd6bULL,0x5be0cd19137e2179ULL
  };
  size_t pos = 0;
  while (pos + 128 <= len) { sha512_block(st, data + pos); pos += 128; }
  uint8_t tail[256];
  memset(tail, 0, sizeof(tail));
  size_t rem = len - pos;
  if (rem > 0) memcpy(tail, data + pos, rem);
  tail[rem] = 0x80;
  size_t pad = (rem < 112) ? 128 : 256;
  uint64_t bits_lo = (uint64_t)len * 8ULL;
  uint64_t bits_hi = (uint64_t)len >> 61;
  for (int i = 0; i < 8; i++) {
    tail[pad - 1 - i] = (uint8_t)(bits_lo >> (i * 8));
    tail[pad - 9 - i] = (uint8_t)(bits_hi >> (i * 8));
  }
  sha512_block(st, tail);
  if (pad == 256) sha512_block(st, tail + 128);
  for (int i = 0; i < 8; i++) {
    for (int j = 0; j < 8; j++) {
      out[i * 8 + j] = (uint8_t)(st[i] >> ((7 - j) * 8));
    }
  }
}

typedef enum {
  HASH_NONE = 0,
  HASH_MD5 = 1,
  HASH_SHA1 = 2,
  HASH_SHA256 = 3,
  HASH_SHA512 = 4
} HashAlg;

static HashAlg parse_hash_alg(const uint8_t* alg, int32_t len) {
  if (!alg || len <= 0 || len > 16) return HASH_NONE;
  char s[20];
  for (int32_t i = 0; i < len; i++) {
    char c = (char)alg[i];
    if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
    s[i] = c;
  }
  s[len] = '\0';
  if (strcmp(s, "sha256") == 0 || strcmp(s, "sha-256") == 0) return HASH_SHA256;
  if (strcmp(s, "sha1") == 0 || strcmp(s, "sha-1") == 0) return HASH_SHA1;
  if (strcmp(s, "sha512") == 0 || strcmp(s, "sha-512") == 0) return HASH_SHA512;
  if (strcmp(s, "md5") == 0) return HASH_MD5;
  return HASH_NONE;
}

static size_t hash_digest_len(HashAlg a) {
  switch (a) {
    case HASH_MD5: return 16;
    case HASH_SHA1: return 20;
    case HASH_SHA256: return 32;
    case HASH_SHA512: return 64;
    default: return 0;
  }
}

static size_t hash_block_len(HashAlg a) {
  return (a == HASH_SHA512) ? 128 : 64;
}

static void hash_compute(HashAlg a, const uint8_t* data, size_t len, uint8_t* out) {
  switch (a) {
    case HASH_MD5: md5_compute(data, len, out); break;
    case HASH_SHA1: sha1_compute(data, len, out); break;
    case HASH_SHA256: sha256_compute(data, len, out); break;
    case HASH_SHA512: sha512_compute(data, len, out); break;
    default: break;
  }
}

static void hmac_compute(HashAlg a, const uint8_t* key, size_t key_len,
                         const uint8_t* data, size_t data_len, uint8_t* out) {
  size_t blk = hash_block_len(a);
  size_t dlen = hash_digest_len(a);
  uint8_t kbuf[128];
  memset(kbuf, 0, sizeof(kbuf));
  if (key_len > blk) hash_compute(a, key, key_len, kbuf);
  else if (key_len > 0) memcpy(kbuf, key, key_len);

  uint8_t* inner = (uint8_t*)malloc(blk + data_len);
  if (!inner) { memset(out, 0, dlen); return; }
  for (size_t i = 0; i < blk; i++) inner[i] = (uint8_t)(kbuf[i] ^ 0x36);
  if (data_len > 0) memcpy(inner + blk, data, data_len);
  uint8_t ihash[64];
  hash_compute(a, inner, blk + data_len, ihash);
  free(inner);

  uint8_t outer[128 + 64];
  for (size_t i = 0; i < blk; i++) outer[i] = (uint8_t)(kbuf[i] ^ 0x5c);
  memcpy(outer + blk, ihash, dlen);
  hash_compute(a, outer, blk + dlen, out);
  secure_zero(kbuf, sizeof(kbuf));
  secure_zero(ihash, sizeof(ihash));
  secure_zero(outer, sizeof(outer));
}

static moonbit_bytes_t bytes_to_hex_mb(const uint8_t* raw, size_t len) {
  static const char hex[] = "0123456789abcdef";
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)(len * 2), 0);
  for (size_t i = 0; i < len; i++) {
    out[i * 2] = (uint8_t)hex[(raw[i] >> 4) & 0x0f];
    out[i * 2 + 1] = (uint8_t)hex[raw[i] & 0x0f];
  }
  return out;
}

moonbit_bytes_t emoon_ffi_hash_hex(
    moonbit_bytes_t alg, int32_t alg_len,
    moonbit_bytes_t data, int32_t data_len) {
  HashAlg a = parse_hash_alg((const uint8_t*)alg, alg_len);
  if (a == HASH_NONE) return moonbit_make_bytes(0, 0);
  uint8_t digest[64];
  hash_compute(a, (const uint8_t*)data, (data && data_len > 0) ? (size_t)data_len : 0, digest);
  return bytes_to_hex_mb(digest, hash_digest_len(a));
}

moonbit_bytes_t emoon_ffi_hmac_hex(
    moonbit_bytes_t alg, int32_t alg_len,
    moonbit_bytes_t key, int32_t key_len,
    moonbit_bytes_t data, int32_t data_len) {
  HashAlg a = parse_hash_alg((const uint8_t*)alg, alg_len);
  if (a == HASH_NONE) return moonbit_make_bytes(0, 0);
  uint8_t digest[64];
  hmac_compute(a,
               (const uint8_t*)key, (key && key_len > 0) ? (size_t)key_len : 0,
               (const uint8_t*)data, (data && data_len > 0) ? (size_t)data_len : 0,
               digest);
  return bytes_to_hex_mb(digest, hash_digest_len(a));
}

moonbit_bytes_t emoon_ffi_pbkdf2_hex(
    moonbit_bytes_t alg, int32_t alg_len,
    moonbit_bytes_t pass, int32_t pass_len,
    moonbit_bytes_t salt, int32_t salt_len,
    int32_t iterations, int32_t keylen) {
  HashAlg a = parse_hash_alg((const uint8_t*)alg, alg_len);
  if (a == HASH_NONE || iterations <= 0 || keylen <= 0 || keylen > 4096) {
    return moonbit_make_bytes(0, 0);
  }
  size_t dlen = hash_digest_len(a);
  size_t slen = (salt && salt_len > 0) ? (size_t)salt_len : 0;
  size_t plen = (pass && pass_len > 0) ? (size_t)pass_len : 0;
  uint8_t* dk = (uint8_t*)malloc((size_t)keylen);
  uint8_t* sbuf = (uint8_t*)malloc(slen + 4);
  if (!dk || !sbuf) { free(dk); free(sbuf); return moonbit_make_bytes(0, 0); }
  if (slen > 0) memcpy(sbuf, salt, slen);
  size_t out_off = 0;
  uint32_t block_idx = 1;
  uint8_t u[64], t[64];
  while (out_off < (size_t)keylen) {
    sbuf[slen] = (uint8_t)(block_idx >> 24);
    sbuf[slen + 1] = (uint8_t)(block_idx >> 16);
    sbuf[slen + 2] = (uint8_t)(block_idx >> 8);
    sbuf[slen + 3] = (uint8_t)block_idx;
    hmac_compute(a, (const uint8_t*)pass, plen, sbuf, slen + 4, u);
    memcpy(t, u, dlen);
    for (int32_t it = 1; it < iterations; it++) {
      hmac_compute(a, (const uint8_t*)pass, plen, u, dlen, u);
      for (size_t j = 0; j < dlen; j++) t[j] ^= u[j];
    }
    size_t take = (size_t)keylen - out_off;
    if (take > dlen) take = dlen;
    memcpy(dk + out_off, t, take);
    out_off += take;
    block_idx++;
  }
  moonbit_bytes_t res = bytes_to_hex_mb(dk, (size_t)keylen);
  secure_zero(dk, (size_t)keylen);
  secure_zero(u, sizeof(u));
  secure_zero(t, sizeof(t));
  free(dk);
  free(sbuf);
  return res;
}

/* ---------- Pure C11 FIPS 197 AES (128 / 192 / 256) ---------- */
static const uint8_t AES_SBOX[256] = {
  0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
  0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
  0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
  0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
  0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
  0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
  0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
  0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
  0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
  0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
  0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
  0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
  0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
  0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
  0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
  0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16
};

static const uint8_t AES_INV_SBOX[256] = {
  0x52,0x09,0x6a,0xd5,0x30,0x36,0xa5,0x38,0xbf,0x40,0xa3,0x9e,0x81,0xf3,0xd7,0xfb,
  0x7c,0xe3,0x39,0x82,0x9b,0x2f,0xff,0x87,0x34,0x8e,0x43,0x44,0xc4,0xde,0xe9,0xcb,
  0x54,0x7b,0x94,0x32,0xa6,0xc2,0x23,0x3d,0xee,0x4c,0x95,0x0b,0x42,0xfa,0xc3,0x4e,
  0x08,0x2e,0xa1,0x66,0x28,0xd9,0x24,0xb2,0x76,0x5b,0xa2,0x49,0x6d,0x8b,0xd1,0x25,
  0x72,0xf8,0xf6,0x64,0x86,0x68,0x98,0x16,0xd4,0xa4,0x5c,0xcc,0x5d,0x65,0xb6,0x92,
  0x6c,0x70,0x48,0x50,0xfd,0xed,0xb9,0xda,0x5e,0x15,0x46,0x57,0xa7,0x8d,0x9d,0x84,
  0x90,0xd8,0xab,0x00,0x8c,0xbc,0xd3,0x0a,0xf7,0xe4,0x58,0x05,0xb8,0xb3,0x45,0x06,
  0xd0,0x2c,0x1e,0x8f,0xca,0x3f,0x0f,0x02,0xc1,0xaf,0xbd,0x03,0x01,0x13,0x8a,0x6b,
  0x3a,0x91,0x11,0x41,0x4f,0x67,0xdc,0xea,0x97,0xf2,0xcf,0xce,0xf0,0xb4,0xe6,0x73,
  0x96,0xac,0x74,0x22,0xe7,0xad,0x35,0x85,0xe2,0xf9,0x37,0xe8,0x1c,0x75,0xdf,0x6e,
  0x47,0xf1,0x1a,0x71,0x1d,0x29,0xc5,0x89,0x6f,0xb7,0x62,0x0e,0xaa,0x18,0xbe,0x1b,
  0xfc,0x56,0x3e,0x4b,0xc6,0xd2,0x79,0x20,0x9a,0xdb,0xc0,0xfe,0x78,0xcd,0x5a,0xf4,
  0x1f,0xdd,0xa8,0x33,0x88,0x07,0xc7,0x31,0xb1,0x12,0x10,0x59,0x27,0x80,0xec,0x5f,
  0x60,0x51,0x7f,0xa9,0x19,0xb5,0x4a,0x0d,0x2d,0xe5,0x7a,0x9f,0x93,0xc9,0x9c,0xef,
  0xa0,0xe0,0x3b,0x4d,0xae,0x2a,0xf5,0xb0,0xc8,0xeb,0xbb,0x3c,0x83,0x53,0x99,0x61,
  0x17,0x2b,0x04,0x7e,0xba,0x77,0xd6,0x26,0xe1,0x69,0x14,0x63,0x55,0x21,0x0c,0x7d
};

typedef struct {
  uint8_t rk[240];
  int nr;
} AesCtx;

static uint8_t xtime(uint8_t x) { return (uint8_t)((x << 1) ^ ((x & 0x80) ? 0x1b : 0x00)); }
static uint8_t gmul(uint8_t a, uint8_t b) {
  uint8_t p = 0;
  for (int i = 0; i < 8; i++) {
    if (b & 1) p ^= a;
    a = xtime(a);
    b >>= 1;
  }
  return p;
}

static int aes_init(AesCtx* ctx, const uint8_t* key, size_t key_len) {
  int nk;
  if (key_len == 16) { nk = 4; ctx->nr = 10; }
  else if (key_len == 24) { nk = 6; ctx->nr = 12; }
  else if (key_len == 32) { nk = 8; ctx->nr = 14; }
  else return 0;
  static const uint8_t rcon[11] = {0x00,0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80,0x1b,0x36};
  memcpy(ctx->rk, key, key_len);
  int total_words = 4 * (ctx->nr + 1);
  for (int i = nk; i < total_words; i++) {
    uint8_t tmp[4];
    memcpy(tmp, ctx->rk + (i - 1) * 4, 4);
    if (i % nk == 0) {
      uint8_t t = tmp[0];
      tmp[0] = AES_SBOX[tmp[1]] ^ rcon[i / nk];
      tmp[1] = AES_SBOX[tmp[2]];
      tmp[2] = AES_SBOX[tmp[3]];
      tmp[3] = AES_SBOX[t];
    } else if (nk > 6 && i % nk == 4) {
      for (int j = 0; j < 4; j++) tmp[j] = AES_SBOX[tmp[j]];
    }
    for (int j = 0; j < 4; j++) ctx->rk[i * 4 + j] = ctx->rk[(i - nk) * 4 + j] ^ tmp[j];
  }
  return 1;
}

static void aes_encrypt_block(const AesCtx* ctx, const uint8_t in[16], uint8_t out[16]) {
  uint8_t s[16];
  for (int i = 0; i < 16; i++) s[i] = in[i] ^ ctx->rk[i];
  for (int round = 1; round <= ctx->nr; round++) {
    uint8_t t[16];
    for (int i = 0; i < 16; i++) s[i] = AES_SBOX[s[i]];
    t[0]=s[0]; t[1]=s[5]; t[2]=s[10]; t[3]=s[15];
    t[4]=s[4]; t[5]=s[9]; t[6]=s[14]; t[7]=s[3];
    t[8]=s[8]; t[9]=s[13]; t[10]=s[2]; t[11]=s[7];
    t[12]=s[12]; t[13]=s[1]; t[14]=s[6]; t[15]=s[11];
    if (round < ctx->nr) {
      for (int c = 0; c < 4; c++) {
        uint8_t a0=t[c*4], a1=t[c*4+1], a2=t[c*4+2], a3=t[c*4+3];
        uint8_t x = a0 ^ a1 ^ a2 ^ a3;
        s[c*4]   = a0 ^ x ^ xtime(a0 ^ a1);
        s[c*4+1] = a1 ^ x ^ xtime(a1 ^ a2);
        s[c*4+2] = a2 ^ x ^ xtime(a2 ^ a3);
        s[c*4+3] = a3 ^ x ^ xtime(a3 ^ a0);
      }
    } else {
      memcpy(s, t, 16);
    }
    const uint8_t* rk = ctx->rk + round * 16;
    for (int i = 0; i < 16; i++) s[i] ^= rk[i];
  }
  memcpy(out, s, 16);
}

static void aes_decrypt_block(const AesCtx* ctx, const uint8_t in[16], uint8_t out[16]) {
  uint8_t s[16];
  const uint8_t* rk = ctx->rk + ctx->nr * 16;
  for (int i = 0; i < 16; i++) s[i] = in[i] ^ rk[i];
  for (int round = ctx->nr - 1; round >= 0; round--) {
    uint8_t t[16];
    t[0]=s[0]; t[5]=s[1]; t[10]=s[2]; t[15]=s[3];
    t[4]=s[4]; t[9]=s[5]; t[14]=s[6]; t[3]=s[7];
    t[8]=s[8]; t[13]=s[9]; t[2]=s[10]; t[7]=s[11];
    t[12]=s[12]; t[1]=s[13]; t[6]=s[14]; t[11]=s[15];
    for (int i = 0; i < 16; i++) t[i] = AES_INV_SBOX[t[i]];
    rk = ctx->rk + round * 16;
    for (int i = 0; i < 16; i++) t[i] ^= rk[i];
    if (round > 0) {
      for (int c = 0; c < 4; c++) {
        uint8_t a0=t[c*4], a1=t[c*4+1], a2=t[c*4+2], a3=t[c*4+3];
        s[c*4]   = gmul(a0,14) ^ gmul(a1,11) ^ gmul(a2,13) ^ gmul(a3,9);
        s[c*4+1] = gmul(a0,9)  ^ gmul(a1,14) ^ gmul(a2,11) ^ gmul(a3,13);
        s[c*4+2] = gmul(a0,13) ^ gmul(a1,9)  ^ gmul(a2,14) ^ gmul(a3,11);
        s[c*4+3] = gmul(a0,11) ^ gmul(a1,13) ^ gmul(a2,9)  ^ gmul(a3,14);
      }
    } else {
      memcpy(s, t, 16);
    }
  }
  memcpy(out, s, 16);
}

/* ---------- NIST SP 800-38D AES-GCM ---------- */
static void ghash_mul(uint8_t x[16], const uint8_t h[16]) {
  uint8_t z[16];
  uint8_t v[16];
  memset(z, 0, 16);
  memcpy(v, h, 16);
  for (int i = 0; i < 128; i++) {
    if ((x[i >> 3] >> (7 - (i & 7))) & 1) {
      for (int j = 0; j < 16; j++) z[j] ^= v[j];
    }
    int lsb = v[15] & 1;
    for (int j = 15; j > 0; j--) v[j] = (uint8_t)((v[j] >> 1) | ((v[j - 1] & 1) << 7));
    v[0] >>= 1;
    if (lsb) v[0] ^= 0xe1;
  }
  memcpy(x, z, 16);
}

static void ghash_update(uint8_t y[16], const uint8_t h[16], const uint8_t* data, size_t len) {
  size_t off = 0;
  while (off < len) {
    size_t chunk = (len - off >= 16) ? 16 : (len - off);
    for (size_t i = 0; i < chunk; i++) y[i] ^= data[off + i];
    ghash_mul(y, h);
    off += chunk;
  }
}

static void gcm_inc32(uint8_t ctr[16]) {
  uint32_t v = ((uint32_t)ctr[12] << 24) | ((uint32_t)ctr[13] << 16) |
               ((uint32_t)ctr[14] << 8) | (uint32_t)ctr[15];
  v++;
  ctr[12] = (uint8_t)(v >> 24);
  ctr[13] = (uint8_t)(v >> 16);
  ctr[14] = (uint8_t)(v >> 8);
  ctr[15] = (uint8_t)v;
}

static int aes_gcm_crypt(
    int encrypt,
    const uint8_t* key, size_t key_len,
    const uint8_t* iv, size_t iv_len,
    const uint8_t* aad, size_t aad_len,
    const uint8_t* in, size_t in_len,
    uint8_t* out, uint8_t tag[16]) {
  AesCtx ctx;
  if (!aes_init(&ctx, key, key_len) || !iv || iv_len == 0) return 0;
  uint8_t h[16], zero[16], j0[16];
  memset(zero, 0, 16);
  aes_encrypt_block(&ctx, zero, h);
  if (iv_len == 12) {
    memcpy(j0, iv, 12);
    j0[12] = 0; j0[13] = 0; j0[14] = 0; j0[15] = 1;
  } else {
    memset(j0, 0, 16);
    ghash_update(j0, h, iv, iv_len);
    uint8_t lenblk[16];
    memset(lenblk, 0, 16);
    uint64_t iv_bits = (uint64_t)iv_len * 8ULL;
    for (int i = 0; i < 8; i++) lenblk[15 - i] = (uint8_t)(iv_bits >> (i * 8));
    ghash_update(j0, h, lenblk, 16);
  }
  uint8_t ctr[16], ks[16];
  memcpy(ctr, j0, 16);
  for (size_t off = 0; off < in_len; off += 16) {
    gcm_inc32(ctr);
    aes_encrypt_block(&ctx, ctr, ks);
    size_t chunk = (in_len - off >= 16) ? 16 : (in_len - off);
    for (size_t i = 0; i < chunk; i++) out[off + i] = in[off + i] ^ ks[i];
  }
  uint8_t s[16];
  memset(s, 0, 16);
  if (aad && aad_len > 0) ghash_update(s, h, aad, aad_len);
  const uint8_t* ct = encrypt ? out : in;
  if (in_len > 0) ghash_update(s, h, ct, in_len);
  uint8_t lenblk[16];
  uint64_t aad_bits = (uint64_t)aad_len * 8ULL;
  uint64_t ct_bits = (uint64_t)in_len * 8ULL;
  for (int i = 0; i < 8; i++) {
    lenblk[7 - i] = (uint8_t)(aad_bits >> (i * 8));
    lenblk[15 - i] = (uint8_t)(ct_bits >> (i * 8));
  }
  ghash_update(s, h, lenblk, 16);
  uint8_t e0[16];
  aes_encrypt_block(&ctx, j0, e0);
  uint8_t calc_tag[16];
  for (int i = 0; i < 16; i++) calc_tag[i] = s[i] ^ e0[i];
  secure_zero(&ctx, sizeof(ctx));
  secure_zero(ks, sizeof(ks));
  secure_zero(e0, sizeof(e0));
  if (encrypt) {
    memcpy(tag, calc_tag, 16);
    return 1;
  }
  int ok = ct_memeq(calc_tag, tag, 16);
  secure_zero(calc_tag, sizeof(calc_tag));
  if (!ok && out && in_len > 0) secure_zero(out, in_len);
  return ok;
}

/* ---------- Base64 & JSON helpers ---------- */
static char* b64_encode_alloc(const uint8_t* data, size_t n, size_t* out_len) {
  static const char tbl[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  size_t len = ((n + 2) / 3) * 4;
  char* out = (char*)malloc(len + 1);
  if (!out) return NULL;
  size_t i = 0, p = 0;
  while (i < n) {
    uint32_t a = data[i++];
    uint32_t has_b = i < n;
    uint32_t b = has_b ? data[i++] : 0;
    uint32_t has_c = i < n;
    uint32_t c = has_c ? data[i++] : 0;
    uint32_t v = (a << 16) | (b << 8) | c;
    out[p++] = tbl[(v >> 18) & 63];
    out[p++] = tbl[(v >> 12) & 63];
    out[p++] = has_b ? tbl[(v >> 6) & 63] : '=';
    out[p++] = has_c ? tbl[v & 63] : '=';
  }
  out[p] = '\0';
  if (out_len) *out_len = p;
  return out;
}

static moonbit_bytes_t make_cstr_bytes(const char* s) {
  size_t n = strlen(s);
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)n, 0);
  if (n > 0) memcpy(out, s, n);
  return out;
}

moonbit_bytes_t emoon_ffi_aes_gcm(
    int32_t encrypt,
    moonbit_bytes_t key, int32_t key_len,
    moonbit_bytes_t iv, int32_t iv_len,
    moonbit_bytes_t aad, int32_t aad_len,
    moonbit_bytes_t input, int32_t input_len,
    moonbit_bytes_t tag_in, int32_t tag_len) {
  if (!key || (key_len != 16 && key_len != 24 && key_len != 32) || !iv || iv_len <= 0) {
    return make_cstr_bytes("{\"ok\":false,\"error\":\"Invalid AES-GCM key or IV\"}");
  }
  if (!encrypt && (!tag_in || tag_len != 16)) {
    return make_cstr_bytes("{\"ok\":false,\"error\":\"Invalid AES-GCM auth tag\"}");
  }
  size_t n = (input && input_len > 0) ? (size_t)input_len : 0;
  uint8_t* out = (uint8_t*)malloc(n > 0 ? n : 1);
  if (!out) return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}");
  uint8_t tag[16];
  if (!encrypt) memcpy(tag, tag_in, 16);
  int ok = aes_gcm_crypt(
      encrypt != 0,
      (const uint8_t*)key, (size_t)key_len,
      (const uint8_t*)iv, (size_t)iv_len,
      (const uint8_t*)aad, (aad && aad_len > 0) ? (size_t)aad_len : 0,
      (const uint8_t*)input, n,
      out, tag);
  if (!ok) {
    free(out);
    return make_cstr_bytes("{\"ok\":false,\"error\":\"Unsupported state or unable to authenticate data\"}");
  }
  size_t db64_len = 0, tb64_len = 0;
  char* db64 = b64_encode_alloc(out, n, &db64_len);
  char* tb64 = encrypt ? b64_encode_alloc(tag, 16, &tb64_len) : NULL;
  free(out);
  if (!db64 || (encrypt && !tb64)) {
    free(db64); free(tb64);
    return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}");
  }
  size_t cap = db64_len + tb64_len + 96;
  char* json = (char*)malloc(cap);
  if (!json) {
    free(db64); free(tb64);
    return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}");
  }
  if (encrypt) {
    snprintf(json, cap, "{\"ok\":true,\"dataB64\":\"%s\",\"tagB64\":\"%s\"}", db64, tb64);
  } else {
    snprintf(json, cap, "{\"ok\":true,\"dataB64\":\"%s\"}", db64);
  }
  moonbit_bytes_t res = make_cstr_bytes(json);
  free(json); free(db64); free(tb64);
  return res;
}

moonbit_bytes_t emoon_ffi_aes_cbc(
    int32_t encrypt,
    moonbit_bytes_t key, int32_t key_len,
    moonbit_bytes_t iv, int32_t iv_len,
    moonbit_bytes_t input, int32_t input_len) {
  AesCtx ctx;
  if (!key || !iv || iv_len != 16 || !aes_init(&ctx, (const uint8_t*)key, (size_t)key_len)) {
    return make_cstr_bytes("{\"ok\":false,\"error\":\"Invalid AES-CBC key or IV\"}");
  }
  size_t n = (input && input_len > 0) ? (size_t)input_len : 0;
  uint8_t prev[16];
  memcpy(prev, iv, 16);
  if (encrypt) {
    size_t pad = 16 - (n % 16);
    size_t total = n + pad;
    uint8_t* out = (uint8_t*)malloc(total);
    if (!out) { secure_zero(&ctx, sizeof(ctx)); return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}"); }
    for (size_t off = 0; off < total; off += 16) {
      uint8_t blk[16];
      for (size_t i = 0; i < 16; i++) {
        uint8_t b = (off + i < n) ? ((const uint8_t*)input)[off + i] : (uint8_t)pad;
        blk[i] = b ^ prev[i];
      }
      aes_encrypt_block(&ctx, blk, out + off);
      memcpy(prev, out + off, 16);
    }
    secure_zero(&ctx, sizeof(ctx));
    size_t b64_len = 0;
    char* b64 = b64_encode_alloc(out, total, &b64_len);
    free(out);
    if (!b64) return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}");
    char* json = (char*)malloc(b64_len + 64);
    if (!json) { free(b64); return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}"); }
    snprintf(json, b64_len + 64, "{\"ok\":true,\"dataB64\":\"%s\"}", b64);
    moonbit_bytes_t res = make_cstr_bytes(json);
    free(json); free(b64);
    return res;
  } else {
    if (n == 0 || (n % 16) != 0) {
      secure_zero(&ctx, sizeof(ctx));
      return make_cstr_bytes("{\"ok\":false,\"error\":\"Invalid AES-CBC ciphertext length\"}");
    }
    uint8_t* out = (uint8_t*)malloc(n);
    if (!out) { secure_zero(&ctx, sizeof(ctx)); return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}"); }
    for (size_t off = 0; off < n; off += 16) {
      uint8_t dec[16];
      aes_decrypt_block(&ctx, (const uint8_t*)input + off, dec);
      for (size_t i = 0; i < 16; i++) out[off + i] = dec[i] ^ prev[i];
      memcpy(prev, (const uint8_t*)input + off, 16);
    }
    secure_zero(&ctx, sizeof(ctx));
    uint8_t pad = out[n - 1];
    int bad = (pad == 0 || pad > 16);
    if (!bad) {
      for (size_t i = 0; i < pad; i++) {
        if (out[n - 1 - i] != pad) bad = 1;
      }
    }
    if (bad) {
      secure_zero(out, n);
      free(out);
      return make_cstr_bytes("{\"ok\":false,\"error\":\"Bad decrypt (invalid PKCS#7 padding)\"}");
    }
    size_t plain_len = n - pad;
    size_t b64_len = 0;
    char* b64 = b64_encode_alloc(out, plain_len, &b64_len);
    secure_zero(out, n);
    free(out);
    if (!b64) return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}");
    char* json = (char*)malloc(b64_len + 64);
    if (!json) { free(b64); return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}"); }
    snprintf(json, b64_len + 64, "{\"ok\":true,\"dataB64\":\"%s\"}", b64);
    moonbit_bytes_t res = make_cstr_bytes(json);
    free(json); free(b64);
    return res;
  }
}

/* ---------- OS-keyring-backed safeStorage (ZERO plaintext fallback) ---------- */
#ifndef __APPLE__
static int hex_decode_32(const char* hex, uint8_t out[32]) {
  size_t n = 0;
  for (size_t i = 0; hex[i] && n < 64; i++) {
    char c = hex[i];
    if (c == '\n' || c == '\r' || c == ' ' || c == '\t') continue;
    int v = -1;
    if (c >= '0' && c <= '9') v = c - '0';
    else if (c >= 'a' && c <= 'f') v = c - 'a' + 10;
    else if (c >= 'A' && c <= 'F') v = c - 'A' + 10;
    else return 0;
    if ((n & 1) == 0) out[n >> 1] = (uint8_t)(v << 4);
    else out[n >> 1] |= (uint8_t)v;
    n++;
  }
  return n == 64;
}

static int run_secret_tool(const char* const argv[], const char* stdin_data, char* stdout_buf, size_t stdout_cap) {
  int in_p[2] = {-1, -1}, out_p[2] = {-1, -1};
  if (pipe(out_p) != 0) return -1;
  if (stdin_data && pipe(in_p) != 0) {
    close(out_p[0]); close(out_p[1]);
    return -1;
  }
  pid_t pid = fork();
  if (pid < 0) {
    close(out_p[0]); close(out_p[1]);
    if (in_p[0] >= 0) { close(in_p[0]); close(in_p[1]); }
    return -1;
  }
  if (pid == 0) {
    close(out_p[0]);
    dup2(out_p[1], STDOUT_FILENO);
    close(out_p[1]);
    int devnull = open("/dev/null", O_WRONLY);
    if (devnull >= 0) { dup2(devnull, STDERR_FILENO); close(devnull); }
    if (stdin_data) {
      close(in_p[1]);
      dup2(in_p[0], STDIN_FILENO);
      close(in_p[0]);
    } else {
      int dn = open("/dev/null", O_RDONLY);
      if (dn >= 0) { dup2(dn, STDIN_FILENO); close(dn); }
    }
    execvp(argv[0], (char* const*)argv);
    _exit(127);
  }
  close(out_p[1]);
  if (stdin_data) {
    close(in_p[0]);
    size_t slen = strlen(stdin_data);
    size_t off = 0;
    while (off < slen) {
      ssize_t w = write(in_p[1], stdin_data + off, slen - off);
      if (w <= 0) break;
      off += (size_t)w;
    }
    close(in_p[1]);
  }
  size_t total = 0;
  if (stdout_buf && stdout_cap > 1) {
    for (;;) {
      ssize_t r = read(out_p[0], stdout_buf + total, stdout_cap - 1 - total);
      if (r > 0) {
        total += (size_t)r;
        if (total + 1 >= stdout_cap) break;
      } else if (r < 0 && errno == EINTR) continue;
      else break;
    }
    stdout_buf[total] = '\0';
  }
  close(out_p[0]);
  int wst = 0;
  while (waitpid(pid, &wst, 0) < 0 && errno == EINTR) {}
  return WIFEXITED(wst) ? WEXITSTATUS(wst) : -1;
}
#endif

static int safe_storage_get_or_create_key(const char* app_name, int allow_create, uint8_t key_out[32], const char** backend_out) {
  const char* account = (app_name && app_name[0]) ? app_name : "emoon";
#ifdef __APPLE__
  *backend_out = "keychain";
  CFStringRef svc = CFSTR("emoon.safeStorage");
  CFStringRef acct = CFStringCreateWithCString(kCFAllocatorDefault, account, kCFStringEncodingUTF8);
  if (!acct) return 0;
  const void* qkeys[] = { kSecClass, kSecAttrService, kSecAttrAccount, kSecReturnData, kSecMatchLimit };
  const void* qvals[] = { kSecClassGenericPassword, svc, acct, kCFBooleanTrue, kSecMatchLimitOne };
  CFDictionaryRef query = CFDictionaryCreate(kCFAllocatorDefault, qkeys, qvals, 5,
      &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  CFTypeRef result = NULL;
  OSStatus st = SecItemCopyMatching(query, &result);
  CFRelease(query);
  if (st == errSecSuccess && result && CFGetTypeID(result) == CFDataGetTypeID()) {
    CFDataRef data = (CFDataRef)result;
    int ok = (CFDataGetLength(data) == 32);
    if (ok) memcpy(key_out, CFDataGetBytePtr(data), 32);
    CFRelease(result);
    CFRelease(acct);
    return ok;
  }
  if (result) CFRelease(result);
  if (!allow_create || st != errSecItemNotFound) {
    CFRelease(acct);
    return 0;
  }
  if (!csprng_fill(key_out, 32)) { CFRelease(acct); return 0; }
  CFDataRef keyData = CFDataCreate(kCFAllocatorDefault, key_out, 32);
  const void* akeys[] = { kSecClass, kSecAttrService, kSecAttrAccount, kSecValueData };
  const void* avals[] = { kSecClassGenericPassword, svc, acct, keyData };
  CFDictionaryRef addDict = CFDictionaryCreate(kCFAllocatorDefault, akeys, avals, 4,
      &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  OSStatus ast = SecItemAdd(addDict, NULL);
  CFRelease(addDict);
  CFRelease(keyData);
  CFRelease(acct);
  return ast == errSecSuccess;
#else
  *backend_out = "unknown";
  const char* dbus = getenv("DBUS_SESSION_BUS_ADDRESS");
  if (!dbus || !dbus[0]) return 0;
  char buf[256];
  const char* lookup_argv[] = {"secret-tool", "lookup", "service", "emoon-safe-storage", "account", account, NULL};
  int rc = run_secret_tool(lookup_argv, NULL, buf, sizeof(buf));
  if (rc == 0 && hex_decode_32(buf, key_out)) {
    *backend_out = "gnome_libsecret";
    secure_zero(buf, sizeof(buf));
    return 1;
  }
  secure_zero(buf, sizeof(buf));
  if (!allow_create) return 0;
  if (!csprng_fill(key_out, 32)) return 0;
  static const char hex[] = "0123456789abcdef";
  char hexkey[66];
  for (int i = 0; i < 32; i++) {
    hexkey[i * 2] = hex[(key_out[i] >> 4) & 0x0f];
    hexkey[i * 2 + 1] = hex[key_out[i] & 0x0f];
  }
  hexkey[64] = '\n';
  hexkey[65] = '\0';
  const char* store_argv[] = {"secret-tool", "store", "--label=emoon safeStorage", "service", "emoon-safe-storage", "account", account, NULL};
  int src = run_secret_tool(store_argv, hexkey, NULL, 0);
  secure_zero(hexkey, sizeof(hexkey));
  if (src == 0) {
    *backend_out = "gnome_libsecret";
    return 1;
  }
  secure_zero(key_out, 32);
  return 0;
#endif
}

moonbit_bytes_t emoon_ffi_safe_storage_status(moonbit_bytes_t app_name, int32_t app_name_len) {
  char name[128];
  size_t n = (app_name && app_name_len > 0) ? (size_t)app_name_len : 0;
  if (n >= sizeof(name)) n = sizeof(name) - 1;
  if (n > 0) memcpy(name, app_name, n);
  name[n] = '\0';
  uint8_t key[32];
  const char* backend = "unknown";
  int ok = safe_storage_get_or_create_key(name, 1, key, &backend);
  secure_zero(key, sizeof(key));
  char json[128];
  snprintf(json, sizeof(json), "{\"available\":%s,\"backend\":\"%s\"}",
           ok ? "true" : "false", ok ? backend : "unknown");
  return make_cstr_bytes(json);
}

moonbit_bytes_t emoon_ffi_safe_storage_encrypt(
    moonbit_bytes_t app_name, int32_t app_name_len,
    moonbit_bytes_t plain, int32_t plain_len) {
  char name[128];
  size_t n = (app_name && app_name_len > 0) ? (size_t)app_name_len : 0;
  if (n >= sizeof(name)) n = sizeof(name) - 1;
  if (n > 0) memcpy(name, app_name, n);
  name[n] = '\0';
  uint8_t key[32];
  const char* backend = "unknown";
  if (!safe_storage_get_or_create_key(name, 1, key, &backend)) {
    secure_zero(key, sizeof(key));
    return make_cstr_bytes("{\"ok\":false,\"error\":\"emoon: safeStorage encryption is unavailable (no OS keyring; plaintext fallback disabled)\"}");
  }
  uint8_t iv[12];
  if (!csprng_fill(iv, sizeof(iv))) {
    secure_zero(key, sizeof(key));
    return make_cstr_bytes("{\"ok\":false,\"error\":\"emoon: safeStorage CSPRNG failed\"}");
  }
  size_t plen = (plain && plain_len > 0) ? (size_t)plain_len : 0;
  size_t total = 3 + 12 + plen + 16;
  uint8_t* blob = (uint8_t*)malloc(total);
  if (!blob) {
    secure_zero(key, sizeof(key));
    return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}");
  }
  blob[0] = 'v'; blob[1] = '1'; blob[2] = '0';
  memcpy(blob + 3, iv, 12);
  char aad[192];
  int aad_n = snprintf(aad, sizeof(aad), "emoon:safeStorage:v10:%s", name[0] ? name : "emoon");
  uint8_t tag[16];
  int ok = aes_gcm_crypt(1, key, 32, iv, 12, (const uint8_t*)aad, (size_t)aad_n,
                         (const uint8_t*)plain, plen, blob + 15, tag);
  secure_zero(key, sizeof(key));
  if (!ok) {
    free(blob);
    return make_cstr_bytes("{\"ok\":false,\"error\":\"emoon: safeStorage encryption failed\"}");
  }
  memcpy(blob + 15 + plen, tag, 16);
  size_t b64_len = 0;
  char* b64 = b64_encode_alloc(blob, total, &b64_len);
  free(blob);
  if (!b64) return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}");
  char* json = (char*)malloc(b64_len + 64);
  if (!json) { free(b64); return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}"); }
  snprintf(json, b64_len + 64, "{\"ok\":true,\"dataB64\":\"%s\"}", b64);
  moonbit_bytes_t res = make_cstr_bytes(json);
  free(json); free(b64);
  return res;
}

moonbit_bytes_t emoon_ffi_safe_storage_decrypt(
    moonbit_bytes_t app_name, int32_t app_name_len,
    moonbit_bytes_t cipher, int32_t cipher_len) {
  if (!cipher || cipher_len < 3 + 12 + 16 ||
      cipher[0] != 'v' || cipher[1] != '1' || cipher[2] != '0') {
    return make_cstr_bytes("{\"ok\":false,\"error\":\"emoon: safeStorage invalid ciphertext header\"}");
  }
  char name[128];
  size_t n = (app_name && app_name_len > 0) ? (size_t)app_name_len : 0;
  if (n >= sizeof(name)) n = sizeof(name) - 1;
  if (n > 0) memcpy(name, app_name, n);
  name[n] = '\0';
  uint8_t key[32];
  const char* backend = "unknown";
  if (!safe_storage_get_or_create_key(name, 0, key, &backend)) {
    secure_zero(key, sizeof(key));
    return make_cstr_bytes("{\"ok\":false,\"error\":\"emoon: safeStorage decryption is unavailable (no OS keyring; plaintext fallback disabled)\"}");
  }
  size_t plen = (size_t)cipher_len - 3 - 12 - 16;
  uint8_t* out = (uint8_t*)malloc(plen > 0 ? plen : 1);
  if (!out) {
    secure_zero(key, sizeof(key));
    return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}");
  }
  char aad[192];
  int aad_n = snprintf(aad, sizeof(aad), "emoon:safeStorage:v10:%s", name[0] ? name : "emoon");
  uint8_t tag[16];
  memcpy(tag, (const uint8_t*)cipher + 15 + plen, 16);
  int ok = aes_gcm_crypt(0, key, 32, (const uint8_t*)cipher + 3, 12,
                         (const uint8_t*)aad, (size_t)aad_n,
                         (const uint8_t*)cipher + 15, plen, out, tag);
  secure_zero(key, sizeof(key));
  if (!ok) {
    free(out);
    return make_cstr_bytes("{\"ok\":false,\"error\":\"emoon: safeStorage authentication failed\"}");
  }
  size_t b64_len = 0;
  char* b64 = b64_encode_alloc(out, plen, &b64_len);
  secure_zero(out, plen);
  free(out);
  if (!b64) return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}");
  char* json = (char*)malloc(b64_len + 64);
  if (!json) { free(b64); return make_cstr_bytes("{\"ok\":false,\"error\":\"Out of memory\"}"); }
  snprintf(json, b64_len + 64, "{\"ok\":true,\"dataB64\":\"%s\"}", b64);
  moonbit_bytes_t res = make_cstr_bytes(json);
  free(json); free(b64);
  return res;
}
