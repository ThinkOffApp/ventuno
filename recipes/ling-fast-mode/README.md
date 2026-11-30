# Ling-3.0-tiny ARM CPU Fast Mode Recipe, v2 (for TensorFold)

**Whole-model speed of v2 on the board is NOT measured yet.** The whole-model figures below are v1's, from 21 November 2026 (see "What is and is not measured").

**Important: this is NOT exact output and NOT an official TensorFold mode.**
The `--fast` mode in this patch quantizes activations to 8-bit integers for ARM SDOT (`asimddp`) and uses a fast attention path that rounds at the BF16 boundary. Its output tokens can differ from upstream TensorFold's exact mode. Upstream [ashhart/TensorFold](https://github.com/ashhart/TensorFold) accepts only bit-exact modes, so the exact ARM CPU decoder lives upstream while `--fast` stays here as an external patch recipe.

All figures below are for **our fast mode on top of TensorFold**, not upstream TensorFold figures.

## What changed since v1

v2 is v1 plus three changes. None of them changes fast-mode output: on the same GGUF, every step's full-logits hash (`--step-hashes`) of v2 equals v1's for prompts of 5, 37 and 130 tokens at 1, 2, 4 and 8 threads.

1. **Start-up no longer hashes 9.6 GB.** v1 hashed the whole GGUF and the whole cache on every `--fast` start (about 50 s on the VENTUNO Q, an observation with no raw log kept). v2 checks file size, inode, mtime and ctime, and a sampled SHA-256 of each file: its length, its head (the GGUF's metadata and tensor table; the cache's entry table) and 256 blocks of 64 KiB spread evenly up to the last byte. `--verify-cache` checks every byte, as v1 always did. The cache is synced to disk before it is renamed into place.
   - **What the sampled check does not cover:** it hashes about 16 MiB of each 4.8 GB file (256 blocks of 64 KiB, plus the head). Silent bit rot or bad blocks anywhere in the other 99.7% go unnoticed until `--verify-cache` is run, and so does a deliberate edit that keeps size, inode, mtime and ctime and avoids the sampled bytes. This matters most on small boards with SD cards, eMMC or removable drives, where such damage is likeliest. The result would be wrong weights, so wrong tokens, not out-of-bounds reads: all offsets and lengths come from tables that are hashed in full. Run with `--verify-cache` after a crash, a power loss, a disk error, on a schedule if the storage is not trusted, or when in doubt.
   - The amount sampled is fixed by the program, not read from the cache: a cache whose header names any other sampling is rebuilt.
   - The cache file is synced before the rename, but its directory is not synced after it (Zig 0.17's `std.Io.Dir` has no sync). After a power loss right after the first build the cache may be missing and is then built again; it is not left half-written under its final name.
   - `--verify-cache` without `--fast` is refused with a message, since exact mode has no cache to check.
   - Cache layout is now v6 (`.tf_repack8.v6`). A v5 cache is ignored and can be deleted; the first v2 start builds the v6 file once (about 2 minutes on the board, as before).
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

```bash
# Exact mode (default, bit-identical to scalar reference, opens in <1 s)
taskset -c 0,3,5,7 ./ling-cpu-decode ~/models/Ling-3.0-tiny-Q4_K_M.gguf "$PROMPT_IDS" 32 4

# Fast mode (approximate SDOT; the first run builds .tf_repack8.v6 beside the GGUF)
taskset -c 0,3,5,7 ./ling-cpu-decode --fast ~/models/Ling-3.0-tiny-Q4_K_M.gguf "$PROMPT_IDS" 32 4

# Fast mode, every byte of the GGUF and the cache hashed first (what v1 did on every start)
taskset -c 0,3,5,7 ./ling-cpu-decode --fast --verify-cache ~/models/Ling-3.0-tiny-Q4_K_M.gguf "$PROMPT_IDS" 32 4
```

## What is and is not measured

On 27 Nov 2026 the model file was not readable on the board, so **no whole-model run was possible on the VENTUNO Q**. v2's `pp512`, `tg128` and start-up on the board, and the re-timing of the v1 one-patch build, are **not measured, pending**. `receipts/v2-20261127/ling_card_bench.zig` is the benchmark that will be used (same protocol as the 21 Nov receipts).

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
| Arduino VENTUNO Q (21 Nov, v1 only) | about 50 s | not measured, pending | not measured, pending |
| Apple M5 Max, warm page cache (27 Nov) | 3.8 to 8.5 s | 0.02 to 0.06 s | 3.9 to 9.4 s |

The Mac runs used a Q4_K_M file quantized locally from the BF16 weights (same size and tensor kinds as the published GGUF, different bytes), because the published file was not at hand. Another program was loading the Mac during some of these runs, which is why the ranges are wide; the Mac figures show the order of magnitude only. No raw logs were kept for any start-up time in this table, so treat them as observations, not receipts. No whole-model fast-mode throughput from the Mac is reported: those runs were disturbed and are not results.

### Whole model, Arduino VENTUNO Q, v1 build, 21 Nov 2026 (unchanged from the v1 recipe)

Hardware: Arduino VENTUNO Q (Qualcomm Dragonwing IQ8, aarch64 Linux, 4 fast cores via `taskset -c 0,3,5,7`, 4 threads, `Zig 0.17.0`, `ReleaseSafe`, `-Dcpu=baseline+dotprod+sha2`). Other demo services stopped, warm cache, model open time excluded. Raw receipts in `receipts/v1-20261121/`.

| Engine / Mode | Threads | Prompt `pp512` (tok/s) | Decode `tg128` (tok/s) | Notes |
|---|---:|---:|---:|---|
| v1 `--fast` (measured 21 Nov 2026) | 4 | **38.4** (38.11 to 38.96) | **21.2** (20.78 to 21.59) | Approximate SDOT, cache v5, pre-rebase `ab0e78818` |
| v2 `--fast` | 4 | not measured, pending | not measured, pending | Same output as v1; kernels above |
| `llama.cpp` `7fe450e` CPU (measured 2 Oct 2026) | 4 | **49.2** | **20.1** | Older reference, not a same-day comparison; receipt in this repo: [`results/ventuno/results-ventuno-dotprod/`](../../results/ventuno/results-ventuno-dotprod/) |

`tg128` here feeds 128 fixed random token ids, one per step from a reset state (see `receipts/v1-20261121/provenance.json`): it measures decode speed, not autoregressive generation of an answer.

`llama.cpp`'s prompt speed (49.2 tok/s) is faster than v1's (38.4 tok/s) on this board. v2 has not been shown to close that gap.

### Fast against exact

v1's README reported 3 of 32 positions differing under a forced-input check on the published GGUF. On 27 Nov, free-running greedy decode (each mode feeds on its own tokens, so one early difference shifts everything after it) on the locally quantized file gave, of the first 32 tokens: 30 different for a 5-token prompt (first at position 0), 28 for the 37-token prompt (first at 4), 23 for a 130-token random prompt (first at 9). v1 and v2 give the same tokens and the same logits hashes, so v2 is neither better nor worse than v1 here. Log: `receipts/v2-20261127/mac-fast-vs-exact-greedy.log`, `mac-fast-hashcheck.log`.

## Known Limits & Not Verified

- Draft local recipe only (not published).
- v2's whole-model speed and start-up on the VENTUNO Q are not measured (pending); the v1 one-patch build has still not been re-timed there either.
- The 27 Nov checks ran on a locally quantized Q4_K_M file, not on the pinned GGUF.
- No tokenizer, HTTP server, or sampling in `ling-cpu-decode` (takes comma-separated token IDs, greedy decode only).
- Fast mode is not benchmarked on x86_64; Apple Silicon was used for correctness checks only.
