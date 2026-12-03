#!/bin/bash
# Preflight on the board, with the demo services still running. Changes nothing outside $RUN.
# Checks: binaries run, model SHA-256 equals the pinned one, and the v1 build will accept the existing
# .tf_repack8.v5 cache as it is (if it would not, v1 would rebuild and replace it, which this run must not do).
. BOARD_HOME/ling-v2-wholemodel-20261202/lib.sh
cd $RUN || exit 1
exec > >(tee $L/preflight.log) 2>&1
echo "== preflight $(date -u +%FT%TZ)"
echo "-- binaries on the board"; sha256sum bin/*
echo "-- binaries start (usage error expected, no model given)"
for b in bin/*; do ./$b >/dev/null 2>&1; echo "$b exit=$?"; done
echo "-- core types"
grep -E '^processor|CPU part' /proc/cpuinfo | paste - - | tr -s '\t ' ' '
for c in 0 1 2 3 4 5 6 7; do echo "cpu$c capacity=$(cat /sys/devices/system/cpu/cpu$c/cpu_capacity) max_kHz=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/cpuinfo_max_freq) governor=$(cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_governor)"; done
lscpu | grep -E 'Model name|max MHz|Core\(s\)'
echo "-- kernel package history (was the kernel the same on 21 Nov?)"
uname -rv
zgrep -h -E " (install|upgrade) linux-image" /var/log/dpkg.log* 2>/dev/null | sort | tail -5
echo "-- model"
ls -la --time-style=full-iso $MODEL*
stat -c 'inode=%i links=%h size=%s mtime=%y ctime=%z' $MODEL
echo "-- sha256 of the model (pinned: $PINNED_SHA)"
t0=$(date +%s.%N); sha256sum $MODEL | tee $L/model.sha256; t1=$(date +%s.%N)
echo "sha256sum took $(echo "$t1 - $t0" | bc) s"
if [ "$(cut -d' ' -f1 $L/model.sha256)" = "$PINNED_SHA" ]; then echo "MODEL SHA-256 MATCHES THE PINNED VALUE"; else echo "MODEL SHA-256 MISMATCH"; fi
echo "-- existing .tf_repack8.v5 against what the v1 build checks (magic, model size/inode/mtime/ctime, model hash, payload hash)"
python3 - "$MODEL" "$PINNED_SHA" <<'PY'
import hashlib, os, struct, sys
m, pinned = sys.argv[1], sys.argv[2]
p = m + '.tf_repack8.v5'
st, sc = os.stat(m), os.stat(p)
f = open(p, 'rb')
h = f.read(160)
size, inode = struct.unpack_from('<QQ', h, 8)
mt = int.from_bytes(h[32:48], 'little', signed=True)
ct = int.from_bytes(h[48:64], 'little', signed=True)
entries, data_off, total = struct.unpack_from('<QQQ', h, 128)
sha = hashlib.sha256()
while True:
    b = f.read(16 << 20)
    if not b: break
    sha.update(b)
checks = {
    'magic TFRP8V05': h[:8] == b'TFRP8V05',
    'model size': size == st.st_size, 'model inode': inode == st.st_ino,
    'model mtime': mt == st.st_mtime_ns, 'model ctime': ct == st.st_ctime_ns,
    'total_bytes == file length': total == sc.st_size,
    'model hash in header == pinned': h[64:96].hex() == pinned,
    'payload hash in header == sha256 of bytes 160..end': h[96:128].hex() == sha.hexdigest(),
}
for k, v in checks.items(): print(f'  {k}: {"ok" if v else "MISMATCH"}')
print(f'  entries={entries} data_offset={data_off} payload_sha256={sha.hexdigest()}')
print('V5 CACHE WILL BE ACCEPTED BY V1 AS IT IS' if all(checks.values()) else 'V5 CACHE WOULD BE REBUILT BY V1: DO NOT RUN V1 ON THIS PATH')
PY
echo "-- no v6 cache or temp file yet?"
ls -la $MODEL.tf_repack8.v6 $MODEL.tf_repack8.v6.tmp $MODEL.tf_repack8.v5.tmp 2>&1
echo "-- demo services before anything is stopped"
for u in $SVCS; do systemctl --user show $u -p Id -p ActiveState -p SubState -p MainPID -p UnitFileState -p NRestarts --no-pager | tr '\n' ' '; echo; done
echo "llama-server /health: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8089/health)"
echo "llama-server /v1/models: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8089/v1/models | cut -c1-600)"
echo "tensorfold serve /v1/models: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8097/v1/models | cut -c1-600)"
echo "tensorfold serve /health: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8097/health | cut -c1-300)"
echo "notes-proxy port 8090: $(ss -ltn | grep -c '127.0.0.1:8090') listener(s)"
snap 00-preflight-services-running
echo "== preflight done $(date -u +%FT%TZ)"
