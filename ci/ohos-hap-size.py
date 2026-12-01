#!/usr/bin/env python3
"""Compare compressed and uncompressed HAP entries; no arbitrary size target."""
import json, sys, zipfile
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
Path(sys.argv[3]).write_text(json.dumps(result,indent=2)+"\n")
print("HAP size reduction:",result["bytes_saved"],result["reduction_ratio"])
