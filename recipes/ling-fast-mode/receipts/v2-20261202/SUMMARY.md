# Ling fast mode v2, whole model on the Arduino VENTUNO Q, 2 Dec 2026

For review. `README.md` was not edited. Every figure below comes out of `python3 summarize.py` (reads `logs/`). Times are UTC.

## Result

- **The 21 Nov core mask no longer means "the four fast cores".** On today's boot the four Cortex-A78C cores are CPUs 0-3 and CPUs 4-7 are Cortex-A55. `taskset -c 0,3,5,7` therefore gives 2 fast + 2 slow cores and about half the speed. Both masks were measured. The 21 Nov binary was re-run today as a control and shows the same halving, so this is the board, not the build.
- **Four fast cores (`taskset -c 0-3`), 4 threads, v1 and v2 alternating, 9 measured repeats each:** v1 `pp512` 41.86 tok/s (41.85 to 41.90), `tg128` 23.36 (22.69 to 23.38). v2 `pp512` 43.48 (42.86 to 43.74), `tg128` 23.51 (23.41 to 23.70). v2 against v1: prompt +3.9%, decode +0.7%. The decode difference is smaller than v2's own spread between processes (about 1%), so no decode gain should be claimed on these cores.
- **Literal 21 Nov mask (`taskset -c 0,3,5,7`, today 2 x A78C + 2 x A55), 9 measured repeats each:** v1 `pp512` 19.42 (19.41 to 19.46), `tg128` 11.28 (11.25 to 11.30). v2 `pp512` 19.86 (19.83 to 19.89), `tg128` 12.36 (12.34 to 12.40). v2 against v1: prompt +2.2%, decode +9.6%.
- **v2 output equals v1 output on the board**, on the pinned GGUF: every step's full-logits hash is equal for prompts of 5, 37 and 130 tokens (v1 at 1 and 8 threads, v2 at 1, 2, 4 and 8 threads), and the `pp512` and `tg128` logits hashes are the same in all 12 bench processes.
- **Start-up**, files in the page cache: v1 `--fast` 7.5 s, v2 `--fast` 0.08 s, v2 `--fast --verify-cache` 7.6 s. Files evicted from the page cache first: 13.7 s, 0.69 s, 13.6 s. The first v2 start, which builds the `.v6` cache, took 28.4 s.
- llama-server and two other demo services were stopped for the measurement (no sudo needed) and are running again; checked at 19:16:53 and 19:22:54.

## Tables in the README's shape

### Start-up

| Machine | v1 (`--fast`) | v2 (`--fast`) | v2 (`--fast --verify-cache`) |
|---|---:|---:|---:|
| Arduino VENTUNO Q, 2 Dec, files in page cache | 7.5 s (7.46 to 8.26, n=6) | 0.08 s (0.075 to 0.155, n=11) | 7.6 s (7.46 to 10.57, n=6) |
| Arduino VENTUNO Q, 2 Dec, files evicted from page cache first | 13.7 s (n=1) | 0.69 s (0.665 to 0.707, n=3) | 13.6 s (n=1) |
| Arduino VENTUNO Q (21 Nov, v1 only) | about 50 s | | |
| Apple M5 Max, warm page cache (27 Nov) | 3.8 to 8.5 s | 0.02 to 0.06 s | 3.9 to 9.4 s |

The 2 Dec rows are the `OPEN ... seconds=` line of `ling_card_bench` (open the file, set up fast mode including the cache check, create the session), 4 threads, median (min to max). The page-cache state of the GGUF and both caches was read with `mincore` before every start (`logs/startup.log`).

