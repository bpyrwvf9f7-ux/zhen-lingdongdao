import sys, re

def iter_utf8_strings(data, minlen=2):
    i, n = 0, len(data)
    cur = bytearray()
    while i < n:
        b = data[i]
        if 32 <= b < 127:
            cur.append(b); i += 1; continue
        if b == 9:
            cur.append(b); i += 1; continue
        # try utf-8 multibyte
        ln = 0
        if 0xC2 <= b <= 0xDF: ln = 2
        elif 0xE0 <= b <= 0xEF: ln = 3
        elif 0xF0 <= b <= 0xF4: ln = 4
        if ln and i + ln <= n:
            chunk = data[i:i+ln]
            try:
                ch = chunk.decode('utf-8')
                cur += chunk; i += ln; continue
            except UnicodeDecodeError:
                pass
        if len(cur) >= minlen:
            try:
                yield cur.decode('utf-8')
            except UnicodeDecodeError:
                pass
        cur = bytearray()
        i += 1
    if len(cur) >= minlen:
        try:
            yield cur.decode('utf-8')
        except UnicodeDecodeError:
            pass

if __name__ == '__main__':
    path = sys.argv[1]
    pats = [re.compile(p, re.I) for p in sys.argv[2:]] or [re.compile('.')]
    data = open(path, 'rb').read()
    seen = set()
    out = []
    for s in iter_utf8_strings(data):
        if any(p.search(s) for p in pats) and s not in seen:
            seen.add(s)
            out.append(s)
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    print('\n'.join(out))
