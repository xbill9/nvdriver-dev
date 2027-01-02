# Naming

Rig directories follow [`gemma4-dev/NAMING.md`](https://github.com/xbill9/gemma4-dev/blob/main/NAMING.md), the one spec for every rig tree. Read it before naming, renaming or adding a rig. This file records only what is specific to this tree.

```
<platform>-<runtime>-<hardware>-<model>-<encoding>
gpu       - llamacpp - l4       - 2b    - q4_0
```

- **Platform:** `local` is a machine you own, `gpu` is a cloud VM with a GPU, on any cloud.
- **Hardware:** the card (`1650ti`, `3050oem`, `t4`, `l4`), except on EC2 and Azure, where it is the instance family (`g6`, `nct4`). So `l4` is the L4 on Google Cloud and `g6` is the L4 on AWS; `t4` is the T4 on Google Cloud and `nct4` is the T4 on Azure (NCasT4_v3).
- **The driver is not a slot.** Every rig in this tree tests nvdriver against NVIDIA's own driver. `gemma4-dev` has rigs with some of the same names that compare serving setups; those are different rigs. Names are unique within a tree.
- **The name describes, `rig.env` decides.** Never copy a slot value into a command.

#### Inventory

| Directory | Imported from | Card | Where | Status |
| --- | --- | --- | --- | --- |
| `local-llamacpp-1650ti-2b-q4_0` | `xbill9/nvdriver-gtx1650-gemma4` | GTX 1650 Ti (TU117), 4 GB | Yoga 9 15IMH5 laptop | measured, published |
| `local-llamacpp-3050oem-2b-q4_0` | `xbill9/nvdriver-rtx3050-gemma4` | RTX 3050 OEM (GA106), 8 GB | desktop | measured, published |
| `gpu-llamacpp-t4-2b-q4_0` | `xbill9/nvdriver-t4-gemma4` | Tesla T4 (TU104), 16 GB | Compute Engine `n1-standard-2` | measured |
| `gpu-llamacpp-l4-2b-q4_0` | added 2027-01-01 | L4 (AD104), 24 GB | Compute Engine `g2-standard-4` | measured |
| `gpu-llamacpp-g6-2b-q4_0` | added 2027-01-01 | L4 (AD104), 24 GB | EC2 `g6.xlarge` | measured |
| `gpu-llamacpp-nct4-2b-q4_0` | added 2027-01-01 | Tesla T4 (TU104), 16 GB | Azure `Standard_NC4as_T4_v3` | not run, waiting for quota |

The old repositories stay online under their old names: published articles link to them and load images from them. New work goes here.

#### Adding a cloud rig

1. Create the directory with a `rig.env` (copy the nearest sibling's), `scripts` as a link to `../cloud`, and a `Makefile` containing `include scripts/rig.mk`.
2. Set the card in `rig.env`: `GPU_PCI_ID`, `GPU_NAME`, `GSP_FW`, `ADA_BOOT_FILES`, `CUDA_ARCH`.
3. Add it to `RIGS` in `tests/test_rigs.py` and to the table above, then run `make test lint`.
