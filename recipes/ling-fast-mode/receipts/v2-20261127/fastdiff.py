#!/usr/bin/env python3
"""For three prompts: first 32 greedy tokens of exact mode vs fast mode (old and new fast builds); counts positions that differ.
usage: fastdiff.py EXACT_BIN FAST_OLD_BIN FAST_NEW_BIN MODEL"""
import subprocess, sys, random
exact, old, new, model = sys.argv[1:5]
random.seed(20261127)
P37 = "157151,90827,157152,14136,5381,6350,928,156895,157151,39,116171,157152,102141,1099,11028,7912,11,3212,527,3212,11,296,482,3390,810,8025,4614,13,156895,157151,8469,7342,5468,157152,198,156903,156904"
prompts = {'p5': P37.split(',')[:5], 'p37': P37.split(','), 'p130': [str(random.randrange(1000, 150000)) for _ in range(130)]}
def gen(binary, ids, fast):
    r = subprocess.run([binary] + (['--fast'] if fast else []) + [model, ','.join(ids), '32', '4'], capture_output=True, text=True, check=True)
    return r.stdout.split('generated:')[1].split('\n')[0].split()
for name, ids in prompts.items():
    e = gen(exact, ids, False); o = gen(old, ids, True); n = gen(new, ids, True)
    d_old = sum(a != b for a, b in zip(e, o)); d_new = sum(a != b for a, b in zip(e, n))
    first_old = next((i for i, (a, b) in enumerate(zip(e, o)) if a != b), None)
    first_new = next((i for i, (a, b) in enumerate(zip(e, n)) if a != b), None)
    print(f'{name} (prompt {len(ids)} tokens): free-running greedy, positions of 32 that differ from exact: old fast {d_old} (first at {first_old}), new fast {d_new} (first at {first_new}); old fast == new fast: {o == n}')
