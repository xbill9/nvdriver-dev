# nvdriver on a Tesla T4 (Azure NCasT4_v3), serving Gemma 4 E2B with llama.cpp

**Status: not run.** The scripts pass the offline checks; no VM has been created from this rig. It waits for vCPU quota.

The same card on Google Cloud runs level with NVIDIA's driver: [`gpu-llamacpp-t4-2b-q4_0`](../gpu-llamacpp-t4-2b-q4_0). nvdriver has not been tried on Azure here, so the first thing to learn is whether the card starts under Azure's hypervisor.

## Configuration

[`rig.env`](rig.env) decides; an environment variable overrides it. Only the VM differs from the T4 rig on Google Cloud.

| | |
| --- | --- |
| VM | `Standard_NC4as_T4_v3` in `eastus`, 4 vCPUs, 28 GB, Debian 13, Trusted Launch with Secure Boot off |
| Card | Tesla T4 (TU104, `10de:1eb8`), whole card, CUDA `sm_75` |
| nvdriver | v0.5.0, `9d0dd32c1` |
| NVIDIA libraries and firmware for nvdriver | 580.178.04, `gsp_tu10x.bin` |
| Comparison driver | 615.71.09, open kernel module, from NVIDIA's apt repository |
| llama.cpp | `7182ef71e`, CUDA 13.4 |

## Running it

Sign in with `az login`. The size needs 4 vCPUs of "Standard NCASv3_T4 Family" quota in the region:

```bash
az vm list-usage -l eastus --query "[?contains(name.value,'T4')].[name.localizedValue,currentValue,limit]" -o table
```

`make create` puts everything in one resource group named `nvdriver-nct4`, with SSH open to your current address only. Deleting that group removes all of it.

A VM that is shut down from the inside stays allocated on Azure and keeps billing. So `make guard` sets Azure's own auto-shutdown, and `make stop` deallocates. Auto-shutdown takes a time of day and repeats daily.

The steps are in the [top README](../README.md#running-a-cloud-rig).
