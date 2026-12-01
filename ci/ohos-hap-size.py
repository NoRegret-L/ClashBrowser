#!/usr/bin/env python3
"""Compare compressed and uncompressed HAP entries; no arbitrary size target."""
import hashlib, json, sys, zipfile
from pathlib import Path
def inspect(path):
    with zipfile.ZipFile(path) as z:
        if z.testzip() is not None: raise ValueError("Corrupt HAP")
        entries=[{"path":i.filename,"bytes":i.file_size,"compressed_bytes":i.compress_size} for i in z.infolist() if not i.is_dir()]
        return {"file":Path(path).name,"size":Path(path).stat().st_size,"entries":sorted(entries,key=lambda e:e["compressed_bytes"],reverse=True)}
old,new=map(inspect,sys.argv[1:3])
for data in [old,new]:
    print(data["file"],data["size"])
    for e in data["entries"][:15]: print(e["compressed_bytes"],e["bytes"],e["path"])
if not any(e["path"].endswith("/libclash.so") for e in new["entries"]): raise ValueError("Missing Mihomo")
if not any(e["path"].endswith("/libapp.so") for e in new["entries"]): raise ValueError("Missing Release AOT library")
result={"debug":old,"release":new,"bytes_saved":old["size"]-new["size"],"reduction_ratio":1-new["size"]/old["size"]}
if len(sys.argv)>4:
    with zipfile.ZipFile(sys.argv[2]) as z:
        libs=[i for i in z.infolist() if i.filename.startswith("libs/") and i.filename.endswith(".so")]
        expected={"libclash.so","libflutter.so","libapp.so"}
        if {Path(i.filename).name for i in libs}!=expected or len(libs)!=3:
            raise ValueError("Unexpected native library set")
        if any(i.compress_type!=zipfile.ZIP_DEFLATED or i.compress_size>=i.file_size for i in libs):
            raise ValueError("Official packer did not compress every expected library")
        def digest(stream):
            return hashlib.file_digest(stream,"sha256").hexdigest()
        core=next(i for i in libs if i.filename.endswith("/libclash.so"))
        with z.open(core) as actual, open(sys.argv[4],"rb") as source:
            if digest(actual)!=digest(source): raise ValueError("Native core bytes changed")
        with zipfile.ZipFile(sys.argv[1]) as baseline:
            for i in z.infolist():
                if i.filename.endswith(".mrs"):
                    if baseline.read(i.filename)!=z.read(i.filename):raise ValueError("Rule bytes changed")
        result["native_libraries"]=[{"path":i.filename,"bytes":i.file_size,"compressed_bytes":i.compress_size,"compression_type":i.compress_type} for i in libs]
        result["previous_release_bytes"]=91072645
        result["previous_release_bytes_saved"]=91072645-new["size"]
        result["previous_release_reduction_ratio"]=1-new["size"]/91072645
        if new["size"]>=91072645:raise ValueError("Compression did not reduce previous release HAP")
        print("Native library compression verified; unchanged core and rule bytes")
        print("Previous Release reduction:",result["previous_release_bytes_saved"],result["previous_release_reduction_ratio"])
Path(sys.argv[3]).write_text(json.dumps(result,indent=2)+"\n")
print("HAP size reduction:",result["bytes_saved"],result["reduction_ratio"])
