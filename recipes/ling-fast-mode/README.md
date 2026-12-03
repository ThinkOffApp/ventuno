# Ling-3.0-tiny ARM CPU Fast Mode Recipe, v2 (for TensorFold)

**Whole-model v2 measurements are available from 2 December 2026.** On the four fast cores, v2 processes prompts at 43.5 tok/s against v1's 41.9, with no decode gain to claim; warm start-up is 0.08 s against 7.5 s. Conditions and raw receipts are below.

**Important: this is NOT exact output and NOT an official TensorFold mode.**
The `--fast` mode in this patch quantizes activations to 8-bit integers for ARM SDOT (`asimddp`) and uses a fast attention path that rounds at the BF16 boundary. Its output tokens can differ from upstream TensorFold's exact mode. Upstream [ashhart/TensorFold](https://github.com/ashhart/TensorFold) accepts only bit-exact modes, so the exact ARM CPU decoder lives upstream while `--fast` stays here as an external patch recipe.

All figures below are for **our fast mode on top of TensorFold**, not upstream TensorFold figures.

## What changed since v1

v2 is v1 plus three changes. None of them changes fast-mode output: on the same GGUF, every step's full-logits hash (`--step-hashes`) of v2 equals v1's for prompts of 5, 37 and 130 tokens at 1, 2, 4 and 8 threads.

