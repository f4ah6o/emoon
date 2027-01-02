#!/usr/bin/env python3
"""End-to-end tests for the compressed macOS pack payload and launcher.

Runs on macOS arm64 without MoonBit: compiles tiny arm64 stub binaries as the
runtime and open-dialog helper, packs a synthetic app through
scripts/pack_macos.sh, then verifies the live extracted tree (paths, contents,
modes), EMOON_PACK_TMPDIR ownership/cleanup, argv/env forwarding, exit codes,
and corrupt payload handling.
"""
import hashlib
import os
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACK = ROOT / "scripts" / "pack_macos.sh"
PAYLOAD = ROOT / "native" / "macos_pack" / "payload.py"
LAUNCHER = ROOT / "native" / "macos_pack" / "launcher.c"

RUNTIME_C = r"""
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(int argc, char **argv) {
    const char *ready = getenv("PACK_TEST_READY");
    const char *go = getenv("PACK_TEST_GO");
    const char *code = getenv("PACK_TEST_EXIT");
    if (ready) {
        FILE *f = fopen(ready, "w");
        if (!f) return 90;
        const char *app = getenv("EMOON_PACKAGED_APP_DIR");
        fprintf(f, "packaged_app_dir=%s\n", app ? app : "");
        for (int i = 0; i < argc; i++) fprintf(f, "argv%d=%s\n", i, argv[i]);
        fclose(f);
    }
    if (go) {
        while (access(go, F_OK) != 0) usleep(10000);
    }
    return code ? atoi(code) : 0;
}
"""

HELPER_C = "int main(void) { return 0; }\n"


