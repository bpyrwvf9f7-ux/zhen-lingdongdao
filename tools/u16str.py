import sys

def u16_strings(data, minlen=2):
    out = []
    i, n = 0, len(data)
    cur = []
    while i + 1 < n:
        try:
            ch = data[i:i+2].decode('utf-16-le')
        except UnicodeDecodeError:
            i += 2
            if len(cur) >= minlen:
                out.append(''.join(cur))
            cur = []
            continue
        o = ord(ch)
        if o == 9 or 32 <= o < 127 or 0x4E00 <= o <= 0x9FFF or 0x3000 <= o <= 0x303F or 0xFF00 <= o <= 0xFFEF or o in (0x2018,0x2019,0x201C,0x201D,0x2026,0x2014,0xB7):
            cur.append(ch)
            i += 2
        else:
            if len(cur) >= minlen:
                out.append(''.join(cur))
            cur = []
            i += 2
    if len(cur) >= minlen:
        out.append(''.join(cur))
    return out

if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    path = sys.argv[1]
    keys = sys.argv[2:]
    data = open(path, 'rb').read()
    seen = set()
    for s in u16_strings(data):
        if any(k in s for k in keys) and s not in seen:
            seen.add(s)
            print(s)
