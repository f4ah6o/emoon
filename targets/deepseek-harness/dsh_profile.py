"""Derive a Desktop delivery profile before nodecute resolves flags and patches."""
import json
import sys
import tomllib
from pathlib import Path


def desktop_profile(directory, name):
    if name not in ("cute-emoon", "cute-moonbit-libnode"):
        raise ValueError(f"Unsupported DSH base profile: {name}")
    base = tomllib.loads((Path(directory) / f"{name}.toml").read_text())
    base["profile"]["name"] = name + "-dsh"
    # Session persistence compresses JSONL before the first provider request.
    # The packer's native zstd library cannot provide Node's zlib bindings.
    caps = base["capabilities"]
    caps["exclude"] = [cap for cap in caps["exclude"] if cap != "zstd"]
    if "zstd" not in caps["include"]:
        caps["include"].append("zstd")
    for section, options in base.items():
        print(f"[{section}]")
        for key, value in options.items():
            print(f"{key} = {json.dumps(value)}")


if __name__ == "__main__":
    desktop_profile(*sys.argv[1:])