- "Files in page cache": 99 to 100% of the GGUF and of the cache in use were resident, except the first `--verify-cache` start of each batch, where 10 to 15% of the v6 file was not; those two are the 9.9 s and 10.6 s values. The four with everything resident: 7.46 to 7.66 s. The row pools both core masks, which gave the same times (v1 7.52 and 7.50 s, v2 0.080 and 0.077 s, verify 7.66 and 7.58 s).
- "Evicted": all three files were dropped from the page cache with `posix_fadvise(DONTNEED)` and shown to be 0% resident right before the start. This is a cold file, not a cold boot. Measured on mask 0,3,5,7 only.
- After a cold v2 start the first prompt pays for the reads: the first `pp512` pass took 31.1 s against 25.9 s for the next one (n=1, mask 0,3,5,7). After a warm start the first pass took 27.1 s.
- The 21 Nov "about 50 s" was not reproduced. Today's v1 start is 7.5 s warm and 13.7 s from disk, with llama-server stopped.
- When llama-server was started again between the two stages, it pushed the v5 cache out of the page cache completely (0% resident at 18:59:42). The next v1 start took 13.5 s. So with llama-server running, the board's normal state, a v1 start is likely to be nearer the "from disk" row; that state was not measured as such.
- First v2 `--fast` start (builds `.tf_repack8.v6`, 4,793,146,896 bytes): 28.4 s, n=1, with the GGUF fully in the page cache. The README says "about 2 minutes on the board, as before".

### Whole model

| Engine / Mode | Threads | Prompt `pp512` (tok/s) | Decode `tg128` (tok/s) | Notes |
|---|---:|---:|---:|---|
| v1 `--fast` (2 Dec 2026, four A78C cores) | 4 | **41.9** (41.85 to 41.90) | **23.4** (22.69 to 23.38) | One-patch build on `ac4cb4f53`, cache v5; median of 9 |
| v2 `--fast` (2 Dec 2026, four A78C cores, same session) | 4 | **43.5** (42.86 to 43.74) | **23.5** (23.41 to 23.70) | Cache v6; same logits hashes as v1; median of 9 |
| v1 `--fast` (2 Dec 2026, `taskset -c 0,3,5,7` = 2 A78C + 2 A55 on that boot) | 4 | 19.4 (19.41 to 19.46) | 11.3 (11.25 to 11.30) | Median of 9 |
| v2 `--fast` (2 Dec 2026, `taskset -c 0,3,5,7` = 2 A78C + 2 A55 on that boot) | 4 | 19.9 (19.83 to 19.89) | 12.4 (12.34 to 12.40) | Median of 9 |
| v1 `--fast` (measured 21 Nov 2026) | 4 | **38.4** (38.11 to 38.96) | **21.2** (20.78 to 21.59) | Approximate SDOT, cache v5, pre-rebase `ab0e78818` |
| Control: the 21 Nov binary re-run on 2 Dec, four A78C cores | 4 | 41.5 (41.20 to 41.88) | 23.2 (22.57 to 23.28) | Same file as the row above (SHA-256 `60d4d43d...`); median of 6 |
| `llama.cpp` `7fe450e` CPU (measured 2 Oct 2026) | 4 | **49.2** | **20.1** | Older reference, not re-measured on 2 Dec |

A hardware line that fits the 2 Dec rows:

> Hardware: Arduino VENTUNO Q (Qualcomm Dragonwing IQ8, aarch64 Linux 6.8.0-1089-qcom), the four Cortex-A78C cores, which on this boot are CPUs 0-3 (`taskset -c 0-3`; on the 21 Nov boot they were CPUs 0,3,5,7), 4 threads, `Zig 0.17.0`, `ReleaseSafe`, `-Dcpu=baseline+dotprod+sha2`. llama-server and the other Ling demo services stopped, files in the page cache, model open time excluded. v1 and v2 alternated in one session; median of 9 measured repeats (3 processes, each 1 warm-up and 3 measured), range is min to max. Raw receipts in `receipts/v2-20261202/`.

Notes on these rows:

