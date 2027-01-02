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
import signal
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
        fprintf(f, "pid=%d\n", (int)getpid());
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


def scan_tree(root, ignore_names=()):
    tree = {}
    ignored = set(ignore_names)
    for directory, dirnames, filenames in os.walk(root):
        base = Path(directory)
        for name in dirnames:
            if base == root and name in ignored:
                continue
            entry = base / name
            st = entry.lstat()
            assert stat.S_ISDIR(st.st_mode), entry
            tree[entry.relative_to(root).as_posix()] = (stat.S_IMODE(st.st_mode), None)
        for name in filenames:
            if base == root and name in ignored:
                continue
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


def parse_profile_lines(stderr_text):
    phases = {}
    for line in stderr_text.splitlines():
        if not line.startswith("EMOON_PACK_PROFILE "):
            continue
        fields = {}
        for token in line.split()[1:]:
            if "=" in token:
                k, v = token.split("=", 1)
                fields[k] = v
        if "phase" in fields:
            phases[fields["phase"]] = fields
    return phases


def launch_paused_and_verify(cmd, env, ready, go, verify_fn):
    """Run a packed binary that pauses until `go` exists, guaranteeing child/process-group reap on failure."""
    proc = subprocess.Popen(
        cmd,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        start_new_session=True,
    )
    try:
        deadline = time.time() + 60
        while not ready.exists():
            if proc.poll() is not None:
                out, err = proc.communicate()
                raise AssertionError(f"packed binary exited early: {proc.returncode} {out} {err}")
            if time.time() > deadline:
                raise AssertionError("timed out waiting for extracted runtime")
            time.sleep(0.02)
        verify_fn(proc)
        go.write_text("go")
        out, err = proc.communicate(timeout=60)
        return proc.returncode, out, err
    finally:
        if proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                proc.wait(timeout=5)
        if proc.stdout is not None:
            proc.stdout.close()
        if proc.stderr is not None:
            proc.stderr.close()


