#!/usr/bin/env python3
"""hsb_restore_folder.py -- rebuild a backed-up phone folder (HoT Sync phase 2b) from a download of its Nextcloud folder.
Usage: hsb_restore_folder.py "<RECOVERY-CODE>" <downloaded .../folders/<id> dir> <out dir> [--include-deleted]
Reads manifest.json.hsb, decrypts every file to its original path. Needs: pip install cryptography."""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hsb_decrypt import decrypt, key_from_code

def main():
    if len(sys.argv) < 4: raise SystemExit(__doc__)
    key, src, out = key_from_code(sys.argv[1]), sys.argv[2], sys.argv[3]
    deleted = "--include-deleted" in sys.argv
    man = json.loads(decrypt(key, open(os.path.join(src, "manifest.json.hsb"), "rb").read()))
    if man.get("format") != "hotsync-folder-1": raise SystemExit("not a HoT Sync folder manifest")
    n = skipped = 0
    for rel, m in sorted(man["files"].items()):
        if m.get("deleted") and not deleted: skipped += 1; continue
        if rel.startswith("/") or ".." in rel.split("/"): raise SystemExit(f"unsafe path in manifest: {rel}")
        data = decrypt(key, open(os.path.join(src, m["n"][:2], m["n"] + ".hsb"), "rb").read())
        if len(data) != m["size"]: raise SystemExit(f"{rel}: size {len(data)} != manifest {m['size']}")
        dst = os.path.join(out, rel); os.makedirs(os.path.dirname(dst) or out, exist_ok=True)
        open(dst, "wb").write(data); os.utime(dst, (m["mtime"] / 1000, m["mtime"] / 1000)); n += 1
    print(f"restored {n} files of {man.get('label')} ({man.get('path')}) to {out}" + (f"; {skipped} deleted on the phone left out" if skipped else ""))

if __name__ == "__main__": main()
