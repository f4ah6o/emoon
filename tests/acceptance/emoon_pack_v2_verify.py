import sys, struct, hashlib, zlib, json

def require(cond, msg):
    if not cond:
        raise AssertionError(msg)

packed_path, runtime_path, expected_path = sys.argv[1:4]
data = open(packed_path, 'rb').read()
runtime = open(runtime_path, 'rb').read()
expected = json.load(open(expected_path, 'r', encoding='utf-8'))

require(len(runtime) > 0, 'runtime is empty')
require(data[:len(runtime)] == runtime, 'packed output does not begin with the exact runtime bytes')
image = data[len(runtime):]
require(len(image) >= 256, 'image shorter than footer')
footer = image[-256:]
require(footer[0:8] == b'EMOONPK2', 'footer magic_start mismatch')
footer_len, format_version = struct.unpack_from('<HH', footer, 8)
(flags, payload_offset, payload_size, manifest_offset, manifest_size,
 entry_count, chunk_count, image_size) = struct.unpack_from('<IQQQQQQQ', footer, 12)
require(footer_len == 256, 'footer_len is not 256')
require(format_version == 2, 'format_version is not 2')
require(flags == 0, 'footer flags nonzero')
require(payload_offset == 0, 'payload_offset must be zero')
require(manifest_offset == payload_offset + payload_size, 'manifest_offset inconsistent')
require(image_size == len(image), 'image_size does not match packed output minus runtime')
require(manifest_offset + manifest_size + 256 == len(image), 'manifest/footer do not end at EOF')
require(footer[136:216] == bytes(80), 'footer reserved bytes nonzero')
require(footer[248:256] == b'2KPNOOME', 'footer magic_end mismatch')
payload_sha256 = footer[72:104]
manifest_sha256 = footer[104:136]
footer_sha256 = footer[216:248]
require(footer_sha256 == hashlib.sha256(footer[:216]).digest(), 'footer_sha256 mismatch')

payload = image[payload_offset:payload_offset + payload_size]
manifest = image[manifest_offset:manifest_offset + manifest_size]
require(hashlib.sha256(payload).digest() == payload_sha256, 'payload_sha256 mismatch')
require(hashlib.sha256(manifest).digest() == manifest_sha256, 'manifest_sha256 mismatch')

require(manifest[0:8] == b'EMANIF02', 'manifest magic mismatch')
mver, mhdr, mflags, ecount, ccount = struct.unpack_from('<HHIQQ', manifest, 8)
require((mver, mhdr, mflags) == (2, 32, 0), 'manifest header invalid')
require(ecount == entry_count and ccount == chunk_count, 'manifest/footer counts differ')

pos = 32
entries = []
for _ in range(ecount):
    (path_len,) = struct.unpack_from('<I', manifest, pos)
    pos += 4
    require(1 <= path_len <= 4096, 'path_len out of range')
    path_bytes = manifest[pos:pos + path_len]
    pos += path_len
    path_text = path_bytes.decode('utf-8')
    typ, eflags, reserved = struct.unpack_from('<BBH', manifest, pos)
    pos += 4
    require(typ == 1, 'entry type is not regular=1')
    require((eflags & ~1) == 0 and reserved == 0, 'entry flags/reserved invalid')
    (size,) = struct.unpack_from('<Q', manifest, pos)
    pos += 8
    esha = manifest[pos:pos + 32]
    pos += 32
    first, cnt = struct.unpack_from('<QQ', manifest, pos)
    pos += 16
    entries.append({
        'path': path_text, 'executable': bool(eflags & 1), 'size': size,
        'sha256': esha.hex(), 'first_chunk': first, 'chunk_count': cnt,
    })

chunks = []
for _ in range(ccount):
    codec, cflags, reserved = struct.unpack_from('<BBH', manifest, pos)
    pos += 4
    stored_offset, stored_length, plaintext_length, reserved2 = struct.unpack_from('<QQII', manifest, pos)
    pos += 24
    psha = manifest[pos:pos + 32]
    pos += 32
    ssha = manifest[pos:pos + 32]
    pos += 32
    require(cflags == 0 and reserved == 0 and reserved2 == 0, 'chunk reserved fields nonzero')
    require(codec in (1, 2), 'unsupported codec %d in packed output' % codec)
    require(1 <= stored_length <= 8388608, 'stored_length out of range')
    require(1 <= plaintext_length <= 4194304, 'plaintext_length out of range')
    chunks.append({
        'codec': codec, 'stored_offset': stored_offset,
        'stored_length': stored_length, 'plaintext_length': plaintext_length,
        'plain_sha256': psha, 'stored_sha256': ssha,
    })
require(pos == len(manifest), 'manifest has trailing bytes')