- The bold 21 Nov figures in the README are the mean of 3 repeats (medians 38.24 and 21.35). The 2 Dec figures are medians. 2 Dec means: v1 41.86 / 23.26, v2 43.36 / 23.54 (four A78C); v1 19.43 / 11.28, v2 19.86 / 12.37 (mask 0,3,5,7).
- Gain per process on the four A78C cores, slowest v2 process against fastest v1 process and the reverse: `pp512` +2.4% to +4.5%, `tg128` +0.2% to +1.8%. On mask 0,3,5,7: `pp512` +1.9% to +2.4%, `tg128` +9.4% to +9.9%.
- v2's `pp512` on the four A78C cores moved between processes (medians 43.72, 42.87, 43.48) while v1's did not (41.85, 41.88, 41.86). Repeats inside one process agree to 0.1 tok/s. The slowest v2 process was the first one after llama-server had been restarted and stopped again, when 26% of the v6 cache had to be read back during its warm-up; whether that is the cause is not established.
- The first pair on mask 0-3 (18:50, 18:52) and the other two pairs (19:00 to 19:07) are separated by that restart of the demo services.
- `llama.cpp` was not run today. v2's 43.5 tok/s is below the 2 Oct figure of 49.2, so nothing here shows v2 closing that gap. The two numbers are 2 months apart, and which cores the 2 Oct run used is not known to me.

## What differed from the 21 Nov protocol

1. **Core mask.** 21 Nov: `taskset -c 0,3,5,7`, which on that boot was the four Cortex-A78C cores. Today those are CPUs 0-3. Measured on both `0,3,5,7` and `0-3`.
2. **Kernel and boot.** Today `6.8.0-1089-qcom`, booted about 17:52. The boot running on 21 Nov was `6.8.0-1084-qcom` (booted 18 Nov 18:02). Returning to that numbering needs a reboot, which needs sudo; not done.
3. **llama-server.** Stopped today. On 21 Nov it was running and holding about 5.4 GiB (`"reference_model_resident": true` in `../v1-20261121/provenance.json`); the 21 Nov script stopped only `ventuno-voice.service` and `ling-tensorfold-q4-cache.service`. Today `ling-server.service` (llama-server), `ling-tensorfold-q4-cache.service` and `notes-proxy.service` were stopped; `ventuno-voice.service` is disabled and was not running.
4. **Builds.** Both rebuilt today from clean exports of the pinned base commits plus the recipe patches (`build/BUILD-COMMANDS.txt`). v1 is the one-patch build on `ac4cb4f53`; the 21 Nov binary came from the pre-rebase tree `ab0e78818`. The 27 Nov binaries on the Mac were not used, because nothing ties them to a source tree.
5. **Benchmark program.** `../v2-20261127/ling_card_bench.zig`, unchanged (SHA-256 `a8b72f59...`). It also prints the open time and a logits hash and takes the thread count as an argument. In the control, the v1 build in this program and the 21 Nov binary agree within 1% (41.86 against 41.50, 23.36 against 23.21).
6. **Repeats and statistic.** 21 Nov: one process, 1 warm-up and 3 measured repeats, mean reported, timed from outside between the BEGIN and END lines. Today: 3 processes per build and mask, each 1 warm-up and 3 measured (n=9), order v1 v2 / v2 v1 / v1 v2 with 30 s pauses, median reported, the program's own `tps`.
7. **Cache.** v1 used the existing `.tf_repack8.v5` (not rebuilt, time stamp still 21 Nov 12:36:12). v2 built and used the new `.tf_repack8.v6`.
8. **Load from the measurement itself.** A sampler ran every 5 s on core 6 at nice 19 (core 6 is in neither mask; about 1% of that core). The Mac polled the driver log over ssh about every 15 s; those shells were not pinned.

## Output check

