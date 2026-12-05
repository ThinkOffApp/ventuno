# Ling Hexagon prompt prefill recipe for VENTUNO Q

**Approximate output, not an official TensorFold mode.** This external patch adds a command-line experiment to TensorFold's Ling CPU fast mode. Dense prompt projections run through ggml-hexagon on HTP0; routed experts and answer decoding remain on the CPU. This is not a server mode or a replacement for upstream exact inference.

CPU and Hexagon answers differ: the current build's 37-token prompt shared only the first 14 of 32 generated tokens between modes. The full token sequences are in `receipts/summary.json` and the two `ids-*.log` files. Repeatable output within a mode does not establish parity between modes or general answer quality.

## What was measured

The 2 December current-build receipts use four fast cores, CPU affinity `0-3`, four threads, the same Ling Q4_K_M model, and existing services left running. Each phase has four repetitions; repetition 0 is warm-up. Model opening, cache preparation, DSP upload and final logits checks are outside the timed interval. Modes ran consecutively, not randomized; background load differed. These are bounded observations on one board, not a controlled general speed claim.

| Mode | Prompt processing, warm median tok/s | Fixed-input one-row stepping, warm median tok/s |
|---|---:|---:|
| CPU fast, 8-row prompt chunks | 43.59 | 23.69 |
| Hexagon dense prefill, 512-row chunks | 62.89 | 23.61 |

Source: `receipts/ling-htp-current-20261202/receipt.json`, records `cpu8` and `prefill512`; calculations and all repeats in `receipts/summary.json`. The measured prompt ratio is about 1.44x. Hexagon's three warm prompt results were 56.61, 63.15 and 62.89 tok/s; including warm-up gives a four-result median of 59.75, not 62.89. The comparison also changes chunk size, so it does not isolate DSP acceleration from batching.

`pp512` processes a deterministic sequence of 512 token IDs. **`tg128` resets state and steps through 128 fixed input IDs; it is not free-running generated-answer throughput.** There is no established decode gain from prefill offload. Separate free-running 32-token examples are recorded in the `ids-*.log` files; these are correctness observations on one prompt, not a throughput benchmark.

A previous binary's same-day recheck is preserved separately in `receipts/ling-htp-recheck-20261202/`; do not combine its numbers or binary hashes with the current-build results. The `both512` record additionally enables the output head; it is preserved as evidence but is not this recipe's recommended mode.

## Experimental batched multi-stream server (5 December 2026)

![Ling-3.0-tiny on ARM CPU + Hexagon NPU, 5 Dec 2026](card.png)

**Approximate output (Hexagon prompt), local experimental server, not an official TensorFold mode.** A single-process HTTP server (`ling-htp-serve`, patch `patches/0002-ling-batched-decode-htp-serve.mbox`; the measured board binary was built from source commit `09efe5392` atop `c35d99169`, and applying 0001 then 0002 to `BASE_COMMIT` gives exactly that source tree) adds batched multi-stream CPU decode (`decodeBatch`, verified byte-exact against serial `Session.step` across 4 streams in `zig build test-ling-cpu-host`) paired with Hexagon HTP0 512-token dense prompt prefill on the four fast cores (`0-3`, serialized per phase with `--serialize-pd`). Running prefill's CPU MoE layers on the four little cores (`4-7`) throttled prefill to 9.6 tok/s, so keeping both HTP0 prefill and batched CPU decode on the four fast cores was the fastest layout.

Measured 5 December 2026 on VENTUNO Q (`Ling-3.0-tiny-Q4_K_M.gguf`, 512-token prompt + 64 free-running greedy tokens per stream, warm-up excluded, existing board services left running). Source receipt: `receipts/ling-htp-serve-20261205/results.json`.

