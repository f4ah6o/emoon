"""Compressed payload records for the macOS single-binary launcher.

Layout (little endian):
  header: b"EMOONPK2", u32 version (2), u32 flags (0), u64 raw_size, u64 block_count
  blocks: u32 compressed_size, u32 raw_size, zlib stream inflating to raw_size bytes

The concatenated raw blocks are the record stream:
  u8 kind (1 directory, 2 file, 3 executable file)
  u32 path length, u64 content size, relative path bytes, content bytes
  terminated by a single zero byte.
"""
import os
import stat
import struct
import sys
import zlib
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

MAGIC = b'EMOONPK2'
VERSION = 2
BLOCK_SIZE = 8 << 20
LEVEL = 6
HEADER = struct.Struct('<8sIIQQ')
BLOCK_HEADER = struct.Struct('<II')
WORKERS = max(1, min(4, os.cpu_count() or 1))

runtime, app, output = map(Path, sys.argv[1:])
if not app.is_dir() or app.is_symlink():
    sys.exit('expected an application directory')


def compress(block):
    compressor = zlib.compressobj(LEVEL, zlib.DEFLATED, 15, 9)
    return compressor.compress(block) + compressor.flush()


class BlockWriter:
    """Buffer raw record bytes and emit independently compressed blocks in order."""

    def __init__(self, out):
        self.out = out
        self.buffer = bytearray()
        self.pending = deque()
        self.pool = ThreadPoolExecutor(max_workers=WORKERS)
        self.raw_size = 0
        self.block_count = 0

    def write(self, data):
        self.raw_size += len(data)
        view = memoryview(data)
        while view:
            take = min(BLOCK_SIZE - len(self.buffer), len(view))
            self.buffer += view[:take]
            view = view[take:]
            if len(self.buffer) == BLOCK_SIZE:
                self._submit()

    def _submit(self):
        block = bytes(self.buffer)
        self.buffer.clear()
        self.pending.append((len(block), self.pool.submit(compress, block)))
        self._drain(WORKERS)

    def _drain(self, keep):
        while len(self.pending) > keep:
            raw_length, future = self.pending.popleft()
            compressed = future.result()
            self.out.write(BLOCK_HEADER.pack(len(compressed), raw_length))
            self.out.write(compressed)
            self.block_count += 1

    def finish(self):
        if self.buffer:
            self._submit()
        self._drain(0)
        self.pool.shutdown()
        return self.raw_size, self.block_count


def emit(source, name, writer):
    mode = source.lstat().st_mode
    if stat.S_ISDIR(mode):
        kind = 1
    elif stat.S_ISREG(mode):
        kind = 3 if mode & 0o111 else 2
    else:
        sys.exit(f'unsupported link or special file: {source}')
    path = name.encode()
    writer.write(struct.pack('<BIQ', kind, len(path), 0 if kind == 1 else source.stat().st_size))
    writer.write(path)
    if kind == 1:
        for child in sorted(source.iterdir()):
            emit(child, name + '/' + child.name, writer)
    else:
        with source.open('rb') as data:
            while chunk := data.read(1 << 20):
                writer.write(chunk)


with output.open('xb') as out:
    out.write(b'\0' * HEADER.size)
    writer = BlockWriter(out)
    emit(runtime, 'emoon', writer)
    emit(runtime.with_name('emoon-open-dialog'), 'emoon-open-dialog', writer)
    emit(app, 'app', writer)
    writer.write(b'\0')
    raw_size, block_count = writer.finish()
    out.seek(0)
    out.write(HEADER.pack(MAGIC, VERSION, 0, raw_size, block_count))
