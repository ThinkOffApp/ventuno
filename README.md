# Local LLMs on the Arduino VENTUNO Q NPU

![Results: VENTUNO Q NPU vs Raspberry Pi 5](docs/results-card.png)

Current upstream [llama.cpp](https://github.com/ggml-org/llama.cpp), built for the Qualcomm Hexagon NPU on the
[Arduino VENTUNO Q](https://www.arduino.cc/product-ventuno-q) (Qualcomm Dragonwing IQ8), and measured against the
board's own CPU and a Raspberry Pi 5. Measured on 2 October 2026.

| tok/s, prompt (512) / answering (128) | Pi 5 CPU | VENTUNO Q CPU | VENTUNO Q NPU |
|---|---|---|---|
| Ornith 1.5 9B, Q4_K_M | 9.0 / 2.0 | 10.2 / 4.1 | **220 / 5.7** |
| Ling 3 tiny, Q4_K_M | 48.7 / 10.2 | **49.2 / 20.1** | 211 / 14.4 |
| Ling 3 tiny, Q4_K_M, [TensorFold, our fast mode](#ling-3-tiny-on-tensorfold) | – | 38.4 / 21.2 | – |
| Gemma 4 E2B, QAT Q4_0 | – | 58.8 / 14.2 | **698 / 21.4** |
| Ornith 35B-A3B, IQ3 | 9.9 / 3.2 | **12.7 / 5.4** | does not fit |
| Qwen3.6 35B-A3B, Q3_K_S | 8.7 / 3.0 | **9.3 / 4.9** | does not fit |

Every row uses the same GGUF file in every column (SHA256s in [`results/ventuno/provenance.txt`](results/ventuno/provenance.txt)).
llama.cpp commit `7fe450e`, 4 threads, `llama-bench -p 512 -n 128`. Repetitions: Pi 5 and the smaller VENTUNO CPU rows 3,
Gemma on the NPU 3, the NPU rows for Ornith 9B and Ling 1, the 35B rows 1. The TensorFold row was measured on
21 November 2026, see below; its raw log and build are in
[`results/ventuno/tensorfold-ling-20261121/`](results/ventuno/tensorfold-ling-20261121/).

## Ling 3 tiny on TensorFold

**Video:** [the VENTUNO Q answering a spoken question about quantum gravity](https://x.com/petruspennanen/status/2124110198742614407) (on X).

The board answers spoken questions on its own: Whisper turns speech into text, Ling-3.0-tiny writes the answer, and
Piper speaks it, all locally. Ling runs on [TensorFold](https://github.com/ashhart/TensorFold), a native Zig inference
engine by Ash ([@ashhart](https://github.com/ashhart)), on the board's ARM CPU. Thank you, Ash, for TensorFold and
for reviewing our work on it. Thank you also to Mia ([MiaAI-Lab](https://github.com/MiaAI-Lab)), whose TensorFold
recipes set the pattern these recipes follow.

- **Speed in our fast mode**, four fast CPU cores, the same file and benchmark shape as the table above: 38.4 tokens a
  second reading a 512-token prompt and 21.2 decoding 128 tokens (three runs, 21 November 2026). That decodes
  slightly faster than llama.cpp's CPU build on this board (20.1), and reads prompts more slowly (49.2). The decode
  figure feeds 128 fixed random token ids one step at a time: it measures decode speed, not a free-running answer.
- **Exact and fast.** The exact mode matches a scalar reference bit for bit; on this board it generates about 5.1 tokens
  a second (four threads, a 37-token prompt, 32 tokens). The fast mode uses 8-bit integer dot products, is not
  bit-exact and can change output tokens, so TensorFold does not take it; we keep it outside TensorFold, and the speed
  above is not a TensorFold figure. It is published here as a one-patch recipe on TensorFold, with its receipts:
  [`recipes/ling-fast-mode/`](recipes/ling-fast-mode/). Its v2 gives the same output as v1 and starts in 0.08
  seconds instead of 7.5 (files already in memory, 2 December 2026). On the whole model that day, on the four
  fast cores, v2 read a 512-token prompt at 43.5 tokens a second against 41.9 for v1, and decoded at 23.5
  against 23.4, so there is no decode gain to claim. The 38.4 / 21.2 figures above are v1's from 21 November;
  the same v1 binary measured 41.5 / 23.2 on 2 December with the board's other services stopped, so the
  difference between the two days is the conditions, not v2.
- **Hexagon prompt prefill, an experiment.** A second recipe,
  [`recipes/ling-hexagon-prefill/`](recipes/ling-hexagon-prefill/), runs the dense part of prompt reading on the
  Hexagon NPU through ggml-hexagon. On a 512-token prompt it read 62.9 tokens a second against 43.6 for the CPU
  control in the same session (2 December 2026, one board, modes run one after the other). Decoding is not faster,
  prompts under 32 tokens gain nothing, and the output is not the CPU mode's: in our check the first 14 of 32
  generated tokens matched. It is a command-line experiment outside TensorFold, not a TensorFold mode, and separate
  from the upstream Hexagon work by tgerighty
  ([ashhart/TensorFold#5275](https://github.com/ashhart/TensorFold/issues/5275)).
- **NPU reads, CPU writes, for many users at once (5 December 2026).**

  ![Ling-3.0-tiny on ARM CPU + Hexagon NPU, 5 Dec 2026](docs/ling-npu-cpu-card.png)

  The same recipe now adds a batched
  server: the Hexagon NPU reads each prompt, and the 4 fast ARM cores write the answers for every user in one
  batch, so the weights are read once per step instead of once per user. With 8 users it served 55.5 tokens a
  second in total, against 40.9 for the same server on the CPU alone (+36%); prompt reading was 61, and answer
  writing about 31.5 for all 8 combined (estimated from timings). On 10 real questions no answer was broken, and
  the output still differs from CPU mode. See
  [the recipe](recipes/ling-hexagon-prefill/#experimental-batched-multi-stream-server-5-december-2026).
- **Status.** The exact ARM CPU decoder is in TensorFold since
  [1.3.5](https://github.com/ashhart/TensorFold/releases/tag/v1.3.5) (merged as
  [ashhart/TensorFold#4266](https://github.com/ashhart/TensorFold/pull/4266)). Build and run steps are in TensorFold's
  `docs/recipes/ling-3.0-tiny-cpu.md`. Our Metal forward for Ling
  ([#3919](https://github.com/ashhart/TensorFold/pull/3919)) is merged.
- **Latency** in the voice demo today is about 10 to 14 seconds from the end of a spoken question to the first spoken
  word; most of it is speech recognition. We are working on it. The voice app itself will be published in this repo.

## What is ours and what is not

- **Upstream, not ours:** llama.cpp and its Hexagon NPU backend (ggml-org, with Qualcomm's contributions), and the
  Snapdragon toolchain container used to build it.
- **Ours:** building it for the VENTUNO Q, the install notes below, the measurements, and the findings:
  1. **Current llama.cpp is ~24% faster than the runner Arduino ships.** Gemma 4 E2B Q4_0, same file, same container
     (Arduino's `llamacpp-npu-runner:0.12.1`), same flags, only the llama.cpp build swapped, two interleaved rounds:
     697 vs 563 tok/s prompt, 20.7-22.1 vs 17.0-17.3 tok/s answering ([raw](results/ventuno/gemma-ab-same-container.txt)).
     The gain comes from upstream being newer than Arduino's bundled copy.
  2. **Arduino's bundled runner cannot load Ling 3** (`unknown model architecture: 'bailingmoe3'`); current llama.cpp can.
  3. **Build the CPU backend with dot product explicitly.** On this board GCC 13's `-mcpu=native` produced a build
     without ARM dot product (`HAVE_DOTPROD` empty), with no error. Prompt speed was 2.3x lower (Gemma 4 E2B Q4_K_M:
     11.9 vs 27.2 tok/s). Fix: `-DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16`.
  4. **Models over ~3.5 GB need several NPU sessions.** One session maps about 3.5 GB; larger models failed with
     `fastrpc_mmap failed` until split: `GGML_HEXAGON_DEVICES=3` (Ling 3 tiny) or `4` (Ornith 9B) with
     `-dev HTP0/HTP1/...`. A 13.7 GB model ran the 16 GB board out of memory.

## Use it

Prebuilt package: see [Releases](../../releases). Or build it yourself on any x86_64 Linux machine with Docker
(about 3 minutes):

```bash
./build/build-npu.sh
```

Then on the VENTUNO Q (no sudo needed; the `arduino` user can already reach the NPU):

```bash
./build/install-on-ventuno.sh pkg-linux-7fe450e.tgz
```

## Not measured yet

- Which layers of the K-quant models run on the NPU and which fall back to the CPU (needs a verbose run per model).
- Prompt on the NPU with answering on the CPU in one process (llama.cpp's op offload did not engage when the weights
  stay on the CPU).
- Repeated runs for the single-run rows.

## Files

- [`results/`](results/): raw `llama-bench` JSON and logs for every run, both boards, plus the driver scripts' logs.
- [`scripts/`](scripts/): the scripts that ran the VENTUNO passes.
- [`build/`](build/): NPU build and install.

This repo's scripts and docs are licensed under AGPL-3.0 (see [LICENSE](LICENSE)); versions up to commit `c3fd91f` were published under the MIT licence. llama.cpp is MIT licensed by its authors.
