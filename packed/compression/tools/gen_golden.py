#!/usr/bin/env python3
"""Generate independent oracle vectors for packed/compression tests.

Independent oracle / provenance:
  - SHA-256 expectations come from Python 3's standard-library hashlib
    (OpenSSL-backed SHA-256), not from MoonBit or this repo.
  - Raw DEFLATE expectations come from Python 3's standard-library zlib
    compressobj(level, zlib.DEFLATED, -15): raw RFC 1951 streams without
    zlib/gzip wrappers, levels 0-9.
  - NIST FIPS 180-4 SHA-256 vectors (empty, "abc", 448-bit, 896-bit and
    1,000,000 x "a") are verified against hashlib below and embedded in the
    MoonBit tests as published constants.

The payload builders here mirror packed/compression/test_helpers_test.mbt.
This script only prints MoonBit literal fragments to stdout; it never writes
files into the repository.
"""

import hashlib
import zlib


def pattern_bytes(length: int) -> bytes:
    return bytes((i * 37 + 11) & 0xFF for i in range(length))


def interop_text() -> bytes:
    return b"emoon packed v2 raw deflate interop\r\n" * 128


def interop_binary() -> bytes:
    return bytes(i & 0xFF for i in range(4096))


def interop_zeros(length: int) -> bytes:
    return bytes(length)


def raw_deflate(data: bytes, level: int) -> bytes:
    compressor = zlib.compressobj(level, zlib.DEFLATED, -15)
    return compressor.compress(data) + compressor.flush()


def main() -> None:
    print("// SHA-256 boundary vectors: pattern_bytes(n) = (i*37+11) & 0xFF")
    for n in [0, 1, 3, 55, 56, 63, 64, 65, 119, 120, 127, 128, 129, 1000]:
        print(f"sha256(pattern({n})) = {hashlib.sha256(pattern_bytes(n)).hexdigest()}")
    print(
        "sha256(1e6 * 'a') =",
        hashlib.sha256(b"a" * 1_000_000).hexdigest(),
    )

    print("\n// Published NIST FIPS 180-4 vectors verified with hashlib")
    nist = [
        b"",
        b"abc",
        b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
        b"abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
        b"a" * 1_000_000,
    ]
    for data in nist:
        print(len(data), hashlib.sha256(data).hexdigest())

    print("\n// Raw DEFLATE vectors from zlib.compressobj(level, DEFLATED, -15)")
    payloads = [
        ("abc", b"abc", 6),
        ("interop_text", interop_text(), 6),
        ("interop_binary", interop_binary(), 9),
        ("interop_zeros_65536", interop_zeros(65536), 6),
    ]
    for name, data, level in payloads:
        encoded = raw_deflate(data, level)
        print(
            f"{name}: payload_len={len(data)} level={level} stored_len={len(encoded)}"
        )
        print(f"  payload_sha256={hashlib.sha256(data).hexdigest()}")
        print(f"  stored_sha256 ={hashlib.sha256(encoded).hexdigest()}")
        print(f'  "{encoded.hex()}"')


if __name__ == "__main__":
    main()
