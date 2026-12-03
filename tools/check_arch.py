#!/usr/bin/env python3
"""校验最终产物里是否包含真 arm64e（cpusubtype 带 arm64e 位 + PAC/AUTH）。

只检查 stage 目录（.theos/_）里的最终文件，忽略 .o / dSYM / arm64 中间产物。
支持 thin 与 fat 两种 Mach-O。

用法：
    python3 tools/check_arch.py .theos/_
"""
import os
import struct
import sys

MH_MAGIC_64 = 0xfeedfacf
FAT_MAGIC = 0xcafebabe
FAT_MAGIC_64 = 0xcafebabf
CPU_TYPE_ARM64 = 0x0100000c
CPU_SUBTYPE_ARM64E = 2
SUBTYPE_MASK = 0x00FFFFFF          # 屏蔽 ptrauth ABI 标志位 0x80000000


def is_arm64e(sub):
    return (sub & SUBTYPE_MASK) == CPU_SUBTYPE_ARM64E


def arch_info(slice_data):
    ok = []
    pac = slice_data.count(struct.pack('<I', 0xD503237F)) + \
          slice_data.count(struct.pack('<I', 0xD50323FF))
    auth = b'__AUTH' in slice_data[:16384]
    return pac, auth


def inspect(path):
    try:
        with open(path, 'rb') as f:
            data = f.read()
    except OSError:
        return None
    if len(data) < 28:
        return None

    magic_le = struct.unpack('<I', data[:4])[0]
    magic_be = struct.unpack('>I', data[:4])[0]

    # thin
    if magic_le == MH_MAGIC_64:
        cpu, sub = struct.unpack('<ii', data[4:12])
        if cpu != CPU_TYPE_ARM64:
            return None
        pac, auth = arch_info(data)
        return [{'sub': sub, 'pac': pac, 'auth': auth, 'size': len(data)}]

    # fat
    if magic_be in (FAT_MAGIC, FAT_MAGIC_64):
        n = struct.unpack('>I', data[4:8])[0]
        out = []
        for i in range(n):
            base = 8 + i * 20
            cpu, sub, off, size, align = struct.unpack('>iiIII', data[base:base + 20])
            if cpu != CPU_TYPE_ARM64:
                continue
            sl = data[off:off + size]
            pac, auth = arch_info(sl)
            out.append({'sub': sub, 'pac': pac, 'auth': auth, 'size': size})
        return out or None

    return None


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else '.theos/_'
    rows = []
    for dirpath, _dirs, files in os.walk(root):
        if '.dSYM' in dirpath:
            continue
        for name in files:
            p = os.path.join(dirpath, name)
            info = inspect(p)
            if info:
                rows.append((p, info))

    if not rows:
        print('没有找到 Mach-O（检查路径 %s）' % root)
        return 1

    good = 0
    for p, infos in sorted(rows):
        rel = os.path.relpath(p, root)
        parts = []
        ok = False
        for i in infos:
            e = is_arm64e(i['sub'])
            has_pac = i['pac'] > 0 or i['auth']
            if e and has_pac:
                ok = True
            parts.append('%s(cpusub=%#010x pac=%d auth=%s)'
                         % ('arm64e' if e else 'arm64', i['sub'] & 0xFFFFFFFF, i['pac'], i['auth']))
        if ok:
            good += 1
        print('%-58s %s  %s' % (rel, ' '.join(parts), 'OK' if ok else 'MISSING-arm64e'))

    print('\n含真 arm64e 的最终文件: %d / %d' % (good, len(rows)))
    return 0 if good == len(rows) else 1


if __name__ == '__main__':
    sys.exit(main())
