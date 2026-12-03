#!/bin/bash
# Whole-model measurement of Ling fast mode v1 and v2 on the VENTUNO Q, 2 Dec 2026.
# Started from the Mac with: nohup setsid bash run.sh > logs/run.out 2>&1 &
# Writes only below $RUN, plus the .tf_repack8.v6 cache that v2 builds beside the GGUF on its first --fast start.
# Stops the three demo services (systemd --user units, no sudo) and starts them again on every exit path.
. BOARD_HOME/ling-v2-wholemodel-20261202/lib.sh
cd $RUN || exit 1
P37="157151,90827,157152,14136,5381,6350,928,156895,157151,39,116171,157152,102141,1099,11028,7912,11,3212,527,3212,11,296,482,3390,810,8025,4614,13,156895,157151,8469,7342,5468,157152,198,156903,156904"
V5=$MODEL.tf_repack8.v5
V6=$MODEL.tf_repack8.v6
RESTORED=0
SAMPLER=

restore() {
  [ $RESTORED = 1 ] && return
  RESTORED=1
  log "RESTORE: starting the demo services again"
  [ -n "$SAMPLER" ] && kill $SAMPLER 2>/dev/null
  systemctl --user start ling-server.service; log "start ling-server.service rc=$?"
  local i
  for i in $(seq 1 180); do curl -sf -m 2 http://127.0.0.1:8089/health >/dev/null && break; sleep 1; done
  log "llama-server /health after ${i}s of waiting: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8089/health)"
  systemctl --user start ling-tensorfold-q4-cache.service; log "start ling-tensorfold-q4-cache.service rc=$?"
  systemctl --user start notes-proxy.service; log "start notes-proxy.service rc=$?"
  sleep 3
  {
    echo "== services after restore $(date -u +%FT%TZ)"
    for u in $SVCS; do systemctl --user show $u -p Id -p ActiveState -p SubState -p MainPID -p UnitFileState -p NRestarts --no-pager | tr '\n' ' '; echo; done
    ps -eo pid,lstart,rss,args | grep -E 'llama-server|tensorfold-ling|notes_proxy' | grep -v grep | cut -c1-300
    echo "llama-server /health: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8089/health)"
    echo "llama-server /v1/models: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8089/v1/models | cut -c1-400)"
    echo "llama-server 4-token completion: $(curl -s -m 60 -w ' http=%{http_code}' http://127.0.0.1:8089/completion -H 'Content-Type: application/json' -d '{"prompt":"Hello","n_predict":4,"temperature":0}' | cut -c1-400)"
    echo "tensorfold serve /health: $(curl -s -m 5 -w ' http=%{http_code}' http://127.0.0.1:8097/health | cut -c1-300)"
    echo "notes-proxy port 8090: $(ss -ltn | grep -c '127.0.0.1:8090') listener(s)"
  } > $L/services-after-restore.txt 2>&1
  systemctl --user stop ling-v2-wholemodel-deadman.timer 2>/dev/null; log "deadman timer removed rc=$?"
  snap 99-after-restore
  log "RESTORE done"
}
trap restore EXIT
trap 'log "signal received, stopping"; exit 130' INT TERM HUP

log "driver start, pid $$"
# Safety net: if this driver is killed outright, the user manager starts the services again after 3 hours.
systemd-run --user --quiet --on-active=3h --unit=ling-v2-wholemodel-deadman /usr/bin/systemctl --user start $SVCS; log "deadman timer armed rc=$?"

# ---------------------------------------------------------------- stop demo services
snap 01-before-stop
log "stopping $SVCS"
systemctl --user stop notes-proxy.service ling-tensorfold-q4-cache.service ling-server.service; log "stop rc=$?"
sleep 5
for u in $SVCS; do log "$u is $(systemctl --user is-active $u)"; done
if pgrep -af 'llama-server|tensorfold-ling|notes_proxy' >> $L/driver.log; then log "ABORT: a demo service process is still running"; exit 2; fi
taskset -c 6 nice -n 19 python3 $RUN/sampler.py $L/sampler.log & SAMPLER=$!
sleep 20
snap 02-after-stop

# ---------------------------------------------------------------- v2 first --fast start: builds the v6 cache
log "PHASE build-v6: first v2 --fast start"
[ -e $V6 ] && log "note: $V6 already exists"
t0=$(date +%s.%N)
$P ./bin/ling-card-bench-v2 --fast $MODEL 4 0 > $L/v2-first-start-builds-v6.log 2>&1; rc=$?
t1=$(date +%s.%N)
log "v2 first --fast start rc=$rc wall=$(echo "$t1 - $t0" | bc) s: $(cat $L/v2-first-start-builds-v6.log | tr '\n' ' ' | cut -c1-300)"
ls -la --time-style=full-iso $V6 >> $L/driver.log 2>&1
[ $rc = 0 ] && [ -s $V6 ] || { log "ABORT: v6 cache was not built"; exit 3; }
snap 03-after-v6-build

