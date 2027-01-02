# nvdriver on an NVIDIA L4 (Google Cloud), serving Gemma 4 E2B with llama.cpp

## Results, 2027-01-01

NVIDIA 615.71.09 against nvdriver v0.5.0 with [the patch below](#the-patch), same boot, order NVIDIA, nvdriver, NVIDIA, nvdriver. Tokens per second; `stock` is NVIDIA's driver:

| tok/s | stock | nvdriver | nvdriver / stock |
| --- | ---: | ---: | ---: |
| prompt 512 | 8827.8 / 8699.7 | 8578.8 / 8671.3 | 0.984 |
| generate 128 | 143.5 / 141.2 | 142.1 / 141.5 | 0.996 |
| server | 129.5 / 128.5 | 128.5 / 128.3 | 0.995 |
| server, drafter | 192.7 / 190.9 | 191.5 / 191.0 | 0.997 |

All 24 compared replies from nvdriver are identical to NVIDIA's, and the kernel log shows no GPU errors. 11 of the 12 tests started between 53 and 64 °C, above the 50 °C target.

| run | what |
| --- | --- |
| [`runs/2027-01-01-first-light-v0.5.0`](runs/2027-01-01-first-light-v0.5.0) | v0.5.0 as released: `No devices were found` |
| [`runs/2027-01-01-first-light`](runs/2027-01-01-first-light) | with the patch: `nvidia-smi` and the CUDA check on both drivers |
| [`runs/2027-01-01-ab`](runs/2027-01-01-ab) | the comparison above, with server logs and clocks |
| [`runs/2027-01-01-serve`](runs/2027-01-01-serve) | a sample reply, memory use and versions on nvdriver |

Write-up: [ARTICLE-L4.md](ARTICLE-L4.md) (draft). Its derived figures come from `scripts/derive.py`.

## The patch

On this VM the card's ROM reads as zeros until the driver asks the board's root of trust (eRoT) for access, as NVIDIA's open module does in `kbifPreOsGlobalErotGrantRequest_AD102`. nvdriver v0.5.0 has no such step and stops with `VBIOS: no FWSEC`. [`ad10x-erot-eeprom-grant.patch`](../cloud/patches/ad10x-erot-eeprom-grant.patch) adds it, and `setup.sh` applies it because `rig.env` names it in `NVDRIVER_PATCH`.

Upstream: reported as [#3765](https://github.com/nvdriver/nvdriver/issues/3765), fix open as [#5508](https://github.com/nvdriver/nvdriver/pull/5508). Set `NVDRIVER_PATCH=` once `NVDRIVER_REF` includes it. The EC2 L4 reports no eRoT (register `0x1400` reads `0x4`) and needs no patch.

## Configuration

[`rig.env`](rig.env) decides; an environment variable overrides it. Only the card, the VM and the patch differ from the [T4 rig](../gpu-llamacpp-t4-2b-q4_0).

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

Sign in with `gcloud`. SSH goes through IAP; `IAP= make login` connects directly. The project is the one `gcloud` is set to, or `PROJECT=`.

The steps are in the [top README](../README.md#running-a-cloud-rig). The same L4 on the other cloud: [`gpu-llamacpp-g6-2b-q4_0`](../gpu-llamacpp-g6-2b-q4_0).