paths = [e['path'].encode('utf-8') for e in entries]
require(paths == sorted(paths), 'paths are not sorted bytewise')
require(len(set(paths)) == len(paths), 'duplicate paths in manifest')

expected_offset = 0
decoded = []
for index, chunk in enumerate(chunks):
    require(chunk['stored_offset'] == expected_offset,
            'chunk offset gap/overlap at %d' % index)
    expected_offset += chunk['stored_length']
    stored = payload[chunk['stored_offset']:chunk['stored_offset'] + chunk['stored_length']]
    require(len(stored) == chunk['stored_length'], 'stored slice out of bounds at %d' % index)
    require(hashlib.sha256(stored).digest() == chunk['stored_sha256'],
            'stored hash mismatch at %d' % index)
    if chunk['codec'] == 1:
        require(chunk['stored_length'] == chunk['plaintext_length'], 'store length mismatch')
        require(chunk['stored_sha256'] == chunk['plain_sha256'], 'store hash mismatch')
        plain = stored
    else:
        inflater = zlib.decompressobj(-15)
        plain = inflater.decompress(stored) + inflater.flush()
        require(inflater.eof, 'deflate stream truncated at %d' % index)
        require(inflater.unused_data == b'' and inflater.unconsumed_tail == b'',
                'deflate trailing data at %d' % index)
    require(len(plain) == chunk['plaintext_length'], 'plaintext length mismatch at %d' % index)
    require(hashlib.sha256(plain).digest() == chunk['plain_sha256'],
            'plaintext hash mismatch at %d' % index)
    decoded.append(plain)
require(expected_offset == payload_size, 'chunks do not end at payload_size')

next_chunk = 0
for entry in entries:
    if entry['size'] == 0:
        require(entry['first_chunk'] == 0 and entry['chunk_count'] == 0,
                'empty file chunk mapping invalid for %s' % entry['path'])
        require(entry['sha256'] == hashlib.sha256(b'').hexdigest(),
                'empty file hash invalid for %s' % entry['path'])
        continue
    require(entry['chunk_count'] > 0, 'nonempty file has no chunks: %s' % entry['path'])
    require(entry['first_chunk'] == next_chunk,
            'entry chunk ranges are not contiguous at %s' % entry['path'])
    require(entry['first_chunk'] + entry['chunk_count'] <= len(chunks),
            'entry range out of bounds for %s' % entry['path'])
    entry_hash = hashlib.sha256()
    total = 0
    for ci in range(entry['first_chunk'], entry['first_chunk'] + entry['chunk_count']):
        entry_hash.update(decoded[ci])
        total += chunks[ci]['plaintext_length']
    require(total == entry['size'], 'entry size mismatch for %s' % entry['path'])
    require(entry_hash.hexdigest() == entry['sha256'],
            'entry plaintext hash mismatch for %s' % entry['path'])
    next_chunk = entry['first_chunk'] + entry['chunk_count']
require(next_chunk == len(chunks), 'chunks are not fully owned by entries')

expected_files = expected['files']
require(len(entries) == len(expected_files),
        'entry count mismatch: got %d expected %d' % (len(entries), len(expected_files)))
for parsed, wanted in zip(entries, expected_files):
    require(parsed['path'] == wanted['path'],
            'path mismatch: got %r expected %r' % (parsed['path'], wanted['path']))
    require(parsed['executable'] == bool(wanted['executable']),
            'executable flag mismatch for %s' % parsed['path'])
    require(parsed['size'] == wanted['size'] and parsed['sha256'] == wanted['sha256'],
            'content hash/size mismatch for %s' % parsed['path'])
    if 'chunks' in wanted:
        got_codecs = [chunks[ci]['codec'] for ci in range(parsed['first_chunk'], parsed['first_chunk'] + parsed['chunk_count'])]
        require(got_codecs == wanted['chunks'],
                'codec selection mismatch for %s: got %r expected %r' %
                (parsed['path'], got_codecs, wanted['chunks']))
    if 'chunk_count' in wanted:
        require(parsed['chunk_count'] == wanted['chunk_count'],
                'chunk count mismatch for %s' % parsed['path'])
if 'all_codec' in expected:
    require(all(c['codec'] == expected['all_codec'] for c in chunks),
            'not all chunks use the expected codec')
if 'min_chunks' in expected:
    require(len(chunks) >= expected['min_chunks'], 'too few chunks in packed output')

print(json.dumps({
    'entry_count': len(entries), 'chunk_count': len(chunks),
    'payload_size': payload_size, 'manifest_size': manifest_size,
    'image_size': len(image), 'output_size': len(data),
    'payload_sha256': payload_sha256.hex(),
    'entries': [
        {'path': entry['path'], 'executable': entry['executable'],
         'size': entry['size'], 'sha256': entry['sha256']}
        for entry in entries
    ],
}))
