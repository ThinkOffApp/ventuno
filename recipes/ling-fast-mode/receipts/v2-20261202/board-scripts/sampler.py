#!/usr/bin/env python3
"""Every 5 s: hottest and mean CPU thermal zone, cpufreq of the three policies, busy % of each core.
Run pinned to core 6 (not in the benchmark mask) at nice 19. usage: sampler.py OUTFILE"""
import glob, sys, time

zones = [z for z in glob.glob('/sys/class/thermal/thermal_zone*') if open(z + '/type').read().startswith('cpu-')]
pol = ['/sys/devices/system/cpu/cpufreq/policy%d' % i for i in (0, 2, 4)]

def stat():
    out = {}
    for line in open('/proc/stat'):
        f = line.split()
        if f[0].startswith('cpu') and f[0] != 'cpu':
            v = [int(x) for x in f[1:9]]
            out[f[0]] = (sum(v), v[3] + v[4])
    return out

prev = stat()
with open(sys.argv[1], 'a', buffering=1) as o:
    o.write('# utc max_cpu_zone_C mean_cpu_zone_C cur_MHz(policy0=cpu0-1,policy2=cpu2-3,policy4=cpu4-7) max_MHz(same) busy%(cpu0..cpu7) MemAvailable_MiB\n')
    while True:
        time.sleep(5)
        temps = []
        for z in zones:
            try: temps.append(int(open(z + '/temp').read()) / 1000)
            except OSError: pass
        cur = [int(open(p + '/scaling_cur_freq').read()) // 1000 for p in pol]
        mx = [int(open(p + '/scaling_max_freq').read()) // 1000 for p in pol]
        now = stat()
        busy = []
        for c in range(8):
            k = 'cpu%d' % c
            dt = now[k][0] - prev[k][0]
            di = now[k][1] - prev[k][1]
            busy.append(0 if dt <= 0 else round(100 * (dt - di) / dt))
        prev = now
        avail = next(int(l.split()[1]) // 1024 for l in open('/proc/meminfo') if l.startswith('MemAvailable'))
        o.write('%s %.1f %.1f %s %s %s %d\n' % (time.strftime('%H:%M:%S', time.gmtime()), max(temps), sum(temps) / len(temps),
                ','.join(map(str, cur)), ','.join(map(str, mx)), ','.join(map(str, busy)), avail))
