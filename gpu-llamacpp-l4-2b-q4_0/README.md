# nvdriver on an NVIDIA L4 (Google Cloud), serving Gemma 4 E2B with llama.cpp

**Status: not run.** The scripts pass the offline checks; no VM has been created from this rig.

nvdriver v0.5.0 lists the L4 as wired but untested on a real card. The same chip, AD104, works in a community report on an RTX 4070 SUPER ([field reports](https://github.com/nvdriver/nvdriver/blob/v0.5.0/docs/FIELD_REPORTS.md#rtx-4070-super-ad104)).

## Configuration

[`rig.env`](rig.env) decides; an environment variable overrides it. Only the card and the VM differ from the [T4 rig](../gpu-llamacpp-t4-2b-q4_0).

| | |
| --- | --- |
| VM | `g2-standard-4` in `us-central1-a`, 4 vCPUs, 16 GB, L4 included, Debian 13, Secure Boot off |
| Card | NVIDIA L4 (AD104, `10de:27b8`), CUDA `sm_89` |
| nvdriver | v0.5.0, `9d0dd32c1` |
| NVIDIA libraries and firmware for nvdriver | 580.178.04: `gsp_ga10x.bin` and four Ada boot files |
| Comparison driver | 615.71.09, open kernel module, from NVIDIA's apt repository |
| llama.cpp | `7182ef71e`, CUDA 13.4 |

The Ada boot files (`bootloader`, `booter_load`, `booter_unload`, `scrubber`) come out of NVIDIA's 580.178.04 kernel object. `scripts/setup.sh libs` calls nvdriver's own extractor for them.

## Running it

Sign in with `gcloud`. The project is the one `gcloud` is set to, or `PROJECT=`.

The steps are in the [top README](../README.md#running-a-cloud-rig). The same L4 on the other cloud: [`gpu-llamacpp-g6-2b-q4_0`](../gpu-llamacpp-g6-2b-q4_0).
