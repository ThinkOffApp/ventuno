#!/usr/bin/env python3
"""Print size and SHA-256 of the loadable code/data sections of ELF64 files (to compare builds apart from debug info)."""
import sys, struct, hashlib
for path in sys.argv[1:]:
    d = open(path, 'rb').read()
    shoff, = struct.unpack_from('<Q', d, 0x28)
    shentsize, shnum, shstrndx = struct.unpack_from('<HHH', d, 0x3A)
    secs = []
    for i in range(shnum):
        name, typ, flags, addr, off, size = struct.unpack_from('<IIQQQQ', d, shoff + i * shentsize)
        secs.append((name, typ, flags, addr, off, size))
    stroff = secs[shstrndx][4]
    out = []
    for name, typ, flags, addr, off, size in secs:
        n = d[stroff + name:d.index(b'\0', stroff + name)].decode()
        if n in ('.text', '.rodata', '.data', '.data.rel.ro', '.eh_frame'):
            body = b'' if typ == 8 else d[off:off + size]
            out.append(f'{n} {size} {hashlib.sha256(body).hexdigest()[:16]}')
    print(path.split('/')[-1] + f' ({len(d)} bytes, sha256 {hashlib.sha256(d).hexdigest()[:16]}): ' + ' | '.join(out))
