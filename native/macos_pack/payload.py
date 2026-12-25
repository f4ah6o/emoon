"""Records: mode byte, little endian path/data lengths, relative path, contents."""
import shutil
import stat
import struct
import sys
from pathlib import Path

runtime, app, output = map(Path, sys.argv[1:])
if not app.is_dir() or app.is_symlink():
    sys.exit('expected an application directory')


def emit(source, name):
    mode = source.lstat().st_mode
    if stat.S_ISDIR(mode):
        kind = 1
    elif stat.S_ISREG(mode):
        kind = 3 if mode & 0o111 else 2
    else:
        sys.exit(f'unsupported link or special file: {source}')
    path = name.encode()
    out.write(struct.pack('<BIQ', kind, len(path), 0 if kind == 1 else source.stat().st_size))
    out.write(path)
    if kind == 1:
        for child in sorted(source.iterdir()):
            emit(child, name + '/' + child.name)
    else:
        with source.open('rb') as data:
            shutil.copyfileobj(data, out)


with output.open('xb') as out:
    emit(runtime, 'emoon')
    emit(runtime.with_name('emoon-open-dialog'), 'emoon-open-dialog')
    emit(app, 'app')
    out.write(b'\0')
