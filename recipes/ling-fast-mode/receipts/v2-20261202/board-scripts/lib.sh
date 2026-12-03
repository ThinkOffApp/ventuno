# Shared helpers for the 2 Dec 2026 whole-model run on the VENTUNO Q. Sourced by preflight.sh and run.sh.
RUN=BOARD_HOME/ling-v2-wholemodel-20261202
L=$RUN/logs
MODEL=/mnt/nvme/models/Ling-3.0-tiny-Q4_K_M.gguf
PINNED_SHA=246d67d45f5b0c7447ca0ce0bdb8b46b8a47b593c5068635dc16422c051d7be9
P="taskset -c 0,3,5,7"
SVCS="ling-server.service ling-tensorfold-q4-cache.service notes-proxy.service"
export XDG_RUNTIME_DIR=/run/user/$(id -u)
mkdir -p $L

log() { echo "$(date -u +%FT%TZ) $*" | tee -a $L/driver.log; }

# One line: hottest CPU zone, frequencies, memory. Appended to timeline.log with a label.
tline() {
  local maxt=0 v z
  for z in /sys/class/thermal/thermal_zone*; do
    case "$(cat $z/type)" in cpu-*) v=$(cat $z/temp 2>/dev/null || echo 0); [ "$v" -gt "$maxt" ] && maxt=$v ;; esac
  done
  echo "$(date -u +%FT%TZ) $* | max_cpu_zone_mC=$maxt cur_kHz policy0(cpu0-1)=$(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq) policy2(cpu2-3)=$(cat /sys/devices/system/cpu/cpufreq/policy2/scaling_cur_freq) policy4(cpu4-7)=$(cat /sys/devices/system/cpu/cpufreq/policy4/scaling_cur_freq) max_kHz=$(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq)/$(cat /sys/devices/system/cpu/cpufreq/policy2/scaling_max_freq)/$(cat /sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq) MemAvailable_kB=$(awk '/MemAvailable/{print $2}' /proc/meminfo) Cached_kB=$(awk '/^Cached/{print $2}' /proc/meminfo) load=$(cut -d' ' -f1-3 /proc/loadavg)" >> $L/timeline.log
}

# Full board state into logs/state-NAME.txt
snap() {
  local f=$L/state-$1.txt p z
  {
    echo "== $1 == $(date -u +%FT%TZ)"
    echo "-- uptime"; uptime
    echo "-- kernel"; uname -a
    echo "-- memory (MiB)"; free -m
    echo "-- cpufreq policies"
    for p in /sys/devices/system/cpu/cpufreq/policy*; do
      echo "$(basename $p) cpus=$(cat $p/related_cpus) governor=$(cat $p/scaling_governor) min=$(cat $p/scaling_min_freq) max=$(cat $p/scaling_max_freq) cpuinfo_max=$(cat $p/cpuinfo_max_freq) cur=$(cat $p/scaling_cur_freq)"
    done
    echo "-- power profile"; powerprofilesctl get 2>&1
    echo "-- thermal zones (milli degC)"
    for z in /sys/class/thermal/thermal_zone*; do echo "$(basename $z) $(cat $z/type) $(cat $z/temp 2>/dev/null)"; done
    echo "-- demo services (systemd --user)"
    for p in $SVCS; do echo "$p: $(systemctl --user is-active $p) pid=$(systemctl --user show $p -p MainPID --value)"; done
    echo "-- running user services"; systemctl --user list-units --type=service --state=running --no-pager --no-legend
    echo "-- running system services"; systemctl list-units --type=service --state=running --no-pager --no-legend | awk '{print $1}' | tr '\n' ' '; echo
    echo "-- docker containers"; docker ps --format '{{.Names}} {{.Status}}' 2>&1
    echo "-- top (one batch sample)"; top -bn1 -w 200 | head -25
    echo "-- processes by resident memory"; ps -eo pid,user,pcpu,pmem,rss,etimes,args --sort=-rss | head -12 | cut -c1-220
    echo "-- listening TCP"; ss -ltn 2>/dev/null
    echo "-- page cache"; python3 $RUN/pcstat.py $MODEL $MODEL.tf_repack8.v5 $MODEL.tf_repack8.v6 2>&1
  } > $f 2>&1
  tline "state $1"
}

# cpufreq residency counters, to see afterwards at which frequencies the cores ran
freqstats() {
  local p
  for p in /sys/devices/system/cpu/cpufreq/policy*; do
    [ -r $p/stats/time_in_state ] && echo "$(date -u +%FT%TZ) $1 $(basename $p) $(tr '\n' ' ' < $p/stats/time_in_state)"
  done >> $L/cpufreq-time-in-state.log
}