def main():
    if sys.platform != "darwin" or os.uname().machine != "arm64":
        sys.exit("test_pack.py must run on macOS arm64")

    with tempfile.TemporaryDirectory(prefix="emoon-pack-test.") as temporary:
        work = Path(temporary).resolve()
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
                    if k not in ("ELECTRON_RUN_AS_NODE", "EMOON_PACKAGED_APP_DIR",
                                 "EMOON_PACK_NO_CACHE", "EMOON_PACK_CACHE_DIR",
                                 "EMOON_PACK_PROFILE", "EMOON_STARTUP_PROFILE")}

        # 1. Cache-disabled mode (EMOON_PACK_NO_CACHE=1): per-launch fresh temp dir + cleanup.
        nocache_tmp = work / "nocachetmp"
        nocache_tmp.mkdir()
        (nocache_tmp / "sentinel.txt").write_text("keep me")
        ready = work / "ready-nocache.txt"
        go = work / "go-nocache.txt"
        nocache_env = dict(base_env)
        nocache_env.update({
            "EMOON_PACK_TMPDIR": str(nocache_tmp),
            "EMOON_PACK_NO_CACHE": "1",
            "EMOON_PACK_PROFILE": "1",
            "PACK_TEST_READY": str(ready),
            "PACK_TEST_GO": str(go),
        })

        def verify_nocache(_proc):
            entries = sorted(entry.name for entry in nocache_tmp.iterdir())
            dirs = [name for name in entries if name.startswith("emoon.")]
            assert entries == sorted(["sentinel.txt"] + dirs) and len(dirs) == 1, entries
            extracted = nocache_tmp / dirs[0]
            assert scan_tree(extracted) == expected, "extracted tree differs from fixture"
            info = read_info(ready)
            app_dir = extracted / "app"
            assert info["packaged_app_dir"] == str(app_dir), info
            argv_count = sum(1 for k in info if k.startswith("argv"))
            argv = [info[f"argv{i}"] for i in range(argv_count)]
            assert argv[0] == str(extracted / "emoon"), argv
            assert argv[1:3] == ["--app-dir", str(app_dir)], argv
            assert argv[3:] == ["--flag", "value with space", "--last"], argv

        rc, out, err = launch_paused_and_verify(
            [str(packed), "--flag", "value with space", "--last"],
            nocache_env, ready, go, verify_nocache,
        )
        assert rc == 0, (rc, out, err)
        assert only_sentinel(nocache_tmp), sorted(p.name for p in nocache_tmp.iterdir())
        prof = parse_profile_lines(err)
        assert prof["extract"]["cache"] == "disabled", prof
        assert prof["cleanup"]["removed"] == "1", prof

        # Negative control for try/finally child reap on assertion failure.
        reap_ready = work / "ready-reap.txt"
        reap_go = work / "go-reap.txt"
        reap_env = dict(base_env)
        reap_env.update({
            "EMOON_PACK_TMPDIR": str(nocache_tmp),
            "EMOON_PACK_NO_CACHE": "1",
            "PACK_TEST_READY": str(reap_ready),
            "PACK_TEST_GO": str(reap_go),
        })
        captured_proc = []
        captured_child_pid = []

        def fail_on_purpose(proc):
            captured_proc.append(proc)
            captured_child_pid.append(int(read_info(reap_ready)["pid"]))
            raise RuntimeError("simulated verification failure")

        try:
            launch_paused_and_verify([str(packed)], reap_env, reap_ready, reap_go, fail_on_purpose)
            raise AssertionError("expected simulated failure")
        except RuntimeError as exc:
            assert "simulated verification failure" in str(exc)
        assert len(captured_proc) == 1 and captured_proc[0].poll() is not None, \
            "child process was not reaped after failure"
        assert len(captured_child_pid) == 1
        reap_deadline = time.time() + 5
        while True:
            try:
                os.kill(captured_child_pid[0], 0)
            except ProcessLookupError:
                break
            if time.time() > reap_deadline:
                raise AssertionError(f"grandchild runtime pid {captured_child_pid[0]} survived failure cleanup")
            time.sleep(0.05)

        # 2. Persistent cache mode (default): Cold miss -> Warm hit inside isolated EMOON_PACK_TMPDIR.
        launch_tmp = work / "launchtmp"
        launch_tmp.mkdir()
        (launch_tmp / "sentinel.txt").write_text("keep me")
        cold_ready = work / "ready-cold.txt"
        cold_env = dict(base_env)
        cold_env.update({
            "EMOON_PACK_TMPDIR": str(launch_tmp),
            "EMOON_PACK_PROFILE": "1",
            "PACK_TEST_READY": str(cold_ready),
        })
        result = run([str(packed), "--flag", "value with space", "--last"], env=cold_env)
        assert result.returncode == 0, result.stderr
        cold_prof = parse_profile_lines(result.stderr)
        assert cold_prof["extract"]["cache"] == "miss", cold_prof
        assert int(cold_prof["extract"]["files"]) > 0, cold_prof
        assert cold_prof["cleanup"]["removed"] == "0", cold_prof
        entries = sorted(entry.name for entry in launch_tmp.iterdir())
        cache_dirs = [name for name in entries if name.startswith("emoon-cache-")]
        assert entries == sorted(["sentinel.txt"] + cache_dirs) and len(cache_dirs) == 1, entries
        cache_dir = launch_tmp / cache_dirs[0]
        assert (cache_dir / ".emoon-cache-ready").is_file()
        assert scan_tree(cache_dir, ignore_names=(".emoon-cache-ready",)) == expected
        cold_info = read_info(cold_ready)
        assert cold_info["packaged_app_dir"] == str(cache_dir / "app"), cold_info

        # Warm hit reuses the exact cache dir with zero extraction work and propagates exit code 42.
        warm_ready = work / "ready-warm.txt"
        warm_env = dict(base_env)
        warm_env.update({
            "EMOON_PACK_TMPDIR": str(launch_tmp),
            "EMOON_PACK_PROFILE": "1",
            "PACK_TEST_READY": str(warm_ready),
            "PACK_TEST_EXIT": "42",
        })
        result = run([str(packed)], env=warm_env)
        assert result.returncode == 42, (result.returncode, result.stderr)
        warm_prof = parse_profile_lines(result.stderr)
        assert warm_prof["extract"]["cache"] == "hit", warm_prof
        assert warm_prof["extract"]["files"] == "0", warm_prof
        assert warm_prof["cleanup"]["removed"] == "0", warm_prof
        assert read_info(warm_ready)["packaged_app_dir"] == str(cache_dir / "app")
        assert sorted(entry.name for entry in launch_tmp.iterdir()) == sorted(["sentinel.txt", cache_dir.name])

        # Node mode with warm cache: no --app-dir injection and no EMOON_PACKAGED_APP_DIR.
        node_ready = work / "node-ready.txt"
        node_env = dict(base_env)
        node_env.update({
            "EMOON_PACK_TMPDIR": str(launch_tmp),
            "EMOON_PACK_PROFILE": "1",
            "PACK_TEST_READY": str(node_ready),
            "ELECTRON_RUN_AS_NODE": "1",
        })
        result = run([str(packed), "--echo", "hi"], env=node_env)
        assert result.returncode == 0, result.stderr
        node_prof = parse_profile_lines(result.stderr)
        assert node_prof["extract"]["cache"] == "hit", node_prof
        node_info = read_info(node_ready)
        assert node_info["packaged_app_dir"] == "", node_info
        node_argv_count = sum(1 for k in node_info if k.startswith("argv"))
        node_argv = [node_info[f"argv{i}"] for i in range(node_argv_count)]
        assert len(node_argv) == 3 and Path(node_argv[0]) == cache_dir / "emoon", node_argv
        assert node_argv[1:] == ["--echo", "hi"], node_argv

        # 3. Parallel launch resilience: 4 concurrent cold launches converge cleanly on one cache dir.
        parallel_tmp = work / "paralleltmp"
        parallel_tmp.mkdir()
        (parallel_tmp / "sentinel.txt").write_text("keep me")
        procs = []
        ready_files = []
        try:
            for idx in range(4):
                rfile = work / f"parallel-ready-{idx}.txt"
                ready_files.append(rfile)
                penv = dict(base_env)
                penv.update({
                    "EMOON_PACK_TMPDIR": str(parallel_tmp),
                    "EMOON_PACK_PROFILE": "1",
                    "PACK_TEST_READY": str(rfile),
                })
                procs.append(subprocess.Popen(
                    [str(packed), f"--worker={idx}"],
                    env=penv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                ))
            for idx, p in enumerate(procs):
                pout, perr = p.communicate(timeout=60)
                assert p.returncode == 0, (idx, p.returncode, pout, perr)
        finally:
            for p in procs:
                if p.poll() is None:
                    p.kill()
                    p.wait(timeout=5)
                if p.stdout is not None:
                    p.stdout.close()
                if p.stderr is not None:
                    p.stderr.close()
        p_entries = sorted(entry.name for entry in parallel_tmp.iterdir())
        p_caches = [name for name in p_entries if name.startswith("emoon-cache-")]
        assert p_entries == sorted(["sentinel.txt"] + p_caches) and len(p_caches) == 1, p_entries
        p_cache_dir = parallel_tmp / p_caches[0]
        assert scan_tree(p_cache_dir, ignore_names=(".emoon-cache-ready",)) == expected
        for rfile in ready_files:
            assert read_info(rfile)["packaged_app_dir"] == str(p_cache_dir / "app")

        # 4. Negative controls: hash mismatch / interrupted marker / missing binary trigger safe re-extract.
        marker = cache_dir / ".emoon-cache-ready"
        marker.write_text("v1\nsha256=" + ("0" * 64) + "\nraw_size=1\nblock_count=1\n")
        stale_file = cache_dir / "stale-from-mismatch.txt"
        stale_file.write_text("must disappear")
        result = run([str(packed)], env=cold_env)
        assert result.returncode == 0, result.stderr
        assert parse_profile_lines(result.stderr)["extract"]["cache"] == "miss", result.stderr
        assert not stale_file.exists(), "stale file survived hash-mismatch re-extraction"
        assert scan_tree(cache_dir, ignore_names=(".emoon-cache-ready",)) == expected

        marker.unlink()
        partial_file = cache_dir / "partial-interrupted.txt"
        partial_file.write_text("incomplete")
        result = run([str(packed)], env=cold_env)
        assert result.returncode == 0, result.stderr
        assert parse_profile_lines(result.stderr)["extract"]["cache"] == "miss", result.stderr
        assert not partial_file.exists(), "partial file survived interrupted-cache recovery"
        assert scan_tree(cache_dir, ignore_names=(".emoon-cache-ready",)) == expected

        (cache_dir / "emoon").unlink()
        result = run([str(packed)], env=cold_env)
        assert result.returncode == 0, result.stderr
        assert parse_profile_lines(result.stderr)["extract"]["cache"] == "miss", result.stderr
        assert scan_tree(cache_dir, ignore_names=(".emoon-cache-ready",)) == expected

        # 5. Corrupt payloads must fail cleanly (never hitting valid cache) and leave no temp/lock artifacts.
        corrupt_tmp = work / "corrupttmp"
        corrupt_tmp.mkdir()
        (corrupt_tmp / "sentinel.txt").write_text("keep me")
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
            # Must fail even when pointed at launch_tmp which already holds a valid cache!
            bad_env = dict(base_env)
            bad_env["EMOON_PACK_TMPDIR"] = str(launch_tmp)
            result = run([str(broken_bin)], env=bad_env)
            assert result.returncode != 0, f"{name}: corrupt payload unexpectedly hit valid cache"
            assert "Cannot extract emoon payload" in result.stderr, result.stderr
            # Must leave zero stray files in a fresh tmpdir.
            bad_env["EMOON_PACK_TMPDIR"] = str(corrupt_tmp)
            result = run([str(broken_bin)], env=bad_env)
            assert result.returncode != 0, f"{name}: corrupt payload unexpectedly succeeded"
            assert "Cannot extract emoon payload" in result.stderr, result.stderr
            assert only_sentinel(corrupt_tmp), f"{name}: temp/lock artifacts not cleaned up"

        # A relative EMOON_PACK_TMPDIR must still remove its own staging/lock artifacts on failure.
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