def run(cmd, **kwargs):
    return subprocess.run(cmd, text=True, capture_output=True, **kwargs)


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as data:
        for chunk in iter(lambda: data.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def write_file(path, data, mode=0o644):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    os.chmod(path, mode)


def scan_tree(root):
    tree = {}
    for directory, dirnames, filenames in os.walk(root):
        base = Path(directory)
        for name in dirnames:
            entry = base / name
            st = entry.lstat()
            assert stat.S_ISDIR(st.st_mode), entry
            tree[entry.relative_to(root).as_posix()] = (stat.S_IMODE(st.st_mode), None)
        for name in filenames:
            entry = base / name
            st = entry.lstat()
            assert stat.S_ISREG(st.st_mode), entry
            tree[entry.relative_to(root).as_posix()] = (stat.S_IMODE(st.st_mode), sha256(entry))
    return tree


def expected_tree(runtime, helper, app):
    tree = {"emoon": (0o700, sha256(runtime)), "emoon-open-dialog": (0o700, sha256(helper))}

    def visit(source, name):
        st = source.lstat()
        if stat.S_ISDIR(st.st_mode):
            tree[name] = (0o700, None)
            for child in sorted(source.iterdir()):
                visit(child, name + "/" + child.name)
        else:
            assert stat.S_ISREG(st.st_mode), source
            mode = 0o700 if st.st_mode & 0o111 else 0o600
            tree[name] = (mode, sha256(source))

    visit(app, "app")
    return tree


def parse_payload(data):
    import struct
    import zlib
    assert data[:8] == b"EMOONPK2", data[:8]
    version, flags, raw_size, block_count = struct.unpack_from("<IIQQ", data, 8)
    assert version == 2 and flags == 0
    offset = 32
    raw = bytearray()
    for _ in range(block_count):
        compressed_size, block_size = struct.unpack_from("<II", data, offset)
        offset += 8
        assert 0 < block_size <= 8 << 20
        compressed = data[offset:offset + compressed_size]
        offset += compressed_size
        block = zlib.decompress(compressed)
        assert len(block) == block_size
        raw += block
    assert offset == len(data), (offset, len(data))
    assert len(raw) == raw_size, (len(raw), raw_size)
    return bytes(raw)


def read_info(path):
    info = {}
    for line in path.read_text().splitlines():
        key, value = line.split("=", 1)
        info[key] = value
    return info


def only_sentinel(tmpdir):
    return sorted(entry.name for entry in tmpdir.iterdir()) == ["sentinel.txt"]


def main():
    if sys.platform != "darwin" or os.uname().machine != "arm64":
        sys.exit("test_pack.py must run on macOS arm64")

    with tempfile.TemporaryDirectory(prefix="emoon-pack-test.") as temporary:
        work = Path(temporary)
        runtime = work / "stub" / "emoon"
        helper = work / "stub" / "emoon-open-dialog"
        runtime.parent.mkdir(parents=True)
        for binary, source in ((runtime, RUNTIME_C), (helper, HELPER_C)):
            source_path = work / (binary.name + ".c")
            source_path.write_text(source)
            compile_result = run([
                "xcrun", "clang", "-arch", "arm64", "-O2", str(source_path), "-o", str(binary)
            ])
            assert compile_result.returncode == 0, compile_result.stderr

        app = work / "fixture" / "app"
        write_file(app / "package.json", b'{"name":"pack-test"}\n')
        write_file(app / "lib" / "main.js", b"console.log('fixture')\n")
        write_file(app / "bin" / "tool", b"#!/bin/sh\necho tool\n", 0o755)
        write_file(app / "bin" / "data.txt", b"not executable\n", 0o644)
        write_file(app / "empty.txt", b"")
        (app / "empty-dir").mkdir(parents=True)
        (app / "lib" / "nested" / "deep").mkdir(parents=True)
        write_file(app / "space name" / "unicode-ü.txt", "unicode\n".encode())
        write_file(app / "dup" / "first.txt", b"duplicate content\n" * 1000, 0o644)
        write_file(app / "dup" / "second.txt", b"duplicate content\n" * 1000, 0o755)
        large = os.urandom(9 * 1024 * 1024 + 777)
        write_file(app / "assets" / "large.bin", large)
        write_file(app / "assets" / "zed.txt", b"after the block boundary\n")

        pack_tmp = work / "packtmp"
        pack_tmp.mkdir()
        packed = work / "packed" / "emoon-packed"
        env = dict(os.environ)
        env["EMOON_PACK_TMPDIR"] = str(pack_tmp)
        result = run(["bash", str(PACK), str(runtime), str(app), str(packed)], env=env)
        assert result.returncode == 0, result.stderr
        assert packed.is_file() and os.access(packed, os.X_OK)
        assert run(["codesign", "--verify", "--strict", str(packed)]).returncode == 0
        assert run(["lipo", str(packed), "-verify_arch", "arm64"]).returncode == 0

        # Payload structure: header, in-order blocks, and complete record stream.
        payload_data = work / "payload.bin"
        result = run(["python3", str(PAYLOAD), str(runtime), str(app), str(payload_data)])
        assert result.returncode == 0, result.stderr
        raw = parse_payload(payload_data.read_bytes())
        assert raw.endswith(b"\0") and raw.count(b"\0") >= 1
        assert b"assets/large.bin" in raw
        assert large[:64] in raw

        expected = expected_tree(runtime, helper, app)

        base_env = {k: v for k, v in os.environ.items()
                    if k not in ("ELECTRON_RUN_AS_NODE", "EMOON_PACKAGED_APP_DIR")}
        launch_tmp = work / "launchtmp"
        launch_tmp.mkdir()
        sentinel = launch_tmp / "sentinel.txt"
        sentinel.write_text("keep me")

        # Launch the real app mode; the stub runtime pauses so the extracted
        # temp tree can be verified before the launcher removes it.
        ready = work / "ready.txt"
        go = work / "go.txt"
        launch_env = dict(base_env)
        launch_env.update({
            "EMOON_PACK_TMPDIR": str(launch_tmp),
            "PACK_TEST_READY": str(ready),
            "PACK_TEST_GO": str(go),
        })
        proc = subprocess.Popen(
            [str(packed), "--flag", "value with space", "--last"],
            env=launch_env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        deadline = time.time() + 60
        while not ready.exists():
            if proc.poll() is not None:
                out, err = proc.communicate()
                raise AssertionError(f"packed binary exited early: {proc.returncode} {out} {err}")
            if time.time() > deadline:
                proc.kill()
                raise AssertionError("timed out waiting for extracted runtime")
            time.sleep(0.02)
        entries = sorted(entry.name for entry in launch_tmp.iterdir())
        dirs = [name for name in entries if name.startswith("emoon.")]
        assert entries == sorted(["sentinel.txt"] + dirs) and len(dirs) == 1, entries
        extracted = launch_tmp / dirs[0]
        assert scan_tree(extracted) == expected, "extracted tree differs from fixture"
        info = read_info(ready)
        app_dir = extracted / "app"
        assert info["packaged_app_dir"] == str(app_dir), info
        argv = [info[f"argv{i}"] for i in range(len(info) - 1)]
        assert argv[0] == str(extracted / "emoon"), argv
        assert argv[1:3] == ["--app-dir", str(app_dir)], argv
        assert argv[3:] == ["--flag", "value with space", "--last"], argv
        go.write_text("go")
        out, err = proc.communicate(timeout=60)
        assert proc.returncode == 0, (proc.returncode, out, err)
        assert only_sentinel(launch_tmp), sorted(p.name for p in launch_tmp.iterdir())

        # Child exit code propagation and cleanup on a normal exit.
        shown = work / "shown.txt"
        exit_env = dict(base_env)
        exit_env.update({
            "EMOON_PACK_TMPDIR": str(launch_tmp),
            "PACK_TEST_READY": str(shown),
            "PACK_TEST_EXIT": "42",
        })
        result = run([str(packed)], env=exit_env)
        assert result.returncode == 42, (result.returncode, result.stderr)
        assert only_sentinel(launch_tmp)

        # Node mode: no --app-dir injection and no EMOON_PACKAGED_APP_DIR.
        node_ready = work / "node-ready.txt"
        node_env = dict(base_env)
        node_env.update({
            "EMOON_PACK_TMPDIR": str(launch_tmp),
            "PACK_TEST_READY": str(node_ready),
            "ELECTRON_RUN_AS_NODE": "1",
        })
        result = run([str(packed), "--echo", "hi"], env=node_env)
        assert result.returncode == 0, result.stderr
        node_info = read_info(node_ready)
        assert node_info["packaged_app_dir"] == "", node_info
        node_argv = [node_info[f"argv{i}"] for i in range(len(node_info) - 1)]
        assert len(node_argv) == 3 and Path(node_argv[0]).name == "emoon", node_argv
        assert node_argv[1:] == ["--echo", "hi"], node_argv
        assert only_sentinel(launch_tmp)

        # Corrupt payloads must fail cleanly and still remove only their own dir.
        good = bytearray(payload_data.read_bytes())
        corruptions = {
            "magic": lambda data: data.__setitem__(0, data[0] ^ 1),
            "block": lambda data: data.__setitem__(32 + 8 + 16, data[32 + 8 + 16] ^ 0xFF),
            "truncated": lambda data: data.__delitem__(slice(len(data) - 4, None)),
        }
        for name, corrupt in corruptions.items():
            broken = bytearray(good)
            corrupt(broken)
            broken_path = work / f"broken-{name}.bin"
            broken_path.write_bytes(broken)
            broken_bin = work / f"broken-{name}"
            result = run([
                "xcrun", "clang", "-arch", "arm64", "-Os", "-Wall", str(LAUNCHER),
                f"-Wl,-sectcreate,__DATA_CONST,__emoon,{broken_path}", "-lz",
                "-o", str(broken_bin),
            ])
            assert result.returncode == 0, result.stderr
            bad_env = dict(base_env)
            bad_env["EMOON_PACK_TMPDIR"] = str(launch_tmp)
            result = run([str(broken_bin)], env=bad_env)
            assert result.returncode != 0, f"{name}: corrupt payload unexpectedly succeeded"
            assert "Cannot extract emoon payload" in result.stderr, result.stderr
            assert only_sentinel(launch_tmp), f"{name}: temp dir not cleaned up"

        # A relative EMOON_PACK_TMPDIR must still remove its own dir on failure.
        rel_tmp = work / "reltmp"
        rel_tmp.mkdir()
        (rel_tmp / "sentinel.txt").write_text("keep me")
        rel_env = dict(base_env)
        rel_env["EMOON_PACK_TMPDIR"] = "reltmp"
        result = run([str(work / "broken-block")], env=rel_env, cwd=work)
        assert result.returncode != 0
        assert "Cannot extract emoon payload" in result.stderr, result.stderr
        assert sorted(entry.name for entry in rel_tmp.iterdir()) == ["sentinel.txt"], \
            sorted(entry.name for entry in rel_tmp.iterdir())

        # Persistent extraction cache: without EMOON_PACK_TMPDIR the launcher
        # extracts once into EMOON_PACK_CACHE_DIR and reuses the validated tree.
        cache_dir = work / "persistent-cache"
        cache_home = work / "cache-home"
        cache_home.mkdir()
        cache_ready = work / "cache-ready.txt"
        cache_env = dict(base_env)
        cache_env.update({
            "HOME": str(cache_home),
            "EMOON_PACK_CACHE_DIR": str(cache_dir),
            "PACK_TEST_READY": str(cache_ready),
        })
        result = run([str(packed), "--cache-first"], env=cache_env)
        assert result.returncode == 0, result.stderr
        first = read_info(cache_ready)
        first_app = Path(first["packaged_app_dir"])
        first_dir = first_app.parent
        assert first_dir.parent == cache_dir, first_dir
        marker = first_dir / ".emoon-pack-cache"
        assert marker.is_file() and stat.S_IMODE(marker.stat().st_mode) == 0o600
        cached_tree = scan_tree(first_dir)
        assert cached_tree.pop(".emoon-pack-cache")[0] == 0o600
        assert cached_tree == expected, "persistent cache tree differs from fixture"
        assert not [p for p in cache_dir.iterdir() if p.name.startswith(".tmp-")], list(cache_dir.iterdir())
        marker_mtime = marker.stat().st_mtime_ns
        cache_ready2 = work / "cache-ready2.txt"
        cache_env["PACK_TEST_READY"] = str(cache_ready2)
        result = run([str(packed), "--cache-second"], env=cache_env)
        assert result.returncode == 0, result.stderr
        second = read_info(cache_ready2)
        assert second["packaged_app_dir"] == first["packaged_app_dir"], (first, second)
        assert marker.stat().st_mtime_ns == marker_mtime, "cache was rewritten on reuse"
        argv = [second[f"argv{i}"] for i in range(len(second) - 1)]
        assert argv[0] == str(first_dir / "emoon") and argv[1:3] == ["--app-dir", str(first_app)], argv
        assert argv[3:] == ["--cache-second"], argv
        assert first_dir.is_dir(), "persistent cache was removed after exit"

        # Links and special files are still rejected at pack time.
        link_app = work / "link-app"
        link_app.mkdir()
        write_file(link_app / "real.txt", b"real\n")
        (link_app / "link.txt").symlink_to("real.txt")
        link_data = work / "link-payload.bin"
        result = run(["python3", str(PAYLOAD), str(runtime), str(link_app), str(link_data)])
        assert result.returncode != 0, "symlink was not rejected"
        assert "unsupported link or special file" in result.stderr, result.stderr

    print("macos pack compressed payload tests: OK")


if __name__ == "__main__":
    main()
