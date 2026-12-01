#!/usr/bin/env python3
"""Recover original iOS static Go build info and compare linked module sums."""
import gzip
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tarfile
import unittest
import zipfile

spec = importlib.util.spec_from_file_location("previous_audit", Path(__file__).with_name("audit-existing.py"))
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)
REPO = audit.REPO
MAGIC = b"\xff Go buildinf:"
START = bytes.fromhex("3077af0c9274080241e1c107e6d618e6")
END = bytes.fromhex("f932433186182072008242104116d8f2")
CPU = {0x100000c: "arm64", 0x1000007: "amd64"}

def fetch(root, filename, aid, name, sha, run, head):
    meta = json.loads(subprocess.check_output(["gh", "api", f"repos/{REPO}/actions/artifacts/{aid}"]))
    audit.require(meta["name"] == name and not meta["expired"] and meta["digest"] == "sha256:" + sha, "Artifact identity mismatch")
    audit.require(meta["workflow_run"]["id"] == run and meta["workflow_run"]["head_sha"] == head, "Artifact provenance mismatch")
    p = root / filename
    with p.open("wb") as f:
        subprocess.run(["gh", "api", f"repos/{REPO}/actions/artifacts/{aid}/zip"], stdout=f, check=True)
    audit.require(audit.digest(p) == sha, "Artifact digest mismatch")
    return p

def slices(data):
    audit.require(len(data) >= 8, "Short fat header")
    magic, count = struct.unpack_from(">II", data)
    audit.require(magic == 0xcafebabe and 1 <= count <= 2 and len(data) >= 8+20*count, "Unexpected fat format")
    result, ranges = {}, []
    for i in range(count):
        cpu, _, offset, size, _ = struct.unpack_from(">IIIII", data, 8+20*i)
        audit.require(cpu in CPU and CPU[cpu] not in result and offset >= 8+20*count and size > 0 and offset+size <= len(data), "Invalid fat slice")
        audit.require(all(offset+size <= lo or offset >= hi for lo,hi in ranges), "Overlapping slices")
        ranges.append((offset, offset+size))
        result[CPU[cpu]] = data[offset:offset+size]
    return result

def object_member(data):
    audit.require(data.startswith(b"!<arch>\n"), "Expected ar archive")
    pos, found = 8, []
    while pos < len(data):
        audit.require(pos+60 <= len(data), "Truncated ar header")
        header = data[pos:pos+60]
        audit.require(header[58:60] == b"\x60\n", "Invalid ar header")
        size = int(header[48:58])
        start = pos+60
        audit.require(size >= 0 and start+size <= len(data), "Truncated ar member")
        name = header[:16].decode("ascii").strip()
        skip = 0
        if name.startswith("#1/"):
            skip = int(name[3:])
            audit.require(0 <= skip <= size, "Invalid extended name")
            name = data[start:start+skip].rstrip(b"\0").decode("ascii")
        if name.rstrip("/") == "go.o":
            found.append(data[start+skip:start+size])
        pos = start+size+(size%2)
    audit.require(len(found)==1, "Expected unique go.o")
    return found[0]

def go_info(obj):
    audit.require(obj[:4] == b"\xcf\xfa\xed\xfe", "Expected 64-bit Mach-O object")
    pos = obj.find(MAGIC)
    audit.require(pos >= 0 and obj.find(MAGIC,pos+len(MAGIC)) < 0, "Missing or ambiguous Go header")
    audit.require(obj[pos+14:pos+16] == bytes([8,2]), "Unsupported build-info format")
    def string_at(p):
        n=0
        for shift in range(0,70,7):
            audit.require(p < len(obj), "Truncated length")
            v=obj[p]; p+=1
            n|=(v&127)<<shift
            if v<128:
                audit.require(n<=len(obj)-p, "Truncated string")
                return obj[p:p+n],p+n
        raise ValueError("Invalid uvarint")
    version,p=string_at(pos+32)
    mod,_=string_at(p)
    audit.require(mod.startswith(START) and mod.endswith(END), "Invalid module framing")
    return version.decode("ascii")+"\n"+mod[16:-16].decode("utf-8")

def dependencies(text):
    result=[]
    for line in text.splitlines():
        f=line.lstrip("\t").split("\t")
        if len(f)>=3 and f[0]=="dep":
            result.append({"module":f[1],"version":f[2],"sum":f[3] if len(f)>3 else ""})
        elif f[0]=="=>" and result:
            result[-1]["replacement"]=f[1:]
    audit.require(result, "No linked modules")
    return result

