import hashlib, json, struct, sys

def require(condition, message):
    if not condition:
        raise AssertionError(message)

packed_path = sys.argv[1]
data = open(packed_path, 'rb').read()
require(len(data) >= 160, 'packed output is shorter than the v1 footer')
footer = data[-160:]
require(footer[0:8] == b'EMOONPCK', 'v1 footer magic mismatch')
version, footer_len = struct.unpack_from('<II', footer, 8)
require(version == 1 and footer_len == 160, 'v1 footer version or length mismatch')
payload_offset, payload_len, manifest_offset, manifest_len = struct.unpack_from('<QQQQ', footer, 16)
(entry_count,) = struct.unpack_from('<Q', footer, 112)
(flags,) = struct.unpack_from('<Q', footer, 120)
require(flags == 0, 'v1 footer flags are nonzero')
require(footer[128:160] == hashlib.sha256(footer[:128]).digest(), 'v1 footer checksum mismatch')
require(payload_offset + payload_len == manifest_offset, 'v1 payload/manifest geometry mismatch')
require(manifest_offset + manifest_len + 160 == len(data), 'v1 manifest/footer geometry mismatch')
payload = data[payload_offset:payload_offset + payload_len]
manifest = data[manifest_offset:manifest_offset + manifest_len]
require(hashlib.sha256(payload).digest() == footer[48:80], 'v1 payload hash mismatch')
require(hashlib.sha256(manifest).digest() == footer[80:112], 'v1 manifest hash mismatch')
require(manifest[0:8] == b'EMOONMF1', 'v1 manifest magic mismatch')
mversion, mflags, mcount = struct.unpack_from('<IIQ', manifest, 8)
require((mversion, mflags, mcount) == (1, 0, entry_count), 'v1 manifest header mismatch')

position = 24
entries = []
for _ in range(entry_count):
    path_len, executable, size, compressed_offset, compressed_len = struct.unpack_from('<IIQQQ', manifest, position)
    sha = manifest[position + 32:position + 64]
    position += 64
    require(1 <= path_len <= 4096, 'v1 path length out of range')
    path_bytes = manifest[position:position + path_len]
    position += path_len
    require(executable in (0, 1), 'v1 executable flag is not a boolean')
    require(compressed_offset + compressed_len <= payload_len, 'v1 payload extent out of range')
    entries.append({
        'path': path_bytes.decode('utf-8'),
        'executable': bool(executable),
        'size': size,
        'sha256': sha.hex(),
    })
require(position == len(manifest), 'v1 manifest has trailing bytes')

print(json.dumps({'entry_count': entry_count, 'entries': entries}))
