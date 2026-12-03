#!/usr/bin/env python3
"""Experimental Ling CLI wrapper; configure a compatible tokenizer API separately."""
import argparse
import json
import os
import pathlib
import re
import subprocess
import sys
import urllib.request


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--cpu', action='store_true')
    p.add_argument('--tokens', type=int, default=64)
    p.add_argument('question', nargs='*')
    args = p.parse_args()
    if args.tokens < 1:
        p.error('--tokens must be positive')
    required = ['LING_TOOL', 'LING_MODEL', 'LING_RUNTIME_DIR', 'LING_TOKENIZER_URL', 'LING_FAST_CORES']
    missing = [k for k in required if not os.environ.get(k)]
    if missing:
        p.error('set ' + ', '.join(missing))
    question = ' '.join(args.question) if args.question else sys.stdin.read()
    if not question.strip():
        p.error('give a question or pipe text on stdin')
    runtime = pathlib.Path(os.environ['LING_RUNTIME_DIR'])
    url = os.environ['LING_TOKENIZER_URL'].rstrip('/')

    def post(route, obj):
        request = urllib.request.Request(url + route, data=json.dumps(obj).encode(),
                                        headers={'Content-Type': 'application/json'})
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)

    prompt = ('<role>SYSTEM</role>detailed thinking off<|role_end|><role>HUMAN</role>'
              + question.strip() + '<|role_end|><role>ASSISTANT</role>\n<think></think>')
    ids = post('/tokenize', {'content': prompt, 'add_special': False, 'parse_special': True})['tokens']
    flags = ['--fast'] if args.cpu else ['--fast', '--chunk=512', '--htp-prefill=' + str(runtime)]
    cmd = ['taskset', '-c', os.environ['LING_FAST_CORES'], os.environ['LING_TOOL'], *flags,
           os.environ['LING_MODEL'], ','.join(map(str, ids)), str(args.tokens), '4']
    env = dict(os.environ)
    env['LD_LIBRARY_PATH'] = ':'.join([str(runtime), str(runtime.parent), env.get('LD_LIBRARY_PATH', '')])
    result = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=300)
    log = result.stdout + result.stderr
    if result.returncode:
        print(log[-1500:], file=sys.stderr)
        return result.returncode
    match = re.search(r'^generated:(.*)$', log, re.M)
    if not match:
        raise RuntimeError('CLI did not emit generated token IDs')
    tokens = [int(x) for x in match.group(1).split()]
    print(post('/detokenize', {'tokens': tokens})['content'].strip())
    print('---')
    print('mode:', 'CPU fast' if args.cpu else 'Hexagon prefill', '| prompt tokens:', len(ids))
    for line in log.splitlines():
        if line.startswith(('htp ', 'prefill ', 'decode ')):
            print(line)
    return 0


if __name__ == '__main__':
    sys.exit(main())
