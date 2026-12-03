import sys, os, io, tarfile, struct

def read_ar(path):
    d = open(path, 'rb').read()
    assert d[:8] == b'!<arch>\n', d[:8]
    p = 8
    out = {}
    while p + 60 <= len(d):
        hdr = d[p:p+60]
        name = hdr[:16].decode('latin-1').strip()
        size = int(hdr[48:58].decode('latin-1').strip() or 0)
        p += 60
        body = d[p:p+size]
        p += size + (size & 1)
        if name.endswith('/'):
            name = name[:-1]
        out[name] = body
    return out

def extract(blob, dest):
    if blob[:6] == b'\xfd7zXZ\x00':
        import lzma
        data = lzma.decompress(blob)
        tf = tarfile.open(fileobj=io.BytesIO(data))
    elif blob[:2] == b'\x1f\x8b':
        tf = tarfile.open(fileobj=io.BytesIO(blob), mode='r:gz')
    else:
        tf = tarfile.open(fileobj=io.BytesIO(blob))
    members = []
    for m in tf.getmembers():
        members.append((m.name, m.size, m.isfile()))
        if m.isfile():
            fp = os.path.join(dest, m.name.replace('/', os.sep))
            os.makedirs(os.path.dirname(fp), exist_ok=True)
            with open(fp, 'wb') as f:
                f.write(tf.extractfile(m).read())
    return members

if __name__ == '__main__':
    deb, dest = sys.argv[1], sys.argv[2]
    ar = read_ar(deb)
    print('ar members:', list(ar.keys()))
    for name in ar:
        if name.startswith('data.tar') or name.startswith('control.tar'):
            sub = os.path.join(dest, name.replace('.tar', '').replace('.gz','').replace('.xz','').replace('.lzma',''))
            os.makedirs(sub, exist_ok=True)
            mem = extract(ar[name], sub)
            print(f'\n--- {name} -> {sub} ({len(mem)} entries) ---')
            for n, s, isf in mem:
                print(f'  {"f" if isf else "d"} {n}\t{s}')
