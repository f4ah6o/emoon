# Linux x86_64: restrict child reads and execution in addition to inherited sandbox.
import ctypes as c, os, sys, struct
if os.uname().machine != "x86_64" or not sys.platform.startswith("linux"):
    raise RuntimeError("requires Linux x86-64 Landlock")
lib = c.CDLL(None, use_errno=True)
def check(n):
    if n < 0: raise OSError(c.get_errno(), os.strerror(c.get_errno()))
    return n
xdg = sys.argv[1:2] == ["--xdg-user-dir"]
exe, profile, denied = sys.argv[2:] if xdg else sys.argv[1:]
if not os.path.isabs(exe) or os.path.abspath(profile) != profile:
    raise ValueError("absolute paths required")
if os.environ.get("PATH") != "/no-node":
    raise ValueError("expected isolated PATH")
read, execute = 4, 1  # permit directory traversal, restrict file contents
rules = check(lib.syscall(444, struct.pack("Q", read | execute), 8, 0))
def allow(path, rights):
    fd = os.open(path, os.O_PATH)
    check(lib.syscall(445, rules, 1, struct.pack("=Qi", rights, fd), 0))
    os.close(fd)
for path in ["/etc", "/dev", "/proc", "/sys", "/usr/share/X11", os.environ["XAUTHORITY"]]: allow(path, read)
for path in ["/lib/x86_64-linux-gnu", "/lib64", exe, profile, os.environ["XDG_CACHE_HOME"]]: allow(path, read | execute)
# Desktop resolves the system Documents directory with the OS shell helper.
if xdg:
    for path in ["/usr/bin/xdg-user-dir", "/bin/sh"]: allow(path, read | execute)
    os.environ["PATH"] = "/usr/bin"
check(lib.prctl(38, 1, 0, 0, 0))
check(lib.syscall(446, rules, 0))
os.close(rules)
for path in [denied, "/usr/bin/env", "/usr/bin/node"]:
    try: os.close(os.open(path, os.O_RDONLY))
    except PermissionError: continue
    except FileNotFoundError:
        if path == "/usr/bin/node": continue
        raise
    raise RuntimeError("unexpected file access")
os.execve(exe, [exe], os.environ)
