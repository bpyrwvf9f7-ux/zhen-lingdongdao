import sys, re, io

def strings(path, minlen=4):
    data = open(path, 'rb').read()
    out = []
    cur = bytearray()
    for b in data:
        if 32 <= b < 127 or b == 9:
            cur.append(b)
        else:
            if len(cur) >= minlen:
                out.append(cur.decode('latin-1'))
            cur = bytearray()
    if len(cur) >= minlen:
        out.append(cur.decode('latin-1'))
    return out

if __name__ == '__main__':
    path = sys.argv[1]
    pats = [re.compile(p, re.I) for p in sys.argv[2:]] or [re.compile('.')]
    ss = strings(path)
    seen = set()
    for s in ss:
        if any(p.search(s) for p in pats):
            if s in seen:
                continue
            seen.add(s)
            sys.stdout.buffer.write((s + '\n').encode('utf-8', 'replace'))
