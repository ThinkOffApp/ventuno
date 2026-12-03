#!/bin/bash
# Stage 2, 2 Dec 2026: the same card bench on the four Cortex-A78C cores (taskset -c 0-3), rounds 2 and 3,
# and start-up on that mask. Added after stage 1 (run.sh) showed that on this boot cores 5 and 7 of the
# 21 Nov mask 0,3,5,7 are Cortex-A55. Round 1 on mask 0-3 is the "extra" phase of run.sh (order v1, v2);
# this stage adds v2, v1 and v1, v2. Same binaries, same model, same rules as run.sh.
# Started from the Mac with: nohup setsid bash run2.sh > logs/run2.out 2>&1 &
. BOARD_HOME/ling-v2-wholemodel-20261202/lib.sh
cd $RUN || exit 1
V5=$MODEL.tf_repack8.v5
V6=$MODEL.tf_repack8.v6
RESTORED=0
SAMPLER=

restore() {
  [ $RESTORED = 1 ] && return
  RESTORED=1
  log "RESTORE (stage 2): starting the demo services again"
  [ -n "$SAMPLER" ] && kill $SAMPLER 2>/dev/null
  systemctl --user start ling-server.service; log "start ling-server.service rc=$?"
  local i
  for i in $(seq 1 180); do curl -sf -m 2 http://127.0.0.1:8089/health >/dev/null && break; sleep 1; done
  log "llama-server /health after ${i}s of waiting: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8089/health)"
  systemctl --user start ling-tensorfold-q4-cache.service; log "start ling-tensorfold-q4-cache.service rc=$?"
  systemctl --user start notes-proxy.service; log "start notes-proxy.service rc=$?"
  sleep 3
  {
    echo "== services after restore (stage 2) $(date -u +%FT%TZ)"
    for u in $SVCS; do systemctl --user show $u -p Id -p ActiveState -p SubState -p MainPID -p UnitFileState -p NRestarts --no-pager | tr '\n' ' '; echo; done
    ps -eo pid,lstart,rss,args | grep -E 'llama-server|tensorfold-ling|notes_proxy' | grep -v grep | cut -c1-300
    echo "llama-server /health: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8089/health)"
    echo "llama-server /v1/models: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8089/v1/models | cut -c1-400)"
    echo "llama-server 4-token completion: $(curl -s -m 60 -w ' http=%{http_code}' http://127.0.0.1:8089/completion -H 'Content-Type: application/json' -d '{"prompt":"Hello","n_predict":4,"temperature":0}' | cut -c1-400)"
    echo "tensorfold serve /health: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8097/health | cut -c1-300)"
    echo "notes-proxy port 8090: $(ss -ltn | grep -c '127.0.0.1:8090') listener(s)"
  } > $L/services-after-restore-stage2.txt 2>&1
  systemctl --user stop ling-v2-wholemodel-deadman.timer 2>/dev/null; log "deadman timer removed rc=$?"
  snap 19-after-restore-stage2
  log "RESTORE (stage 2) done"
}
trap restore EXIT
trap 'log "signal received, stopping"; exit 130' INT TERM HUP

log "stage 2 driver start, pid $$"
systemd-run --user --quiet --on-active=3h --unit=ling-v2-wholemodel-deadman /usr/bin/systemctl --user start $SVCS; log "deadman timer armed rc=$?"
snap 11-stage2-before-stop
log "stopping $SVCS"
systemctl --user stop notes-proxy.service ling-tensorfold-q4-cache.service ling-server.service; log "stop rc=$?"
sleep 5
for u in $SVCS; do log "$u is $(systemctl --user is-active $u)"; done
if pgrep -af 'llama-server|tensorfold-ling|notes_proxy' >> $L/driver.log; then log "ABORT: a demo service process is still running"; exit 2; fi
taskset -c 6 nice -n 19 python3 $RUN/sampler.py $L/sampler.log & SAMPLER=$!
sleep 20
snap 12-stage2-after-stop

bench() { # bench BUILD LABEL MASK
  local v=$1 label=$2 mask=$3 rc
  sleep 30
  tline "before $label"; freqstats "before $label"
  taskset -c $mask ./bin/ling-card-bench-$v --fast $MODEL 4 > $L/$label.log 2>&1; rc=$?
  tline "after $label"; freqstats "after $label"
  log "$label rc=$rc $(python3 cardsum.py $L/$label.log | cut -d: -f2-)"
}
log "PHASE bench mask 0-3: rounds 2 and 3 (round 1 = extra-mask0123-* of stage 1), order v2 v1 / v1 v2"
bench v2 mask0123-card-fast-v2-round2 0-3
bench v1 mask0123-card-fast-v1-round2 0-3
bench v1 mask0123-card-fast-v1-round3 0-3
bench v2 mask0123-card-fast-v2-round3 0-3
snap 13-stage2-after-bench