- `logs/fast-hashcheck-v1-vs-v2.log`: `hashcheck.py` from the 27 Nov receipts, `ling-cpu-decode-v1` as base and `ling-cpu-decode-v2` as candidate, `--fast --step-hashes`, 32 steps, under `taskset -c 0,3,5,7`. Last line: `ALL STEP HASHES EQUAL`.
- `logs/step-hashes-p37-t4-v1.log`, `-v2.log`: raw output for the 37-token prompt at 4 threads. Generated tokens and all 32 step hashes are identical; `step-hashes-p37-t4.diff` is empty.
- Every bench log of v1 and v2 prints `logits=9520511401083cd0` for `pp512` and `logits=474158094cef5fe9` for `tg128`.
- This is the first time the comparison ran on the pinned GGUF (SHA-256 `246d67d4...1d7be9` checked before the run, `logs/preflight.log`); on 27 Nov it ran on a locally quantized file.

## Board state

| | |
|---|---|
| Boot | about 17:52, kernel `6.8.0-1089-qcom`; first measurement 18:16, last 19:15 |
| Cores | CPU0-3 Cortex-A78C (CPU0-1 up to 2112 MHz, CPU2-3 up to 2361.6 MHz), CPU4-7 Cortex-A55 (1958.4 MHz) |
| Governors | `schedutil` on CPU0-1 and CPU4-7, `ondemand` on CPU2-3, power profile `balanced`. As found, not changed |
| Frequency | In the v1 and v2 bench processes the clusters in use were at their top frequency for 87 to 99% of the process time (cpufreq `time_in_state`; includes start-up). `scaling_max_freq` stayed at the hardware maximum in all 645 samples, so no thermal capping was seen |
| Temperature, hottest CPU zone | 35.8 to 37.9 C right before each run; peak during runs 40.1 to 41.2 C on mask 0,3,5,7 and 43.8 to 45.7 C on mask 0-3; 37.1 to 40.7 C right after |
| Memory | 15,284 MiB, no swap. 6.1 GiB used with the demo services, 1.2 GiB with them stopped; lowest "available" during the runs 13,728 MiB |
| Other load | Busiest core outside the mask: 2 to 6% (median per run), single 5 s samples up to 50%. `top` before the run: 98.9% idle |
| Still running | Desktop greeter, dockerd with no containers, snapd, fwupd, the Arduino services, pipewire, sshd, and two small system services, `carwatch-chat.service` and `carwatch-obd.service` (2.1 s and 0.7 s of CPU time in 94 minutes of uptime). These two are system units; stopping them needs sudo and they were left alone |

Snapshots: `logs/state-*.txt`, `logs/sampler.log` (every 5 s), `logs/timeline.log` and `logs/cpufreq-time-in-state.log` (before and after every run).

## Services

All three are `systemd --user` units of user `arduino`, so no sudo was needed.

- Stopped 18:16:07, started again 18:53:49. Stopped a second time 18:59:45, started again 19:16:10. The second window exists because the runs on mask 0-3 and the control were added after the first results were in.
- After each restart (`logs/services-after-restore.txt`, `services-after-restore-stage2.txt`): all three `active (running)`, `NRestarts=0`; llama-server `/health` answers `{"status":"ok"}`, `/v1/models` lists the GGUF, a 4-token completion returns HTTP 200; the tensorfold server's `/health` is ok; notes-proxy listens on 8090. Same at 19:22:54 (`logs/final-check-2.txt`).
- The brief named llama-server. `ling-tensorfold-q4-cache.service` and `notes-proxy.service` were stopped as well, because the protocol says "other demo services stopped".
- Seen in passing, nothing changed: `ling-tensorfold-q4-cache.service` starts its server with `taskset -c 0,3,5`. On the current boot that is two fast cores and one slow one.

## Measured and inferred

Measured today on the board: every tok/s and start-up figure above, the hash equality, the model and binary hashes, the core types and frequencies, temperatures, memory, and the service states.

Read from the board's logs, not measured: the core numbering of earlier boots. `/var/log/syslog*` holds the kernel's boot lines with the core type of every CPU (`logs/boot-history-cpu-numbering.txt`). The boot of 18 Nov 18:02 had A78C cores at CPUs 0, 3, 5, 7, and there is no other boot until 27 Nov 22:03.

Inferred:

- **The 21 Nov run used the four A78C cores.** Follows from the boot lines plus the control: the 21 Nov binary gives 41.5 tok/s on four A78C cores and 19.4 on two A78C plus two A55; the 38.4 recorded on 21 Nov fits only the first.
- **What decides the numbering.** In the logs, every `1089` boot has A55 cores at CPUs 5 and 7; `1084` boots from about 16 Nov 15:52 on have A78C there, earlier `1084` boots have A55. So it is not the kernel version alone, and the board has been booted into both kernels in turn. What else changed on 16 Nov I did not find out. A later reboot may change the numbering again.
- **The board is 8 to 9% faster today than on 21 Nov for the same binary on the same four cores** (41.50 / 23.21 against medians 38.24 / 21.35). The difference is measured; the cause is not established. Candidates: llama-server was resident on 21 Nov and stopped today; the kernel differs. Comparing today's v2 with the 21 Nov v1 figure would overstate v2; the same-day v1 row is the valid comparison.
- **Why v2's decode gain is +9.6% on the mixed mask and +0.7% on the fast cores** is not established. It would fit the one-row kernel change helping the A55 cores more, but nothing here tests that.
- **Why the 21 Nov start took about 50 s** is not established. The 21 Nov board receipt shows runs that read about 9 GB from disk with llama-server resident.

## Not done

- No run on the 21 Nov core numbering (needs a reboot).
- `llama.cpp` was not re-measured, so there is still no same-day comparison with it.
- Start-up from disk: v1 and v2 `--verify-cache` once each; "from disk" means evicted from the page cache, not a fresh boot. The `.v6` build time was measured once.
- No start-up or throughput figure with llama-server running.
- Exact mode was not measured (not asked).
- Two CarWatch system services stayed up during the measurement (see "Board state").

## README lines these results touch

No edit was made. Line numbers are those of `README.md` as of 27 Nov (SHA-256 `ad68aabd...`).

| Line | Says now | 2 Dec |
|---:|---|---|
| 3, 83, 130 | whole-model speed and start-up of v2 on the board not measured, v1 one-patch build not re-timed | all three measured |
| 14 | v1 start "about 50 s on the VENTUNO Q" | 7.5 s with files in page cache, 13.7 s from disk, llama-server stopped |
| 19 | first v2 start builds v6 in "about 2 minutes on the board" | 28.4 s (n=1, GGUF in page cache) |
| 72, 75, 78 | `taskset -c 0,3,5,7` in "Run" | on the current boot this picks two slow cores; the fast ones are `0-3`. `grep 'CPU part' /proc/cpuinfo` shows them (`0xd4b` is A78C, `0xd05` is A55) |
| 106 | start-up row, v2 pending | table above |
| 113 | "4 fast cores via `taskset -c 0,3,5,7`" | true for 21 Nov only; hardware line above for 2 Dec |
| 118 | v2 row pending | table above |
| 121 | "v2 has not been shown to close that gap" | still true: 43.5 against 49.2, and not a same-day comparison |

## Files

- `logs/`: raw output of every run, `driver.log` (what ran when), `startup.log`, board snapshots, sampler, service checks.
- `COMMANDS.txt`: the exact commands. `board-scripts/`: the scripts that ran on the board (same SHA-256 as the copies there).
- `binaries.sha256`, `binaries.README.txt`: the five binaries that were run. `build/`: how the four new ones were built and tied to the patches.
- `reference-21nov-from-board/`: the 21 Nov run script and its receipt, copied from the board unchanged.
- `summarize.py`: prints all figures from `logs/`.

## Publication copy

Deployment owner, board address, SSH identity-file name and board home paths were replaced with `OWNER`, `BOARD_ADDRESS`, `BOARD_KEY` and `BOARD_HOME`. The historical scripts are protocol evidence, not installers ready to run with these placeholders. `summarize.py` output is byte-identical before and after this sanitisation; numerical measurements and hashes are unchanged.
