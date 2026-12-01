#!/usr/bin/env python3
"""Reuse only verified unchanged frozen native SDK and rule inputs."""
import hashlib,json,os,subprocess,sys,zipfile
from pathlib import Path
repo=os.environ["GITHUB_REPOSITORY"]
if repo!="NoRegret-L/ClashBrowser":raise SystemExit("Wrong repository")
sha="105d3683545c55e651201e0d3d52dbb934ba6ce0"
subprocess.run(["git","diff","--exit-code",sha,"HEAD","--","core","ci/install-loopback.sh","ci/sdk-cache-key.py","ci/seed-sdk.py",".github/workflows/core.yml","rules","ci/build-rules.py"],check=True)
inputs={
15443962056:("mihomo-harmonyos-sdk-experimental","a885689575ff31be773b98cecb36f193f24d5d36800905911523d13409fdc613","sdk-input"),
15443672522:("clashbrowser-builtin-rules","87785232d4735b47dfdf4f8f9fd8deddacc394746842157e352eb0a407c762bd","rule-input"),
15444586057:("clashbrowser-native-probe-harmonyos","660b6d5510bf33fd4b4e64c4ffd75207d7186099521df6a18109fd00844a0322","baseline-input"),
}
def digest(p):
    with p.open("rb") as f:return hashlib.file_digest(f,"sha256").hexdigest()
for aid,(name,expected,dest) in inputs.items():
    meta=json.loads(subprocess.check_output(["gh","api",f"repos/{repo}/actions/artifacts/{aid}"]))
    if meta["name"]!=name or meta["expired"] or meta["digest"]!="sha256:"+expected or meta["workflow_run"]["id"]!=46556719280 or meta["workflow_run"]["head_sha"]!=sha:raise SystemExit("Frozen input identity mismatch")
    cache_dir=Path(os.environ["RUNNER_TEMP"])/"ohos-frozen-cache"
    cache_dir.mkdir(parents=True,exist_ok=True)
    p=cache_dir/(name+".zip")
    # Archives are immutable and pinned by artifact ID plus SHA-256.
    # Revalidate every cache hit; discard partial/corrupt data and redownload.
    if p.exists() and digest(p)!=expected:p.unlink()
    if not p.exists():
        with p.open("wb") as f:subprocess.run(["gh","api",f"repos/{repo}/actions/artifacts/{aid}/zip"],stdout=f,check=True)
    if digest(p)!=expected:
        p.unlink(missing_ok=True)
        raise SystemExit("Frozen input checksum mismatch")
    with zipfile.ZipFile(p) as z:
        if z.testzip() is not None:raise SystemExit("Corrupt input")
        for m in z.infolist():
            path=Path(m.filename)
            if path.is_absolute() or ".." in path.parts or "\\" in m.filename:raise SystemExit("Unsafe archive path")
            if dest=="baseline-input" and m.filename!="entry-default-unsigned.hap":continue
            z.extract(m,dest)