def main():
    audit.require(os.environ["GITHUB_REPOSITORY"]==REPO,"Wrong repository")
    root=Path(sys.argv[1]).resolve()
    root.mkdir(parents=True,exist_ok=False)
    report=root/"report"; report.mkdir()
    previous=fetch(root,"inventory.zip",15446386950,"alpha-dependency-license-inventory","2dd73bf8b36149222381979d5aa48977c5cd24d8e2646d23181512949c33dab2",46563176527,"80a0bdd60a82f6c0fd76e2966a9e3a8852f96242")
    ios=fetch(root,"ios-sdk.zip",15445250770,"mihomo-ios-sdk-experimental","05d24fba53ef5de2e2731a382cc56e873a75751177903e7ccebfc5fef6096192",46556719280,"105d3683545c55e651201e0d3d52dbb934ba6ce0")
    audit.download(root,"reconstructed",audit.ARCHIVES["reconstructed"])
    with zipfile.ZipFile(previous) as z:
        inventory=json.loads(z.read("license-inventory.json"))
        actual=[]
        for b in inventory["actual_linked_build_info"]:
            label=b["target"]; text=z.read(label+"-go-build-info.txt").decode()
            (report/(label+"-go-build-info.txt")).write_text(text)
            deps=dependencies(text)
            audit.require(len(deps)==len(b["dependencies"]), "ELF dependency count mismatch")
            actual.append({"target":label,"binary_sha256":b["binary_sha256"],"dependencies":deps})
        for notice in inventory["notices"]:
            if not notice["path"].endswith("/NOTICES.Z"):
                continue
            raw=z.read("notice-originals/"+notice["sha256"])
            audit.require(hashlib.sha256(raw).hexdigest()==notice["sha256"],"Notice digest mismatch")
            name=notice["source"].replace(":","-").replace("/","-")
            (report/(name+"-NOTICES.txt")).write_bytes(gzip.decompress(raw))
    with zipfile.ZipFile(ios) as z:
        archive=z.read("Clash.xcframework.zip")
        expected=z.read("SHA256SUMS").decode().splitlines()
        audit.require(any(line.split()==[hashlib.sha256(archive).hexdigest(),"Clash.xcframework.zip"] for line in expected),"SDK inner digest mismatch")
        with zipfile.ZipFile(io.BytesIO(archive)) as xc:
            for folder,kind,arches in [("ios-arm64","device",{"arm64"}),("ios-arm64_x86_64-simulator","simulator",{"arm64","amd64"})]:
                data=xc.read("Clash.xcframework/"+folder+"/Clash.framework/Versions/A/Clash")
                binaries=slices(data)
                audit.require(set(binaries)==arches,"Wrong iOS architectures")
                for arch,static in binaries.items():
                    label="ios-"+kind+"-"+arch
                    info=go_info(object_member(static))
                    audit.require("build\tGOARCH="+arch in info and "build\tGOOS=ios" in info and "-buildmode=c-archive" in info,"Wrong iOS build settings")
                    (report/(label+"-go-build-info.txt")).write_text(info)
                    actual.append({"target":label,"binary_sha256":hashlib.sha256(static).hexdigest(),"dependencies":dependencies(info)})
    hashes={}
    with tarfile.open(root/"reconstructed/source/go-module-downloads.tar.gz","r|*") as archive:
        for member in archive:
            if member.isfile() and member.name.endswith(".ziphash"):
                hashes[member.name.removesuffix(".ziphash")+".zip"]=archive.extractfile(member).read().decode().strip()
    modules={m["module"]:m for m in inventory["modules"]}
    for b in actual:
        for dep in b["dependencies"]:
            r=dep.get("replacement")
            if r and (len(r)<2 or not r[1].startswith("v")):
                dep["evidence"]="local-replacement-review"; continue
            name,version,checksum=(r+[None]*3)[:3] if r else (dep["module"],dep["version"],dep["sum"])
            module=modules.get(name+"@"+version)
            dep["evidence"]="sum-match" if module and checksum and hashes.get(module["archive"])==checksum else "unmatched-review"
    audit.require(len(actual)==7 and len({b["target"] for b in actual})==7,"Seven targets required")
    data={"status":"PUBLICATION_HOLD","actual_linked_targets":actual,"source":"Original SDK and ELF build metadata; versioned module sums compared to reconstructed ziphash records. Local replacement content and non-Go provenance require review."}
    (report/"linked-source-match.json").write_text(json.dumps(data,indent=2,sort_keys=True)+"\n")
    for b in actual:
        counts={}
        for dep in b["dependencies"]:
            counts[dep["evidence"]]=counts.get(dep["evidence"],0)+1
        print(b["target"],len(b["dependencies"]),json.dumps(counts,sort_keys=True))
    linked={d["module"] for b in actual for d in b["dependencies"]}
    audit.require("github.com/RyuaNerin/testingutil" not in linked,"Unexpected test helper linkage")
    print("testingutil absent from all seven linked graphs; source redistribution still requires scope review.")
    subprocess.run([sys.executable,"release/pub-sources.py",str(report/"pub"),"release/pub-build-versions.json"],check=True)
    for path in ["release/pub-build-versions.json","release/license-clarifications.json"]:
        (report/Path(path).name).write_bytes(Path(path).read_bytes())
    (report/"PUBLICATION-HOLD.txt").write_text("Audit only. Full corresponding source, local replacement provenance, build-time lockfiles/native dependencies, license review and device safety remain required.\n")
    files=sorted(p for p in report.rglob("*") if p.is_file())
    (report/"SHA256SUMS").write_text("".join(f"{audit.digest(p)}  {p.relative_to(report)}\n" for p in files))

class Tests(unittest.TestCase):
    def test_dependencies(self):
        got=dependencies("\tdep\tgithub.com/x/y\tv1.0.0\th1:abc\n\t=>\t../local\t(devel)\n")
        self.assertEqual(got[0]["replacement"],["../local","(devel)"])
    def test_bad_input(self):
        for fn in (slices,object_member,go_info):
            with self.assertRaises(ValueError):
                fn(b"invalid")
    def test_inline_frame(self):
        payload=b"dep\tx\tv1.0.0\n"; version=b"go1.26.11"; mod=START+payload+END
        hdr=MAGIC+bytes([8,2])+bytes(16)
        obj=b"\xcf\xfa\xed\xfe"+hdr+bytes([len(version)])+version+bytes([len(mod)])+mod
        self.assertEqual(go_info(obj),version.decode()+"\n"+payload.decode())
        with self.assertRaises(ValueError):
            go_info(obj[:-1])
if __name__=="__main__":
    if sys.argv[1:]==["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
    else:
        main()