| Mode & concurrent streams | Prompt read tok/s (vs 2 Dec CPU 43.6) | Batched decode, est. tok/s (vs 2 Dec HTP 23.6*) | Total tok/s P+D (vs CPU batched) | CPU-only batched total tok/s | Wall time (s) |
|---|---:|---:|---:|---:|---:|
| 2 Dec CLI baseline (1 stream) | 43.6 CPU / 62.9 HTP | 23.7 CPU / 23.6 HTP* | -- | -- | -- |
| Batched HTP server, 1 stream | 54.4 (+24.8%) | 21.3 (-9.7%) | 46.5 (+20.9%) | 38.5 | 12.4 |
| Batched HTP server, 2 streams | 61.8 (+41.7%) | 26.3 (+11.4%) | 53.9 (+35.7%) | 39.7 | 21.4 |
| Batched HTP server, 4 streams | 61.4 (+40.8%) | 29.1 (+23.3%) | 54.9 (+34.9%) | 40.7 | 42.0 |
| Batched HTP server, 8 streams | 61.0 (+39.9%) | 31.5 (+33.5%) | 55.5 (+35.6%) | 40.9 | 83.1 |

- **Decode is estimated:** wall time minus the summed prompt time, not a separate decode timer.
- **Decode scaling:** against the 1-stream free-running server decode (21.3 tok/s), batched CPU decode scales +23.5% (2 streams), +36.6% (4 streams), and +47.9% (8 streams). Against the 2 December CLI fixed-input decode (23.6 tok/s), 8-stream batched decode is +33.5%.
- **Multi-process comparison:** at 4 concurrent streams, single-process batching reaches 54.9 tok/s (42.0 s) vs 11.6 tok/s (234.6 s) for 4 separate HTP processes (~4.7x throughput, eliminating CPU thread contention).
- **Greedy parity (approximation visible):** on the 512-token prompt (64 generated tokens, 1 stream), CPU-only and Hexagon shared 4 of 64 exact tokens (`first_diff_idx = 2`). First 16 token IDs:
  - CPU: `[220, 1400, 561, 3267, 22131, 220, 297, 3793, 268, 11899, 300, 3507, 11, 198, 457, 6765]`
  - HTP: `[220, 1400, 301, 1671, 880, 901, 560, 10761, 268, 2056, 3817, 268, 1853, 5206, 198, 457]`
- **10-question real-prompt check (`receipts/ling-htp-serve-20261205/qa10.json`):** 10 diverse questions (math, coding, science, history, logic, hardware, summarization; 36 to 67 prompt tokens each so HTP0 ran on every prompt; 64 greedy tokens generated, no EOS stop). Result: 4/10 were 64/64 bit-identical (`math_1`, `science_1`, `science_2`, `history_1`), 1/10 (`summary_1`) was 47/47 identical through `<|role_end|><|endoftext|>`, 4/10 (`code_1` 63/64, `logic_1` 57/64, `math_2` 40/64, `code_2` 36/64) had minor phrasing differences, and 1/10 (`hw_1`, 4/64) rephrased cleanly from token 4. Every answer is cut off at 64 tokens, so most are unfinished; none were broken in either mode. This shows no quality regression on these prompts and does not establish higher quality than CPU.
- **Build and run** (after `git am` of 0001 as below, also apply `git am "$RECIPE/patches/0002-ling-batched-decode-htp-serve.mbox"`; the server binary built here is not separately runtime-qualified):
  ```sh
  zig build tf-ling-htp-serve -Dtarget=aarch64-linux-gnu -Dcpu=baseline+dotprod+sha2
  export LD_LIBRARY_PATH="$RUNTIME_DIR:$RUNTIME_PARENT${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  # Hexagon HTP0 prefill + batched CPU decode on fast cores
  ./ling-htp-serve --port=8099 --fast --max-batch=8 --max-ctx=2048 \
    --htp-prefill="$RUNTIME_DIR" --htp-min-rows=32 --chunk=512 \
    --decode-cores=0,1,2,3 --prefill-cores=0,1,2,3 --serialize-pd "$MODEL"
  # CPU-only batched baseline
  ./ling-htp-serve --port=8099 --fast --max-batch=8 --max-ctx=2048 \
    --chunk=64 --decode-cores=0,1,2,3 --prefill-cores=0,1,2,3 --serialize-pd "$MODEL"
  ```

## Source and dependencies