# ---------------------------------------------------------------- v2 output against v1 output
log "PHASE hashcheck: --step-hashes, v1 (base) against v2 (cand), 3 prompts"
python3 hashcheck.py ./bin/ling-cpu-decode-v1 ./bin/ling-cpu-decode-v2 $MODEL --fast --prefix "$P" > $L/fast-hashcheck-v1-vs-v2.log 2>&1; log "hashcheck rc=$? last line: $(tail -1 $L/fast-hashcheck-v1-vs-v2.log)"
log "raw step hashes, 37-token prompt, 32 steps, 4 threads"
$P ./bin/ling-cpu-decode-v1 --fast --step-hashes $MODEL $P37 32 4 > $L/step-hashes-p37-t4-v1.log 2>&1; log "v1 rc=$?"
$P ./bin/ling-cpu-decode-v2 --fast --step-hashes $MODEL $P37 32 4 > $L/step-hashes-p37-t4-v2.log 2>&1; log "v2 rc=$?"
if diff <(grep -E '^(generated|step-hash)' $L/step-hashes-p37-t4-v1.log) <(grep -E '^(generated|step-hash)' $L/step-hashes-p37-t4-v2.log) > $L/step-hashes-p37-t4.diff; then
  log "raw step hashes: v1 and v2 IDENTICAL ($(grep -c '^step-hash ' $L/step-hashes-p37-t4-v2.log) steps)"
else
  log "raw step hashes: v1 and v2 DIFFER"
fi
snap 04-after-hashcheck

# ---------------------------------------------------------------- pp512 / tg128, alternating
bench() { # bench BUILD LABEL [MASK]
  local v=$1 label=$2 mask=${3:-0,3,5,7} rc
  sleep 30
  tline "before $label"; freqstats "before $label"
  taskset -c $mask ./bin/ling-card-bench-$v --fast $MODEL 4 > $L/$label.log 2>&1; rc=$?
  tline "after $label"; freqstats "after $label"
  log "$label rc=$rc $(python3 cardsum.py $L/$label.log | cut -d: -f2-)"
}
log "PHASE bench: 1 warm-up + 3 measured per process, order v1 v2 / v2 v1 / v1 v2"
bench v1 card-fast-v1-round1
bench v2 card-fast-v2-round1
bench v2 card-fast-v2-round2
bench v1 card-fast-v1-round2
bench v1 card-fast-v1-round3
bench v2 card-fast-v2-round3
snap 05-after-bench

# ---------------------------------------------------------------- start-up
startup() { # startup LABEL BUILD REPEATS [flags...]
  local label=$1 v=$2 reps=$3; shift 3
  local t0 t1 rc
  echo "--- $label $(date -u +%FT%TZ)" >> $L/startup.log
  python3 pcstat.py $MODEL $V5 $V6 >> $L/startup.log 2>&1
  t0=$(date +%s.%N)
  $P ./bin/ling-card-bench-$v --fast "$@" $MODEL 4 $reps > $L/startup-$label.log 2>&1; rc=$?
  t1=$(date +%s.%N)
  echo "$label rc=$rc wall_s=$(echo "$t1 - $t0" | bc) $(grep OPEN $L/startup-$label.log)" | tee -a $L/startup.log >> $L/driver.log
}
log "PHASE startup: page cache as the benchmark left it"
for i in 1 2 3; do startup v2-fast-asleft-$i v2 0; done
for i in 1 2 3; do startup v2-verify-$i v2 0 --verify-cache; done
for i in 1 2 3 4 5; do startup v2-fast-warm-$i v2 0; done
for i in 1 2 3; do startup v1-fast-$i v1 0; done
log "PHASE startup-cold: the three files evicted from the page cache with posix_fadvise (no root)"
evict() { echo "--- evict $(date -u +%FT%TZ)" >> $L/startup.log; python3 pcstat.py --evict $MODEL $V5 $V6 >> $L/startup.log 2>&1; }
evict; startup v2-fast-cold-1-with-2-repeats v2 2
evict; startup v2-fast-cold-2 v2 0
evict; startup v2-fast-cold-3 v2 0
evict; startup v2-verify-cold-1 v2 0 --verify-cache
evict; startup v1-fast-cold-1 v1 0
snap 06-after-startup

# ---------------------------------------------------------------- extra, outside the 21 Nov protocol: the four A78C cores
log "PHASE extra: mask 0-3 (the four Cortex-A78C cores), one process per build"
bench v1 extra-mask0123-card-fast-v1 0-3
bench v2 extra-mask0123-card-fast-v2 0-3
snap 07-after-extra
log "measurements done"
exit 0
