# nvdriver on an NVIDIA L4 (AWS EC2 G6), serving Gemma 4 E2B with llama.cpp

**Status: not run.** The scripts pass the offline checks; no VM has been created from this rig.

nvdriver v0.5.0 lists the L4 as wired but untested on a real card. The same chip, AD104, works in a community report on an RTX 4070 SUPER ([field reports](https://github.com/nvdriver/nvdriver/blob/v0.5.0/docs/FIELD_REPORTS.md#rtx-4070-super-ad104)).

## Configuration

[`rig.env`](rig.env) decides; an environment variable overrides it. Only the card and the VM differ from the [T4 rig](../gpu-llamacpp-t4-2b-q4_0).

| | |
| --- | --- |
| VM | `g6.xlarge` in `us-east-2`, 4 vCPUs, 16 GB, L4 included, Debian 13 |
| Card | NVIDIA L4 (AD104, `10de:27b8`), CUDA `sm_89` |
| nvdriver | v0.5.0, `9d0dd32c1` |
| NVIDIA libraries and firmware for nvdriver | 580.178.04: `gsp_ga10x.bin` and four Ada boot files |
| Comparison driver | 615.71.09, open kernel module, from NVIDIA's apt repository |
| llama.cpp | `7182ef71e`, CUDA 13.4 |

The Ada boot files (`bootloader`, `booter_load`, `booter_unload`, `scrubber`) come out of NVIDIA's 580.178.04 kernel object. `scripts/setup.sh libs` calls nvdriver's own extractor for them.

## Running it

Sign in with `aws login`. `make create` uses the default VPC and makes three things named `nvdriver-g6`: a key pair (private key in `~/.ssh/nvdriver-g6`), a security group that admits SSH from your current address only, and the instance. `make login` adds your new address if it changed. If SSH times out, your network may send port 22 out from another address than web traffic: `curl http://portquiz.net:22/` shows it, and `SSH_FROM=a.b.c.d/32 make login` admits it.

The steps are in the [top README](../README.md#running-a-cloud-rig). The same L4 on the other cloud: [`gpu-llamacpp-l4-2b-q4_0`](../gpu-llamacpp-l4-2b-q4_0).