startup() { # startup LABEL BUILD [flags...]   (mask 0-3, warm)
  local label=$1 v=$2; shift 2
  local t0 t1 rc
  echo "--- $label $(date -u +%FT%TZ)" >> $L/startup.log
  python3 pcstat.py $MODEL $V5 $V6 >> $L/startup.log 2>&1
  t0=$(date +%s.%N)
  taskset -c 0-3 ./bin/ling-card-bench-$v --fast "$@" $MODEL 4 0 > $L/startup-$label.log 2>&1; rc=$?
  t1=$(date +%s.%N)
  echo "$label rc=$rc wall_s=$(echo "$t1 - $t0" | bc) $(grep OPEN $L/startup-$label.log)" | tee -a $L/startup.log >> $L/driver.log
}
log "PHASE startup mask 0-3, warm"
for i in 1 2 3; do startup mask0123-v2-verify-$i v2 --verify-cache; done
for i in 1 2 3; do startup mask0123-v2-fast-warm-$i v2; done
for i in 1 2 3; do startup mask0123-v1-fast-$i v1; done
snap 14-stage2-after-startup

# ---------------------------------------------------------------- control: the binary measured on 21 Nov, run again today
# BOARD_HOME/ling-r5-card-bench is the file whose SHA-256 is in receipts/v1-20261121/provenance.json. It is copied,
# not changed, and run on a symlink to the model in a new folder on the NVMe, so that the cache it opens or builds is a
# private one there and the .tf_repack8.v5 beside the model cannot be replaced by it.
OLD=bin/ling-card-bench-21nov-r5
OLD_SHA=60d4d43d81cff27c58fcc0b59e17b36f980c6278fb483f6338eb016c7df57d1e
ALT=/mnt/nvme/ling-v2-wholemodel-20261202
log "PHASE control: 21 Nov binary on today's board"
cp BOARD_HOME/ling-r5-card-bench $OLD && chmod +x $OLD
if [ "$(sha256sum $OLD | cut -d' ' -f1)" = "$OLD_SHA" ]; then
  log "21 Nov binary copied, SHA-256 matches provenance.json ($OLD_SHA)"
  mkdir -p $ALT && ln -s $MODEL $ALT/Ling-3.0-tiny-Q4_K_M.gguf 2>/dev/null
  ls -la $ALT >> $L/driver.log
  control() { # control LABEL MASK   (21 Nov command line: BINARY MODEL prefill; 4 threads are fixed inside it)
    local label=$1 mask=$2 rc
    sleep 30
    tline "before $label"; freqstats "before $label"
    taskset -c $mask ./$OLD $ALT/Ling-3.0-tiny-Q4_K_M.gguf prefill > $L/$label.log 2>&1; rc=$?
    tline "after $label"; freqstats "after $label"
    log "$label rc=$rc $(python3 cardsum.py $L/$label.log | cut -d: -f2-)"
  }
  control control-21nov-binary-mask0123-a 0-3      # the first run also builds the private v5 cache, before its BEGIN lines
  control control-21nov-binary-mask0357 0,3,5,7
  control control-21nov-binary-mask0123-b 0-3
  ls -la --time-style=full-iso $ALT >> $L/driver.log
  python3 - $MODEL.tf_repack8.v5 $ALT/Ling-3.0-tiny-Q4_K_M.gguf.tf_repack8.v5 >> $L/driver.log 2>&1 <<'PY'
import hashlib, sys
out = []
for p in sys.argv[1:]:
    f = open(p, 'rb'); head = f.read(160); sha = hashlib.sha256()
    while True:
        b = f.read(16 << 20)
        if not b: break
        sha.update(b)
    out.append((head[:8], head[96:128].hex(), sha.hexdigest()))
    print(f'{p}: magic={head[:8]} payload_hash_in_header={head[96:128].hex()} sha256_of_bytes_160_to_end={sha.hexdigest()}')
print('private v5 cache built by the 21 Nov binary has the SAME payload as the v5 beside the model' if out[0][2] == out[1][2] else 'private v5 cache built by the 21 Nov binary DIFFERS from the v5 beside the model')
PY
else
  log "21 Nov binary not found with the expected SHA-256, control skipped"
fi
snap 15-stage2-after-control
log "stage 2 measurements done"
exit 0
