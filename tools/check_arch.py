#!/usr/bin/env python3
"""检查编译产物里的 Mach-O 是否为真 arm64e（含 PAC/AUTH），不依赖 dpkg-deb。

用法：
    python3 tools/check_arch.py .theos/obj
"""
import os
import struct
import sys

MH_MAGIC_64 = 0xfeedfacf
FAT_MAGIC = 0xcafebabe
CPU_TYPE_ARM64 = 0x0100000c
CPU_SUBTYPE_ARM64E = 2


def inspect(path):
    try:
        with open(path, 'rb') as f:
            head = f.read(32)
            if len(head) < 32:
                return None
            magic = struct.unpack('<I', head[:4])[0]
            if magic != MH_MAGIC_64:
                return None
            cpu, sub = struct.unpack('<ii', head[4:12])
            if cpu != CPU_TYPE_ARM64:
                return None
            f.seek(0)
            data = f.read()
    except OSError:
        return None
    pac = data.count(struct.pack('<I', 0xD503237F)) + data.count(struct.pack('<I', 0xD50323FF))
    auth = b'__AUTH' in data[:8192]
    return {'sub': sub, 'pac': pac, 'auth': auth, 'size': len(data)}


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else '.theos/obj'
    rows = []
    for dirpath, _dirs, files in os.walk(root):
        for name in files:
            p = os.path.join(dirpath, name)
            info = inspect(p)
            if info:
                rows.append((p, info))

    if not rows:
        print('没有找到 Mach-O（检查路径 %s）' % root)
        return 1

    real = 0
    for p, i in sorted(rows):
        tag = 'arm64e' if i['sub'] == CPU_SUBTYPE_ARM64E else 'arm64'
        state = 'OK' if (i['sub'] == CPU_SUBTYPE_ARM64E and (i['pac'] > 0 or i['auth'])) else 'SUSPECT'
        if state == 'OK':
            real += 1
        print('%-52s %-7s cpusub=%d pac=%d auth=%s  %s'
              % (os.path.relpath(p), tag, i['sub'], i['pac'], i['auth'], state))

    print('\n真 arm64e: %d / %d' % (real, len(rows)))
    return 0 if real == len(rows) else 1


if __name__ == '__main__':
    sys.exit(main())
