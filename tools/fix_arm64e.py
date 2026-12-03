#!/usr/bin/env python3
"""检查（必要时修正）deb 内 Mach-O 的 arm64e 标记。

重要限制：
  * 只能在文件【还没有签名】时修改 cpusubtype。对已签名的二进制改 header
    会让 __LINKEDIT 里的 bind opcode 与签名区错位，dyld 会报
    "bad bind opcode 0x00"。所以本脚本遇到已签名文件会直接报错退出，
    而不是产出坏包。

正确做法：
  1) 首选 macOS runner（Xcode clang 能直接产出 arm64e）；
  2) 若必须后处理，请在 theos 签名之前的产物上改：
        .theos/obj/<arch>/xxx.dylib   ← 未签名
     改完再用 ldid -S 签一次，然后自己 dpkg-deb -b。

用法：
    python3 tools/fix_arm64e.py [--check-only]
"""
import glob
import os
import shutil
import struct
import subprocess
import sys
import tempfile

MH_MAGIC_64 = 0xfeedfacf
CPU_TYPE_ARM64 = 0x0100000c
CPU_SUBTYPE_ARM64E = 2
LC_CODE_SIGNATURE = 0x1d
LC_SEGMENT_64 = 0x19


def parse(path):
    with open(path, 'rb') as f:
        d = f.read()
    if len(d) < 32:
        return None
    magic, cpu, sub = struct.unpack('<Iii', d[:12])
    if magic != MH_MAGIC_64:
        return None
    ncmds = struct.unpack('<I', d[16:20])[0]
    off = 32
    has_sig = False
    for _ in range(ncmds):
        cmd, size = struct.unpack('<II', d[off:off + 8])
        if cmd == LC_CODE_SIGNATURE:
            has_sig = True
        off += size
    return {'cpu': cpu, 'sub': sub, 'sig': has_sig, 'size': len(d)}


def patch(path):
    with open(path, 'r+b') as f:
        f.seek(8)
        f.write(struct.pack('<i', CPU_SUBTYPE_ARM64E))


def resign(path):
    try:
        subprocess.check_call(['ldid', '-S', path],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return True
    except Exception:
        return False


def process(deb, check_only=False):
    work = tempfile.mkdtemp(prefix='zhen-')
    problems = []
    changed = False
    try:
        subprocess.check_call(['dpkg-deb', '-R', deb, work])
        for root, _dirs, files in os.walk(work):
            for name in files:
                path = os.path.join(root, name)
                info = parse(path)
                if not info or info['cpu'] != CPU_TYPE_ARM64:
                    continue
                rel = os.path.relpath(path, work)
                if info['sub'] == CPU_SUBTYPE_ARM64E:
                    print('  ok      arm64e  %s' % rel)
                    continue
                if info['sig']:
                    problems.append('%s 已签名但 cpusubtype=%d，改不了（会破坏 bind opcode）'
                                    % (rel, info['sub']))
                    print('  BROKEN  %s  cpusubtype=%d 且已签名' % (rel, info['sub']))
                    continue
                if check_only:
                    problems.append('%s cpusubtype=%d（未签名，可安全修正）' % (rel, info['sub']))
                    continue
                patch(path)
                signed = resign(path)
                print('  fix     %s -> arm64e (resign=%s)' % (rel, signed))
                changed = True

        if changed:
            subprocess.check_call(['dpkg-deb', '-b', '--root-owner-group', work, deb])
            print('  repacked %s' % deb)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return problems


def main():
    check_only = '--check-only' in sys.argv
    debs = sorted(glob.glob('packages/*.deb'))
    if not debs:
        print('no packages/*.deb')
        return 1
    bad = []
    for deb in debs:
        print('== %s' % deb)
        bad.extend(process(deb, check_only))
    if bad:
        print('\n有问题的条目：')
        for b in bad:
            print('  -', b)
        return 1
    print('\n全部二进制均为 arm64e 且结构正常')
    return 0


if __name__ == '__main__':
    sys.exit(main())