- Base: [ashhart/TensorFold](https://github.com/ashhart/TensorFold), commit `f7317a22747bd1eac009d31ea8c76d03f6cd5efc`, also recorded in `BASE_COMMIT`.
- Patch mailbox: `patches/0001-ling-fast-hexagon-prefill.mbox`; includes CPU fast mode v2, the experimental bridge, tool adaptation, and the benchmark-only top commit. Source endpoint: `cd5d889ea`; resulting tree: `de97cd387eb2e67d11493eb06294ff662a11a038`. The measured board binaries were built from the original history ending at `c35d99169` (tree `55064ca555e3d6c3ded86b21f78329b929a4ed33`); this mailbox ends at a reworded copy of that commit whose only differences are three label strings (the commit subject, one build step description and one file header comment) and the sentence in its commit message that counts the harness file's changes.
- **Harness decision:** the benchmark harness commit (the top commit) is included with the owner's agreement. It was originally kept out of pull requests. It is included because the published timing protocol requires its exact `pp512`/`tg128` harness. Removing it would leave the figures without their executable measurement source. It adds a separate build target, not a server integration.
- TensorFold and these changes: Apache-2.0; see `LICENSE` and `NOTICE`. CPU repack code preserves llama.cpp's MIT attribution.
- Runtime acquired separately: [Qualcomm GenieX v0.9.3 release](https://github.com/qualcomm/GenieX/releases/tag/v0.9.3), Linux ARM64 package `geniex-cli-linux-arm64-v0.9.3.tar.gz` and its matching checksum. The bridge expects `libggml-base.so`, `libggml.so`, `libggml-hexagon.so` and the accompanying DSP/runtime dependencies. Retain the package layout and obtain the compatible board FastRPC driver/permissions through the board's supported software stack. A CPU-only package is insufficient.
- GenieX source is BSD-3-Clause ([pinned licence](https://github.com/qualcomm/GenieX/blob/v0.9.3/LICENSE), archived in `receipts/geniex-license.txt`); llama.cpp/ggml source is MIT. **Redistribution terms for every bundled Qualcomm DSP/QAIRT/driver binary have not been independently established.** This recipe ships no runtime libraries, SDK or model. BSD licensing of GenieX source does not establish licensing of all dependencies. Exact ABI compatibility with other runtime versions is unverified. The three measured library hashes are in each receipt.
- Model: [inclusionAI/Ling-3.0-tiny-GGUF](https://huggingface.co/inclusionAI/Ling-3.0-tiny-GGUF), revision `01b850e29ed5b44e2b810160ff980a9bb353296f`, file `Ling-3.0-tiny-Q4_K_M.gguf`, expected SHA-256 `246d67d45f5b0c7447ca0ce0bdb8b46b8a47b593c5068635dc16422c051d7be9`. This expected identity comes from the earlier CPU recipe; this recipe did not rehash the board model.
- Upstream [Hexagon series #5275](https://github.com/ashhart/TensorFold/issues/5275) by tgerighty is separate work. This experimental bridge is not that series, nor a claim that upstream has accepted this approximate mode.

## Apply and cross-build

Set `RECIPE` to this recipe directory, then run in a fresh checkout. Compiler: Zig 0.17.0.

```sh
git clone https://github.com/ashhart/TensorFold.git tensorfold-ling-hexagon
cd tensorfold-ling-hexagon
git checkout f7317a22747bd1eac009d31ea8c76d03f6cd5efc
git am "$RECIPE/patches/0001-ling-fast-hexagon-prefill.mbox"
zig build tf-ling-cpu-decode tf-ling-htp-card-bench \
  -Dtarget=aarch64-linux-gnu -Dcpu=baseline+dotprod+sha2 --summary all
```

Outputs: `zig-out/bin/ling-cpu-decode` and `zig-out/bin/ling-htp-card-bench`, ReleaseSafe. Fresh local `git am` and both cross-builds passed; the applied source tree matches the recipe endpoint's tree. The host CPU suite also passed 88/88 tests. See `receipts/patch-apply.log`, `receipts/cross-build.json` and `receipts/host-tests.json`. Newly cross-built binary hashes differ from the previously measured binaries; no runtime qualification of these new binaries is claimed.

Download weights separately with `hf download inclusionAI/Ling-3.0-tiny-GGUF Ling-3.0-tiny-Q4_K_M.gguf --revision 01b850e29ed5b44e2b810160ff980a9bb353296f --local-dir models` and verify their SHA-256. Transfer binaries to a compatible board without replacing a running service.

## Run with token IDs

Set `MODEL` to the GGUF, `RUNTIME_DIR` to the directory containing the ggml libraries, and `RUNTIME_PARENT` to its package parent containing dependencies. Set `PROMPT_IDS` to comma-separated Ling tokenizer IDs. CPU affinity `0-3` describes the measured boot only: identify the four fast cores on your own board first and set `FAST_CORES` accordingly.

```sh
export LD_LIBRARY_PATH="$RUNTIME_DIR:$RUNTIME_PARENT${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# CPU control
taskset -c "$FAST_CORES" ./ling-cpu-decode --fast "$MODEL" "$PROMPT_IDS" 32 4
# Experimental dense prompt prefill; experts/head remain on CPU
taskset -c "$FAST_CORES" ./ling-cpu-decode --fast --chunk=512 \
  --htp-prefill="$RUNTIME_DIR" "$MODEL" "$PROMPT_IDS" 32 4
```

The default minimum is 32 rows per eligible call. Shorter prompts/tails skip DSP compute, **but the tool still opens/uploads the offload weights before processing the prompt**. Short questions therefore gain nothing and can pay setup cost. `--fast` also uses the sampled CPU repack-cache check; it is approximate and does not hash every cache byte on every open. These flags are opt-in.

The optional `scripts/ling-hexagon-ask.py` wraps a question into Ling's chat template, asks a separately configured tokenizer API for IDs, runs the CLI, then detokenizes the generated IDs. It requires a working compatible service exposing `/tokenize` and `/detokenize`; it does not start one or install a model. Set `LING_TOOL`, `LING_MODEL`, `LING_RUNTIME_DIR`, `LING_TOKENIZER_URL`, and `LING_FAST_CORES` explicitly, then:

```sh
python3 "$RECIPE/scripts/ling-hexagon-ask.py" --tokens 64 'Explain this circuit.'
python3 "$RECIPE/scripts/ling-hexagon-ask.py" --cpu --tokens 64 'Explain this circuit.'
```

The wrapper is adapted from the board's existing tool with deployment paths removed. Its syntax is checked; the adapted wrapper has not been run against the board or a tokenizer service in this recipe.

## Reproduce the timing protocol

After building, use the same runtime environment as above:

```sh
taskset -c "$FAST_CORES" ./ling-htp-card-bench "$MODEL" cpu8 "$RUNTIME_DIR"
taskset -c "$FAST_CORES" ./ling-htp-card-bench "$MODEL" prefill512 "$RUNTIME_DIR"
```

Use the harness's `END` times and discard repetition 0 for the warm median. `CHECK` validates finite logits and prints a final-row hash after each timed interval; it is not a full-trajectory or cross-mode exactness check. These commands are supplied for reproduction; no new board benchmark was run while preparing this recipe.

## Verification limits

On this current build we have not qualified `head8`, `cpu512`, `experts6`, expert-layer offload, standalone `--htp-head`, `--verify-cache`, `--smaps`, or the layer benchmark. Their source/flags exist; older experiments and `both512` do not qualify them individually here. There is no always-on Hexagon server, short-question speedup, CPU/Hexagon exactness, new-binary board runtime test, broad quality evaluation, or redistribution approval for proprietary dependencies claimed.

Receipts are copied from existing board files. Deployment paths are replaced with `RUN_DIR`, `RUNTIME_DIR`, `USER_DIR` and `MODEL.gguf`; timing values, token IDs and hashes are preserved. Historical `recheck.py` files are evidence of the original protocol, not ready-to-run installers. Only local patch application, source inspection, cross-builds and receipt analysis were performed for this recipe.
