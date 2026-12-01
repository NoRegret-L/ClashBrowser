#!/usr/bin/env python3
"""Archive exact direct Pub package sources and their published checksums."""
import hashlib
import json
from pathlib import Path
import sys
import tarfile
import urllib.request
from urllib.parse import urlsplit

out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
packages = {("yaml", "3.1.3"), ("ffi", "2.1.4")}
if len(sys.argv) == 3:
    versions = json.loads(Path(sys.argv[2]).read_text())
    packages = {(p["name"], p["version"]) for target in versions["targets"].values()
                for p in target["packages"] if p["source"] == "hosted"}
for name, version in sorted(packages):
    with urllib.request.urlopen(f"https://pub.dev/api/packages/{name}/versions/{version}", timeout=60) as response:
        info = json.load(response)
    url = info["archive_url"]
    parts = urlsplit(url)
    if parts.scheme != "https" or parts.hostname not in {"pub.dev", "storage.googleapis.com"}:
        raise SystemExit("Unexpected Pub archive location")
    with urllib.request.urlopen(url, timeout=120) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != info["archive_sha256"]:
        raise SystemExit("Pub archive checksum mismatch")
    archive = out / f"{name}-{version}.tar.gz"
    archive.write_bytes(data)
    (out / f"{name}-{version}.json").write_text(json.dumps(info, indent=2, sort_keys=True)+"\n")
    with tarfile.open(archive) as tf:
        candidates = [m for m in tf.getmembers() if m.isfile() and m.name.lstrip("./") in {"LICENSE", "LICENSE.txt", "NOTICE"}]
        if not any("LICENSE" in m.name for m in candidates):
            raise SystemExit("Missing Pub license")
        for member in candidates:
            (out / f"{name}-{version}-{Path(member.name).name}").write_bytes(tf.extractfile(member).read())
