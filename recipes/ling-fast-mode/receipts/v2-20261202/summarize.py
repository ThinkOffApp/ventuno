#!/usr/bin/env python3
"""Numbers of SUMMARY.md, straight from the raw logs. usage: summarize.py [LOGDIR]   (default: ./logs)
Repeat 0 of every process is the warm-up and is left out, as in the 21 Nov receipts and cardsum.py."""
import glob, os, re, statistics, sys

L = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), 'logs')

def card(path):
    t = open(path).read()
    out = {'open': None, 'pp512': [], 'tg128': [], 'logits': {}}
    m = re.search(r'OPEN mode=\S+ threads=\d+ seconds=([0-9.]+)', t)
    if m: out['open'] = float(m[1])
    for ph, rep, tps, rest in re.findall(r'END (pp512|tg128) (\d+) ns=\d+ tps=([0-9.]+)(.*)', t):
        if rep != '0': out[ph].append(float(tps))
        h = re.search(r'logits=(\w+)', rest)
        if h: out['logits'].setdefault(ph, set()).add(h[1])
    return out

def stat(v):
    return '%.2f (%.2f to %.2f), mean %.2f, n=%d' % (statistics.median(v), min(v), max(v), statistics.fmean(v), len(v)) if v else 'no data'

def group(title, files):
    files = [f for f in files if os.path.exists(os.path.join(L, f))]
    if not files: return None
    rows = [card(os.path.join(L, f)) for f in files]
    pp = [x for r in rows for x in r['pp512']]; tg = [x for r in rows for x in r['tg128']]
    print(f'{title}\n  files: {", ".join(files)}')
    print(f'  pp512 median (min to max): {stat(pp)}')
    print(f'  tg128 median (min to max): {stat(tg)}')
    for f, r in zip(files, rows):
        print('    %-44s open %s s | pp512 %s | tg128 %s' % (f, r['open'], ' '.join('%.2f' % x for x in r['pp512']), ' '.join('%.2f' % x for x in r['tg128'])))
    lg = {ph: sorted(set().union(*[r['logits'].get(ph, set()) for r in rows])) for ph in ('pp512', 'tg128')}
    print(f'  logits hashes: pp512 {lg["pp512"]} tg128 {lg["tg128"]}')
    return statistics.median(pp), statistics.median(tg), lg, [statistics.median(r['pp512']) for r in rows], [statistics.median(r['tg128']) for r in rows]

print('=== pp512 / tg128, tok/s, measured repeats only ===')
res = {}
res['v1 0357'] = group('v1 --fast, 4 threads, taskset -c 0,3,5,7 (today: 2 x A78C + 2 x A55)', [f'card-fast-v1-round{i}.log' for i in (1, 2, 3)])
res['v2 0357'] = group('v2 --fast, 4 threads, taskset -c 0,3,5,7 (today: 2 x A78C + 2 x A55)', [f'card-fast-v2-round{i}.log' for i in (1, 2, 3)])
res['v1 0123'] = group('v1 --fast, 4 threads, taskset -c 0-3 (today: the 4 x A78C)', ['extra-mask0123-card-fast-v1.log', 'mask0123-card-fast-v1-round2.log', 'mask0123-card-fast-v1-round3.log'])
res['v2 0123'] = group('v2 --fast, 4 threads, taskset -c 0-3 (today: the 4 x A78C)', ['extra-mask0123-card-fast-v2.log', 'mask0123-card-fast-v2-round2.log', 'mask0123-card-fast-v2-round3.log'])
res['old 0123'] = group('21 Nov binary (sha256 60d4d43d...), 4 threads, taskset -c 0-3', ['control-21nov-binary-mask0123-a.log', 'control-21nov-binary-mask0123-b.log'])
res['old 0357'] = group('21 Nov binary (sha256 60d4d43d...), 4 threads, taskset -c 0,3,5,7', ['control-21nov-binary-mask0357.log'])
for mask in ('0357', '0123'):
    a, b = res.get('v1 ' + mask), res.get('v2 ' + mask)
    if a and b:
        print(f'v2 against v1, mask {mask}: pp512 {100 * (b[0] / a[0] - 1):+.1f}%  tg128 {100 * (b[1] / a[1] - 1):+.1f}%  | same logits hashes: {a[2] == b[2]}')
        # spread of that gain over the processes: slowest v2 process against fastest v1 process, and the reverse
        print(f'   per-process medians, lowest to highest gain: pp512 {100 * (min(b[3]) / max(a[3]) - 1):+.1f}% to {100 * (max(b[3]) / min(a[3]) - 1):+.1f}%'
              f'  tg128 {100 * (min(b[4]) / max(a[4]) - 1):+.1f}% to {100 * (max(b[4]) / min(a[4]) - 1):+.1f}%')
a, b = res.get('old 0123'), res.get('v1 0123')
if a and b: print(f'v1 one-patch build against the 21 Nov binary, both today on mask 0123: pp512 {100 * (b[0] / a[0] - 1):+.1f}%  tg128 {100 * (b[1] / a[1] - 1):+.1f}%')
if a: print(f'21 Nov binary today on mask 0123 against its 21 Nov receipt (median 38.24 / 21.35, mean 38.44 / 21.24): pp512 {100 * (a[0] / 38.2416 - 1):+.1f}%  tg128 {100 * (a[1] / 21.3511 - 1):+.1f}% (medians)')

print('\n=== start-up: seconds in the OPEN line (file open + fast mode + session), and wall clock of the whole process ===')
p = os.path.join(L, 'startup.log')
if os.path.exists(p):
    groups = {}
    for label, wall, sec in re.findall(r'^(\S+) rc=0 wall_s=([0-9.]+) OPEN mode=fast threads=4 seconds=([0-9.]+)', open(p).read(), re.M):
        groups.setdefault(re.sub(r'-\d+(-with-2-repeats)?$', '', label), []).append((float(sec), float(wall), label))
    for g, v in groups.items():
        o = [x[0] for x in v]
        print('  %-28s OPEN median %.3f (%.3f to %.3f) n=%d | each: %s' % (g, statistics.median(o), min(o), max(o), len(o), ' '.join('%.3f' % x for x in o)))
    print('  pooled over both masks (files in page cache):')
    for name, keys in (('v1 --fast', ('v1-fast', 'mask0123-v1-fast')), ('v2 --fast', ('v2-fast-asleft', 'v2-fast-warm', 'mask0123-v2-fast-warm')), ('v2 --fast --verify-cache', ('v2-verify', 'mask0123-v2-verify'))):
        o = [x[0] for k in keys for x in groups.get(k, [])]
        if o: print('  %-28s OPEN median %.3f (%.3f to %.3f) n=%d' % (name, statistics.median(o), min(o), max(o), len(o)))
