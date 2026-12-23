import sys, zlib, struct
data = open(sys.argv[1], "rb").read()
# parse P6 header (whitespace/comments tolerant)
parts, i = [], 0
while len(parts) < 4:
    while data[i:i+1].isspace(): i += 1
    if data[i:i+1] == b'#':
        while data[i:i+1] != b'\n': i += 1
        continue
    j = i
    while not data[j:j+1].isspace(): j += 1
    parts.append(data[i:j].decode()); i = j
i += 1
assert parts[0] == "P6", parts
w, h, mx = int(parts[1]), int(parts[2]), int(parts[3])
pix = data[i:]
print(f"{w}x{h} maxval={mx} pixels={len(pix)//3}")
nonblack = sum(1 for k in range(0, len(pix) - 2, 3) if pix[k] or pix[k+1] or pix[k+2])
print(f"nonblack={nonblack} ({100.0*nonblack/(w*h):.2f}%)")
def chunk(typ, payload):
    c = struct.pack(">I", len(payload)) + typ + payload
    return c + struct.pack(">I", zlib.crc32(typ + payload) & 0xffffffff)
raw = b"".join(b"\x00" + pix[y*w*3:(y+1)*w*3] for y in range(h))
png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
open(sys.argv[2], "wb").write(png)
print("wrote", sys.argv[2], len(png))
