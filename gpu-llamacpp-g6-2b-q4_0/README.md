# nvdriver on an NVIDIA L4 (AWS EC2 G6), serving Gemma 4 E2B with llama.cpp

## Results, 2027-01-01

NVIDIA 615.71.09 against nvdriver v0.5.0, unpatched, same boot, order NVIDIA, nvdriver, NVIDIA, nvdriver. Tokens per second; `stock` is NVIDIA's driver:

| tok/s | stock | nvdriver | nvdriver / stock |
| --- | ---: | ---: | ---: |
| prompt 512 | 9222.8 / 9159.0 | 9112.6 / 9195.9 | 0.996 |
| generate 128 | 145.2 / 144.5 | 144.5 / 144.4 | 0.997 |
| server | 138.2 / 137.7 | 137.7 / 137.8 | 0.999 |
| server, drafter | 216.0 / 215.8 | 214.6 / 215.2 | 0.995 |

All 24 compared replies from nvdriver are identical to NVIDIA's, and the kernel log shows no GPU errors.

| run | what |
| --- | --- |
| [`runs/2027-01-01-first-light`](runs/2027-01-01-first-light) | first load, `nvidia-smi`, CUDA check on both drivers |
| [`runs/2027-01-01-ab`](runs/2027-01-01-ab) | the comparison above, with server logs and clocks |
| [`runs/2027-01-01-serve`](runs/2027-01-01-serve) | a sample reply, memory use and versions on nvdriver |

The card ran at its 72 W power limit under load on both drivers ([`clocks-summary.txt`](runs/2027-01-01-ab/clocks-summary.txt)). The Google Cloud L4 needs a patch to start; this one does not, see [that rig](../gpu-llamacpp-l4-2b-q4_0#the-patch).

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

The private key stays on the machine that ran `make create`. On another machine, use another name: `VM=nvdriver-g6-b SSH_KEY=~/.ssh/nvdriver-g6-b make create`.

The steps are in the [top README](../README.md#running-a-cloud-rig). The same L4 on the other cloud: [`gpu-llamacpp-l4-2b-q4_0`](../gpu-llamacpp-l4-2b-q4_0).