1. **Start-up no longer hashes 9.6 GB.** v1 hashed the whole GGUF and the whole cache on every `--fast` start (7.5 s with files in the page cache and 13.7 s from disk on 2 Dec; the earlier about-50-second observation, with no raw log kept, was not reproduced). v2 checks file size, inode, mtime and ctime, and a sampled SHA-256 of each file: its length, its head (the GGUF's metadata and tensor table; the cache's entry table) and 256 blocks of 64 KiB spread evenly up to the last byte. `--verify-cache` checks every byte, as v1 always did. The cache is synced to disk before it is renamed into place.
   - **What the sampled check does not cover:** it hashes about 16 MiB of each 4.8 GB file (256 blocks of 64 KiB, plus the head). Silent bit rot or bad blocks anywhere in the other 99.7% go unnoticed until `--verify-cache` is run, and so does a deliberate edit that keeps size, inode, mtime and ctime and avoids the sampled bytes. This matters most on small boards with SD cards, eMMC or removable drives, where such damage is likeliest. The result would be wrong weights, so wrong tokens, not out-of-bounds reads: all offsets and lengths come from tables that are hashed in full. Run with `--verify-cache` after a crash, a power loss, a disk error, on a schedule if the storage is not trusted, or when in doubt.
   - The amount sampled is fixed by the program, not read from the cache: a cache whose header names any other sampling is rebuilt.
   - The cache file is synced before the rename, but its directory is not synced after it (Zig 0.17's `std.Io.Dir` has no sync). After a power loss right after the first build the cache may be missing and is then built again; it is not left half-written under its final name.
   - `--verify-cache` without `--fast` is refused with a message, since exact mode has no cache to check.
   - Cache layout is now v6 (`.tf_repack8.v6`). A v5 cache is ignored and can be deleted; the first v2 start builds the v6 file once (28.4 s on 2 Dec, n=1, with the GGUF already in the page cache).
   - The first tokens after a cold start now pay for reading the pages they touch; v1 paid for all pages before the first token.
2. **One-row block dots** (decode) keep four partial integer sums in place of one chain of 8 (Q4_K) or 16 (Q6_K) multiply-adds.
3. **Two or three leftover prompt rows** (a routed expert shared by 2 or 3 rows of a chunk, or a prompt tail) share one unpack of each tile; v1 ran them one row at a time.

## Attribution & License

- **This recipe and patch:** Apache-2.0 (see [LICENSE](LICENSE) and [NOTICE](NOTICE)).
- **Upstream engine:** [TensorFold](https://github.com/ashhart/TensorFold) by Ash Hart ([@ashhart](https://github.com/ashhart)), Apache-2.0.
- **8-row Q4_K / Q6_K SDOT repack kernels:** derived from [llama.cpp](https://github.com/ggml-org/llama.cpp)'s ARM repack layout and inner loop (MIT; attribution header preserved in `zig/src/families/ling/cpu_gguf_repack8.zig`).
- **Model:** [inclusionAI/Ling-3.0-tiny-GGUF](https://huggingface.co/inclusionAI/Ling-3.0-tiny-GGUF) (`Ling-3.0-tiny-Q4_K_M.gguf`, 4,823,894,944 bytes, SHA-256 `246d67d45f5b0c7447ca0ce0bdb8b46b8a47b593c5068635dc16422c051d7be9`).

## Pinned Base & Patch

- **Upstream repository:** `https://github.com/ashhart/TensorFold`
- **Pinned base commit:** `c464c9128b857ccc02f072c3a75c16bae2f54f4f` (upstream `main` on 27 Nov 2026). The patch also applies on v1's base `ac4cb4f538f2d2f194c3872ca5594770fd793cf2`: no Ling file differs between the two.
- **Patch:** `patches/0001-ling-cpu-add-opt-in-fast-sdot-mode.patch` (1 patch, `--fast` mode only; exact mode stays the default and unchanged).
- **Compiler:** Zig `0.17.0`
- **Verification on `c464c9128`:** `git am` applies cleanly; `zig build test-ling-cpu-host -Dcpu=apple_m1` passes (80 tests); `zig build tf-ling-cpu-decode -Dtarget=aarch64-linux-gnu -Dcpu=baseline+dotprod+sha2` and the same without `-Dcpu` cross-compile cleanly. Run `zig build` from the repository root.

## Reproduce

### 1. Apply the patch to a fresh TensorFold checkout

```bash
git clone https://github.com/ashhart/TensorFold.git tensorfold-ling-fast
cd tensorfold-ling-fast
git checkout c464c9128b857ccc02f072c3a75c16bae2f54f4f
git am /path/to/ventuno/recipes/ling-fast-mode/patches/0001-ling-cpu-add-opt-in-fast-sdot-mode.patch
```

### 2. Download the pinned GGUF

```bash
hf download inclusionAI/Ling-3.0-tiny-GGUF Ling-3.0-tiny-Q4_K_M.gguf \
  --revision 01b850e29ed5b44e2b810160ff980a9bb353296f \
  --local-dir ~/models
```

### 3. Build (with Zig 0.17.0)

```bash
zig build tf-ling-cpu-decode \
  -Dtarget=aarch64-linux-gnu \
  -Dcpu=baseline+dotprod+sha2
```

Binary output: `zig-out/bin/ling-cpu-decode` (built `ReleaseSafe`; use `-Dtarget=aarch64-linux-musl` for a static binary). Without `+dotprod`, the build is exact-only and `--fast` refuses to run.

### 4. Run

Set `FAST_CORES` to the four fast cores on the current boot. On the measured 2 Dec boot it was `0-3`; the older `0,3,5,7` mask then selected two fast and two slow cores. Check `/proc/cpuinfo` (`CPU part` `0xd4b` is Cortex-A78C, `0xd05` is Cortex-A55) after a reboot instead of assuming the numbering stays fixed.

```bash
FAST_CORES=0-3 # verify on your current boot as described above

# Exact mode (default, bit-identical to scalar reference, opens in <1 s)
taskset -c "$FAST_CORES" ./ling-cpu-decode ~/models/Ling-3.0-tiny-Q4_K_M.gguf "$PROMPT_IDS" 32 4

# Fast mode (approximate SDOT; the first run builds .tf_repack8.v6 beside the GGUF)
taskset -c "$FAST_CORES" ./ling-cpu-decode --fast ~/models/Ling-3.0-tiny-Q4_K_M.gguf "$PROMPT_IDS" 32 4

# Fast mode, every byte of the GGUF and the cache hashed first (what v1 did on every start)
taskset -c "$FAST_CORES" ./ling-cpu-decode --fast --verify-cache ~/models/Ling-3.0-tiny-Q4_K_M.gguf "$PROMPT_IDS" 32 4
```

## What is and is not measured

On 2 Dec 2026, v1 and v2 were measured on the board with the pinned GGUF, including start-up, whole-model `pp512` and `tg128`, both core masks and a re-run of the 21 Nov binary as a control. Raw receipts and the calculation script are in [`receipts/v2-20261202/`](receipts/v2-20261202/); run `python3 receipts/v2-20261202/summarize.py` to reproduce the figures. The 27 Nov board results below are kernel-only measurements; no whole-model run was possible there that day.

What was measured on the board on 27 Nov is the kernels alone, on one Cortex-A78 core, with a synthetic tensor.

### Kernels, Arduino VENTUNO Q, core 3 (Cortex-A78, 2.36 GHz), 27 Nov 2026

Synthetic 2048 x 1536 tensor, best of 15 calls, one thread, ns per weight per row; v1 and v2 give the same output bytes. Raw log: `receipts/v2-20261127/board-microbench-20261127.log` (two alternating runs each; they agree within 1%).

| Rows in the call | Q4_K v1 | Q4_K v2 | Q6_K v1 | Q6_K v2 |
|---:|---:|---:|---:|---:|
| 1 (decode) | 0.0762 | 0.0729 (-4%) | 0.1326 | 0.1286 (-3%) |
| 2 | 0.0713 | 0.0528 (-26%) | 0.1207 | 0.0816 (-32%) |
| 3 | 0.0711 | 0.0513 (-28%) | 0.1228 | 0.0728 (-41%) |
| 4 | 0.0453 | 0.0453 | 0.0668 | 0.0637 (-5%) |
| 6 | 0.0549 | 0.0479 (-13%) | 0.0855 | 0.0703 (-18%) |
| 8 (prompt chunk) | 0.0465 | 0.0463 | 0.0672 | 0.0641 (-5%) |

These are kernel times, not tokens per second. A prompt chunk of 8 rows uses the 8-row figure for attention and shared projections, and the 1- to 8-row figures for routed experts (in 512-token prompts an expert read serves 2.2 rows on average). No whole-model gain is claimed from this table.

### Start-up

| Machine | v1 (`--fast`) | v2 (`--fast`) | v2 (`--fast --verify-cache`) |
|---|---:|---:|---:|
| Arduino VENTUNO Q, 2 Dec, files in page cache | 7.5 s (7.46 to 8.26, n=6) | 0.08 s (0.075 to 0.155, n=11) | 7.6 s (7.46 to 10.57, n=6) |
| Arduino VENTUNO Q, 2 Dec, files evicted from page cache first | 13.7 s (n=1) | 0.69 s (0.665 to 0.707, n=3) | 13.6 s (n=1) |
| Arduino VENTUNO Q (21 Nov, v1 only) | about 50 s (not reproduced on 2 Dec) | not measured that day | not measured that day |
| Apple M5 Max, warm page cache (27 Nov) | 3.8 to 8.5 s | 0.02 to 0.06 s | 3.9 to 9.4 s |

The Mac runs used a Q4_K_M file quantized locally from the BF16 weights (same size and tensor kinds as the published GGUF, different bytes), because the published file was not at hand. Another program was loading the Mac during some of these runs, which is why the ranges are wide; the Mac figures show the order of magnitude only. The 21 Nov and Mac start-up figures have no raw logs and remain observations; the 2 Dec rows have raw logs in `receipts/v2-20261202/logs/startup.log`. No whole-model fast-mode throughput from the Mac is reported: those runs were disturbed and are not results.

The 2 Dec start-up interval includes opening the file, the fast-mode cache check and session creation, with four threads; rows show median (min to max). Files were checked with `mincore` before each start. The page-cache rows pool both core masks; the from-disk rows used `0,3,5,7` only and evicted files with `posix_fadvise(DONTNEED)`, not a cold boot. The about-50-second v1 start was not reproduced: it was 7.5 s warm and 13.7 s from disk with llama-server stopped. The first v2 start, which built the v6 cache, took 28.4 s (n=1, GGUF already in memory); a cold v2 start defers file reads to the first prompt. No start-up result with llama-server running was measured on 2 Dec.

### Whole model, Arduino VENTUNO Q, 21 Nov and 2 Dec 2026

2 Dec hardware: Arduino VENTUNO Q (Qualcomm Dragonwing IQ8, aarch64 Linux `6.8.0-1089-qcom`), four Cortex-A78C cores, CPUs 0-3 on that boot (`taskset -c 0-3`), 4 threads, `Zig 0.17.0`, `ReleaseSafe`, `-Dcpu=baseline+dotprod+sha2`. llama-server and the other Ling demo services were stopped, files were in the page cache and model open time was excluded. v1 and v2 alternated in one session: 3 processes each, each with 1 warm-up and 3 measured repeats; medians of 9, with min-to-max ranges. The literal old mask `0,3,5,7` was also measured; on this boot it selected two A78C and two A55 cores.

The 21 Nov row is retained from `receipts/v1-20261121/`, a mean of 3 measured repeats, rather than a median. Its `0,3,5,7` mask corresponded to the four fast cores according to the historical boot logs; llama-server remained resident then. Re-running that same binary on 2 Dec with demo services stopped gave 41.5 / 23.2, so the difference between days cannot be credited to v2. The conditions changed; their individual contributions are not established.

| Engine / Mode | Threads | Prompt `pp512` (tok/s) | Decode `tg128` (tok/s) | Notes |
|---|---:|---:|---:|---|
| v1 `--fast` (measured 21 Nov 2026) | 4 | **38.4** (38.11 to 38.96) | **21.2** (20.78 to 21.59) | Approximate SDOT, cache v5, pre-rebase `ab0e78818` |
| v1 `--fast` (2 Dec 2026, four A78C cores) | 4 | **41.9** (41.85 to 41.90) | **23.4** (22.69 to 23.38) | One-patch build on `ac4cb4f53`, cache v5; median of 9 |
| v2 `--fast` (2 Dec 2026, four A78C cores, same session) | 4 | **43.5** (42.86 to 43.74) | **23.5** (23.41 to 23.70) | Cache v6; same logits hashes as v1; median of 9 |
| v1 `--fast` (2 Dec 2026, `taskset -c 0,3,5,7` = 2 A78C + 2 A55 on that boot) | 4 | 19.4 (19.41 to 19.46) | 11.3 (11.25 to 11.30) | Median of 9 |
| v2 `--fast` (2 Dec 2026, `taskset -c 0,3,5,7` = 2 A78C + 2 A55 on that boot) | 4 | 19.9 (19.83 to 19.89) | 12.4 (12.34 to 12.40) | Median of 9 |
| Control: the 21 Nov binary re-run on 2 Dec, four A78C cores | 4 | 41.5 (41.20 to 41.88) | 23.2 (22.57 to 23.28) | Same binary as the 21 Nov row (SHA-256 `60d4d43d...`); median of 6 |
| `llama.cpp` `7fe450e` CPU (measured 2 Oct 2026) | 4 | **49.2** | **20.1** | Older reference, not re-measured on 2 Dec; receipt in this repo: [`results/ventuno/results-ventuno-dotprod/`](../../results/ventuno/results-ventuno-dotprod/) |

`tg128` here feeds 128 fixed random token ids, one per step from a reset state (see `receipts/v1-20261121/provenance.json`): it measures decode speed, not autoregressive generation of an answer.

On the four fast cores, v2's prompt rate is +3.9% against the same-day v1, while its decode difference is +0.7%, smaller than the spread between v2 processes: there is no decode gain to claim on these cores. v2's 43.5 tok/s is still below `llama.cpp`'s 49.2 from 2 Oct, which was not re-measured on 2 Dec; these results do not establish that it has closed that gap. All 12 v1/v2 benchmark processes had matching final-logits hashes for each phase, and the pinned-GGUF step-hash checks also matched between v1 and v2 (see the receipt summary).

### Fast against exact

v1's README reported 3 of 32 positions differing under a forced-input check on the published GGUF. On 27 Nov, free-running greedy decode (each mode feeds on its own tokens, so one early difference shifts everything after it) on the locally quantized file gave, of the first 32 tokens: 30 different for a 5-token prompt (first at position 0), 28 for the 37-token prompt (first at 4), 23 for a 130-token random prompt (first at 9). v1 and v2 give the same tokens and the same logits hashes, so v2 is neither better nor worse than v1 here. Log: `receipts/v2-20261127/mac-fast-vs-exact-greedy.log`, `mac-fast-hashcheck.log`.

## Known Limits & Not Verified

- The 2 Dec results cover one board with demo services stopped, not its normal resident-server workload; the from-disk v1/verify starts and first v6 cache build each have n=1. There is no same-day `llama.cpp` comparison.
- The 27 Nov checks ran on a locally quantized Q4_K_M file, not on the pinned GGUF.
- No tokenizer, HTTP server, or sampling in `ling-cpu-decode` (takes comma-separated token IDs, greedy decode only).
- Fast mode is not benchmarked on x86_64; Apple Silicon was used for correctness checks only.
