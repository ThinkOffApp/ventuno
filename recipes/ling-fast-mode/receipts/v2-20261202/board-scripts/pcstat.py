#!/usr/bin/env python3
"""Page-cache residency of files, by mincore(2). Needs no root and reads no file data.
usage: pcstat.py FILE...            print how much of each file is in the page cache
       pcstat.py --evict FILE...    first ask the kernel to drop each file's clean pages
                                    (posix_fadvise DONTNEED: no root, the file is not changed), then print"""
import ctypes, os, sys

libc = ctypes.CDLL(None, use_errno=True)
libc.mmap.restype = ctypes.c_void_p
libc.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_long]
libc.munmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t]
libc.mincore.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p]
PAGE = os.sysconf('SC_PAGESIZE')
PROT_READ, MAP_SHARED = 1, 1

args = sys.argv[1:]
evict = '--evict' in args
for path in [a for a in args if a != '--evict']:
    try:
        fd = os.open(path, os.O_RDONLY)
    except OSError as e:
        print(f'{path}: {e.strerror}')
        continue
    size = os.fstat(fd).st_size
    if evict:
        os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
    if size == 0:
        print(f'{path}: empty')
        os.close(fd)
        continue
    addr = libc.mmap(None, size, PROT_READ, MAP_SHARED, fd, 0)
    if addr in (None, ctypes.c_void_p(-1).value):
        print(f'{path}: mmap failed errno {ctypes.get_errno()}')
        os.close(fd)
        continue
    pages = (size + PAGE - 1) // PAGE
    vec = (ctypes.c_ubyte * pages)()
    rc = libc.mincore(addr, size, ctypes.cast(vec, ctypes.c_void_p))
    libc.munmap(addr, size)
    os.close(fd)
    if rc != 0:
        print(f'{path}: mincore failed errno {ctypes.get_errno()}')
        continue
    res = sum(b & 1 for b in bytes(vec))
    print(f'{os.path.basename(path)}: {res}/{pages} pages in page cache = {100.0 * res / pages:.1f}% ({res * PAGE / 2**30:.2f} of {size / 2**30:.2f} GiB){" after evict request" if evict else ""}')
