"""Avoid lipo's 32-bit fat_arch size limit for large native V8 archives."""
import os
import struct
import subprocess
import sys


def verify(stream, length):
    if stream.read(8) != b'!<arch>\n':
        raise ValueError('not a static archive')
    objects = 0
    while stream.tell() < length:
        header = stream.read(60)
        if header[58:] != b'`\n':
            raise ValueError('invalid member header')
        size = int(header[48:58])
        end = stream.tell() + size
        if size < 0 or end > length:
            raise ValueError('invalid member size')
        name = header[:16].rstrip()
        if name.startswith(b'#1/'):
            count = int(name[3:])
            if not 0 < count <= min(size, 65536):
                raise ValueError('invalid BSD archive name')
            name = stream.read(count).rstrip(b'\0')
        if name not in (b'/', b'//', b'/SYM64/') and not name.startswith(b'__.SYMDEF'):
            if end - stream.tell() < 8 or stream.read(8) != struct.pack('<II', 0xfeedfacf, 0x0100000c):
                raise ValueError(f'not arm64 Mach-O: {name!r}')
            objects += 1
        stream.seek(end + size % 2)
    if not objects:
        raise ValueError('no object members')


if __name__ == '__main__':
    for path in sys.argv[1:]:
        length = os.path.getsize(path)
        if length < 2**32:
            subprocess.run(['/usr/bin/lipo', path, '-verify_arch', 'arm64'], check=True)
        else:
            with open(path, 'rb') as archive:
                verify(archive, length)
