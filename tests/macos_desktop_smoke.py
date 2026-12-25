"""Require a visible window owned by the extracted DSH runtime on a disposable Mac."""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time

with tempfile.TemporaryDirectory(prefix='desktop smoke ') as tmp:
    root = Path(tmp)
    trace = root / 'trace.jsonl'
    trace.touch()
    probe = root / 'window.swift'
    probe.write_text('''import CoreGraphics
import Foundation
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String:Any]] ?? []
let pid = Int(CommandLine.arguments[1])!
let visible = list.contains { w in
    (w[kCGWindowOwnerPID as String] as? Int) == pid && (w[kCGWindowLayer as String] as? Int) == 0
}
exit(visible ? 0 : 1)
''')
    subprocess.run(['xcrun', 'swiftc', probe, '-o', root / 'probe'], check=True)
    env = dict(HOME=tmp, PATH='/usr/bin:/bin:/usr/sbin:/sbin', EMOON_PERF_TRACE=str(trace))
    proc = subprocess.Popen(['/usr/bin/sandbox-exec', '-p', '(version 1)(allow default)(deny network*)',
                             Path(sys.argv[1]).resolve()], env=env, cwd=root, start_new_session=True)
    try:
        for _ in range(90):
            time.sleep(1)
            if proc.poll() is not None:
                raise RuntimeError(f'Desktop ended early: {proc.returncode}')
            events = [json.loads(line) for line in trace.read_text().splitlines()]
            pid = next((e['pid'] for e in events if e['phase'] == 'main.node_env.done'), None)
            if pid and os.getpgid(pid) == proc.pid and subprocess.run([root / 'probe', str(pid)]).returncode == 0:
                print('DSH native desktop window visible')
                os.kill(pid, signal.SIGTERM)
                proc.wait(timeout=15)
                break
        else:
            raise RuntimeError('No desktop window: ' + trace.read_text()[-1500:])
    finally:
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.wait()
