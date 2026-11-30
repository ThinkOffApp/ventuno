#!/usr/bin/env python3
"""Summarise card bench logs: mean/min/max of repeats 1.. (repeat 0 is the warm-up)."""
import sys, re
for path in sys.argv[1:]:
    t = open(path).read()
    o = re.search(r'OPEN mode=(\S+) threads=(\d+) seconds=([0-9.]+)', t)
    line = f'{path}: open {o[3]} s' if o else path
    for ph in ('pp512', 'tg128'):
        v = [float(x) for r, x in re.findall(rf'END {ph} (\d+) ns=\d+ tps=([0-9.]+)', t) if r != '0']
        if v: line += f' | {ph} mean {sum(v)/len(v):.2f} (min {min(v):.2f}, max {max(v):.2f}, n={len(v)})'
    h = re.findall(r'END (pp512|tg128) \d+ .*logits=(\w+)', t)
    line += ' | logits ' + ','.join(sorted(set(x for _, x in h)))
    print(line)
