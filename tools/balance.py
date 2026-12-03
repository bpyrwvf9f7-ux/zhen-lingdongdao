import sys, re

def balance(path):
    s = open(path, encoding='utf-8').read()
    i, n = 0, len(s)
    stack = []
    line = 1
    errs = []
    pairs = {'}': '{', ')': '(', ']': '['}
    while i < n:
        c = s[i]
        if c == '\n':
            line += 1; i += 1; continue
        # 行注释
        if c == '/' and i + 1 < n and s[i+1] == '/':
            while i < n and s[i] != '\n':
                i += 1
            continue
        # 块注释
        if c == '/' and i + 1 < n and s[i+1] == '*':
            i += 2
            while i + 1 < n and not (s[i] == '*' and s[i+1] == '/'):
                if s[i] == '\n': line += 1
                i += 1
            i += 2
            continue
        # 字符串 / 字符
        if c == '"':
            i += 1
            while i < n:
                if s[i] == '\\':
                    i += 2; continue
                if s[i] == '"':
                    i += 1; break
                if s[i] == '\n': line += 1
                i += 1
            continue
        if c in '{([':
            stack.append((c, line))
        elif c in '})]':
            if not stack:
                errs.append(f'line {line}: 多余的 {c}')
            else:
                op, ol = stack.pop()
                if pairs[c] != op:
                    errs.append(f'line {line}: {c} 与 line {ol} 的 {op} 不匹配')
        i += 1
    for op, ol in stack:
        errs.append(f'line {ol}: {op} 未闭合')
    return errs

for p in sys.argv[1:]:
    e = balance(p)
    print(('OK   ' if not e else 'FAIL ') + p)
    for x in e:
        print('   ', x)
