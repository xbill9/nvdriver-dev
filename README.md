# nvdriver rigs: Gemma 4 on a Rust GPU driver

[nvdriver](https://github.com/nvdriver/nvdriver) (`nvidia_rs.ko`) is a clean-room Rust kernel driver for NVIDIA GPUs. Each directory here is one rig: one card that serves Gemma 4 E2B with llama.cpp on nvdriver and on NVIDIA's own driver, and compares them.

| Rig | Card | Where | Generation, nvdriver against NVIDIA | Write-up |
| --- | --- | --- | --- | --- |
| [`local-llamacpp-1650ti-2b-q4_0`](local-llamacpp-1650ti-2b-q4_0) | GTX 1650 Ti | laptop | within 5% | [dev.to](https://dev.to/gde/an-open-source-rust-gpu-driver-in-early-alpha-runs-gemma-4-within-5-of-nvidias-2e74) |
| [`local-llamacpp-3050oem-2b-q4_0`](local-llamacpp-3050oem-2b-q4_0) | RTX 3050 OEM | desktop | level within 0.6% | [guide](https://dev.to/gde/build-a-rust-gpu-driver-and-serve-gemma-4-on-an-rtx-3050-step-by-step-3nbh), [benchmarks](https://dev.to/gde/a-rust-gpu-driver-against-nvidias-own-gemma-4-on-an-rtx-3050-side-by-side-57lj) |
| [`gpu-llamacpp-t4-2b-q4_0`](gpu-llamacpp-t4-2b-q4_0) | Tesla T4 | Google Cloud | 0.998x, with the drafter 0.996x | [dev.to](https://dev.to/gde/a-rust-gpu-driver-on-a-google-cloud-t4-gemma-4-at-the-speed-of-nvidias-own-2k50) |
| [`gpu-llamacpp-l4-2b-q4_0`](gpu-llamacpp-l4-2b-q4_0) | L4 | Google Cloud | 0.995x, with the drafter 0.997x; needs a [patch](gpu-llamacpp-l4-2b-q4_0#the-patch) | |
| [`gpu-llamacpp-g6-2b-q4_0`](gpu-llamacpp-g6-2b-q4_0) | L4 | AWS EC2 G6 | 0.999x, with the drafter 0.995x | |
| [`gpu-llamacpp-nct4-2b-q4_0`](gpu-llamacpp-nct4-2b-q4_0) | Tesla T4 | Azure NCasT4_v3 | not run | |

Driver versions and llama.cpp settings differ between the two local rigs and the cloud rigs; each README lists its own. The four cloud rigs share one configuration apart from the card and the VM.

[NAMING.md](NAMING.md) explains the directory names and how to add a rig.

## Layout

- `cloud/`: the scripts every cloud rig runs. Each rig reaches them through its `scripts` link, and its `rig.env` holds everything that differs.
- `local-*`: scripts and results as they were run on those machines, with that machine's paths.
- `make test lint`: offline checks, no GPU and no cloud account.

## Running a cloud rig

```bash
cd gpu-llamacpp-l4-2b-q4_0
make create        # bills from here on
make login         # one SSH connection, shared for 4 hours
make guard         # power the VM off after 4 hours
make remote-setup  # NVIDIA's driver if the VM has none, CUDA compiler, nvdriver, llama.cpp, models
make remote-check  # load nvdriver, run nvidia-smi and a verified CUDA kernel
make remote-ab     # NVIDIA, nvdriver, NVIDIA, nvdriver; then `make pull` for the results
make stop          # the disk keeps billing until the VM is deleted
```

nvdriver is loaded with `insmod` and never installed, so a reboot returns to NVIDIA's driver.
