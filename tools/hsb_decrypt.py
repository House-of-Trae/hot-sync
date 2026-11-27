#!/usr/bin/env python3
"""hsb_decrypt.py -- decrypt a HoT Sync backup file (HSB1) with the recovery code. Needs: pip install cryptography.
Usage: hsb_decrypt.py "<RECOVERY-CODE>" <file.hsb> [out]      (out defaults to the name without .hsb)
Format: see lib/hsb.dart. Any tampering, reordering or truncation makes it fail instead of returning partial data."""
import re, struct, sys
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
def b32(bs):
    out, buf, bits = [], 0, 0
    for x in bs:
        buf, bits = (buf << 8) | x, bits + 8
        while bits >= 5: out.append(ALPHA[(buf >> (bits - 5)) & 31]); bits -= 5
    if bits: out.append(ALPHA[(buf << (5 - bits)) & 31])
    return "".join(out)
def check(key):
    a = b = 0
    for x in key: a = (a + x) % 255; b = (b + a) % 255
    return bytes([b, a, (a ^ b) & 0xff])
def key_from_code(code):
    s = re.sub(r"[^A-Z2-7]", "", code.upper())
    if len(s) != 56: raise SystemExit("recovery code must have 56 letters/digits")
    buf = bits = 0; out = bytearray()
    for ch in s[:52]:
        buf, bits = (buf << 5) | ALPHA.index(ch), bits + 5
        if bits >= 8: out.append((buf >> (bits - 8)) & 0xff); bits -= 8
    key = bytes(out[:32])
    if b32(check(key))[:4] != s[52:]: raise SystemExit("recovery code checksum does not match -- check for a typo")
    return key
def decrypt(key, data):
    if data[:4] != b"HSB1" or data[4] != 1: raise SystemExit("not an HSB1 file")
    cs = struct.unpack(">I", data[5:9])[0]; base = data[9:21]; pos, i, out = 21, 0, bytearray()
    aes = AESGCM(key)
    while pos < len(data):
        end = min(pos + cs + 16, len(data)); last = end == len(data)
        nonce = base[:8] + bytes(a ^ b for a, b in zip(base[8:], struct.pack(">I", i)))
        out += aes.decrypt(nonce, data[pos:end], struct.pack(">I", i) + bytes([1 if last else 0]))
        pos, i = end, i + 1
    return bytes(out)
if __name__ == "__main__":
    if len(sys.argv) < 3: raise SystemExit(__doc__)
    src = sys.argv[2]; dst = sys.argv[3] if len(sys.argv) > 3 else re.sub(r"\.hsb$", "", src)
    open(dst, "wb").write(decrypt(key_from_code(sys.argv[1]), open(src, "rb").read()))
    print(f"decrypted -> {dst}")
