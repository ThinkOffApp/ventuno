#!/usr/bin/env python3
"""Compare --step-hashes of a candidate binary against a baseline binary: prompts x thread counts.
usage: hashcheck.py BASE CAND MODEL [--fast] [--count N] [--threads 1,2,4,8] [--prefix 'taskset -c 0,3,5,7']"""
import subprocess, sys, re, random, json, shlex
a = sys.argv[1:]
base, cand, model = a[0], a[1], a[2]
fast = '--fast' in a
count = int(a[a.index('--count') + 1]) if '--count' in a else 32
threads = [int(x) for x in (a[a.index('--threads') + 1] if '--threads' in a else '1,2,4,8').split(',')]
prefix = shlex.split(a[a.index('--prefix') + 1]) if '--prefix' in a else []
random.seed(20261127)
P37 = "157151,90827,157152,14136,5381,6350,928,156895,157151,39,116171,157152,102141,1099,11028,7912,11,3212,527,3212,11,296,482,3390,810,8025,4614,13,156895,157151,8469,7342,5468,157152,198,156903,156904"
prompts = {'p5': P37.split(',')[:5], 'p37': P37.split(','), 'p130': [str(random.randrange(1000, 150000)) for _ in range(130)]}
def run(binary, ids, t):
    cmd = prefix + [binary, '--step-hashes'] + (['--fast'] if fast else []) + [model, ','.join(ids), str(count), str(t)]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode: raise SystemExit(f'FAILED {cmd}: {r.stderr[-400:]}')
    hashes = re.findall(r'step-hash (\d+) token (\d+) logits-sha256 ([0-9a-f]{64})', r.stdout)
    agg = re.search(r'step-hashes-sha256 ([0-9a-f]{64})', r.stdout)[1]
    tps = float(re.search(r'decode .*?\(([0-9.]+) tokens/s\)', r.stdout)[1])
    return hashes, agg, tps
ok = True
for name, ids in prompts.items():
    ref = None
    for who, binary in (('base', base), ('cand', cand)):
        for t in threads:
            if who == 'base' and t not in (threads[0], threads[-1]) and '--all-base' not in a: continue
            h, agg, tps = run(binary, ids, t)
            if ref is None: ref = h
            same = h == ref
            ok &= same
            print(f'{name} len={len(ids)} {who} threads={t} steps={len(h)} agg={agg[:16]} decode={tps:.2f} tok/s {"EQUAL" if same else "DIFFERENT"}', flush=True)
print('ALL STEP HASHES EQUAL' if ok else 'MISMATCH')
sys.exit(0 if ok else 1)
