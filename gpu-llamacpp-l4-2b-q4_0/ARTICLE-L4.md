---
title: "A Rust GPU Driver on a Google Cloud L4: One Handshake, Then Gemma 4 at NVIDIA's Speed"
published: false
description: "nvdriver, a clean-room Rust kernel driver, needs one extra step to start the L4 in a Google Cloud G2 VM. With it, Gemma 4 E2B serves within 0.5% of NVIDIA's driver, with identical replies."
tags: gemma, googlecloud, rust, nvidia
cover_image: https://raw.githubusercontent.com/xbill9/nvdriver-dev/main/gpu-llamacpp-l4-2b-q4_0/devto-cover.5b451d43.jpg
series: "Gemma 4 on a Rust GPU Driver"
---

nvdriver (`nvidia_rs.ko`) is a clean-room, open-source Linux kernel driver for NVIDIA GPUs, written in Rust. Earlier articles in this series ran it on an RTX 3050 and on a Google Cloud T4. Here it runs on a newer card, the NVIDIA L4 in a Google Cloud G2 virtual machine.

This article provides a step by step guide to creating a G2 VM, adding the one step nvdriver v0.5.0 needs to start this card, serving Gemma 4 E2B with llama.cpp, and comparing the result with NVIDIA's own driver.

https://github.com/xbill9/nvdriver-dev

---

#### The Findings

**The L4 on Google Cloud keeps its ROM locked until the driver asks.** A security chip on the board guards the card's ROM. nvdriver v0.5.0 reads the ROM without asking, gets blank data, and stops. A 24-line patch adds the request.

**With the patch, nvdriver runs.** It starts the card, runs NVIDIA's own `nvidia-smi`, and passes a CUDA check with 0 wrong results out of 16,777,216.

**It serves Gemma 4 at the same speed as NVIDIA's driver.** The server ran within 0.5% without the drafter and within 0.3% with it.

**The replies are identical.** All 24 compared replies from nvdriver match NVIDIA's: six prompts, with and without the drafter, in two runs.

---

#### What Runs Where?

| | |
| --- | --- |
| VM | Compute Engine `g2-standard-4` in `us-central1-a`, 4 vCPUs, 16 GB, Intel Xeon at 2.20 GHz |
| System | Debian 13, kernel 6.12.122 |
| GPU | NVIDIA L4 (AD104), 24 GB, 72 W |
| NVIDIA's driver | 615.71.09, open kernel module |
| Rust driver | nvdriver v0.5.0 plus one patch, with NVIDIA's 580.178.04 libraries and firmware |
| Server | llama.cpp `7182ef71e`, built with CUDA 13.4 |
| Model | Gemma 4 E2B, exact Q4_0, with its drafter guessing 2 tokens ahead |

---

#### At This Point You Should Have…

- A Google Cloud project with quota for one L4, and `gcloud` signed in
- A network that allows SSH through Identity-Aware Proxy (IAP)
- `git`, `make` and an SSH client on your own machine

---

#### Step 1 — Create the VM

```bash
git clone https://github.com/xbill9/nvdriver-dev
cd nvdriver-dev/gpu-llamacpp-l4-2b-q4_0
make create
```

```plaintext
NAME         ZONE           MACHINE_TYPE   PREEMPTIBLE  INTERNAL_IP  EXTERNAL_IP    STATUS
nvdriver-l4  us-central1-a  g2-standard-4               10.240.0.97  203.0.113.10   RUNNING
```

A G2 machine type includes its L4, so there is no accelerator to attach. The VM is created with Secure Boot off, because nvdriver's module is unsigned.

---

#### Step 2 — Log In Once

```bash
make login
make guard
```

`make login` opens one SSH connection through IAP that the other commands share for 4 hours. `make guard` schedules the VM to power off after 4 hours.

---

#### 🔎 Tip: When SSH Times Out, Try IAP

A project can list a firewall rule that allows SSH and still drop the connection. IAP reaches the VM through Google's own address range, `35.235.240.0/20`, which needs its own rule. The rig uses IAP by default, and `IAP= make login` connects directly.

---

#### Step 3 — Build Everything

```bash
make remote-setup
```

This runs `setup.sh` on the VM, which:

- installs NVIDIA's 615.71.09 driver, used for the comparison
- installs the CUDA 13.4 compiler and builds llama.cpp for the L4 (`sm_89`)
- applies the patch to nvdriver v0.5.0 and builds `nvidia_rs.ko`
- unpacks NVIDIA's 580.178.04 libraries beside the installed driver
- copies the GSP firmware and four Ada boot files under `/lib/firmware/nvidia`
- downloads the two Gemma 4 files and checks their SHA-256

---

#### Step 4 — See What Happens Without the Patch

With plain v0.5.0, the module loads and takes the card, and then `nvidia-smi` reports:

```plaintext
No devices were found
```

The kernel log has the reason:

```plaintext
nvidia_rs 0000:00:03.0: ga10x: VBIOS: no FWSEC (error) 1 0 0 0
nvidia_rs 0000:00:03.0: ga10x: boot failed ffffffffffffffea 0 0 0
```

FWSEC is a small signed program inside the card's VBIOS. The driver has to run it before the GPU's firmware can start. On this VM the VBIOS reads as zeros, so there is no FWSEC to find.

---

#### Step 5 — Ask the Security Chip First

Some Ada boards carry an external root of trust (eRoT), a chip that controls access to the ROM. NVIDIA's open kernel module asks it for access before reading, through three bits of one register at `0x1400`:

| bit | name | meaning |
| --- | --- | --- |
| 3 | VALID | the board has a root of trust |
| 4 | REQUEST | the driver asks for the ROM |
| 5 | ALLOW | the ROM is open |

The patch does the same in nvdriver, for Ada cards only:

```rust
let before = self.rd(GRANT);
if before == u32::MAX || before & (1 << 3) == 0 || before & (1 << 5) != 0 {
    return Ok(());
}
self.wr(GRANT, before | 1 << 4);
let ok = poll_sleep(4_000_000, || self.rd(GRANT) & (1 << 5) != 0);
```

With it, the kernel log shows the register going from `c` to `3c`, and FWSEC is found:

```plaintext
nvidia_rs 0000:00:03.0: ga10x: ERoT EEPROM grant (before, after, allowed) c 3c 1 0
nvidia_rs 0000:00:03.0: ga10x: VBIOS: image0, image 0xe0 at, FWSEC desc, ucode id fc00 24a00 44f54 9
```

The cause is already reported upstream, by another Google Cloud L4 user, in [issue #3765](https://github.com/nvdriver/nvdriver/issues/3765). A fix is open as [pull request #5508](https://github.com/nvdriver/nvdriver/pull/5508). Once a release includes it, the patch can go.

---

#### 🔎 Tip: The Same Card Can Differ Between Clouds

The L4 in an Amazon EC2 `g6.xlarge` has the same PCI ID, `10de:27b8`. There the VALID bit reads 0, the ROM is open from the start, and nvdriver v0.5.0 runs without the patch. A driver that works on one cloud's L4 still needs a test on the other's.

---

#### Step 6 — Load the Rust Driver

Open a shell on the VM over the shared connection:

```bash
scripts/vm.sh run
```

Then, on the VM:

```bash
cd ~/rig
scripts/switch.sh rs
scripts/check.sh
```

`switch.sh` unloads NVIDIA's modules and loads nvdriver. `check.sh` runs `nvidia-smi` and a CUDA program that verifies every result:

```plaintext
0000:00:03.0 driver: nvidia_rs
driver module: nvidia_rs
name, driver_version, pstate, clocks.max.sm [MHz], clocks.max.memory [MHz], power.limit [W], memory.total [MiB]
NVIDIA L4, 580.178.04, P0, 2040 MHz, 6251 MHz, 72.00 W, 23034 MiB
driver API 13000, NVIDIA L4, 22521 MiB, sm_89
vadd 16777216 floats: 0.816 ms/launch, 246.8 GB/s effective
checked 16777216 results, mismatches: 0
kernel log: no GPU errors
```

The version shown is 580.178.04 because those are the libraries nvdriver speaks to on this generation of card.

---

#### Step 7 — Serve Gemma 4

```bash
scripts/serve.sh --draft
```

The server listens on the VM only, on port 8099. From a second shell on the VM, opened the same way:

```bash
curl -s http://127.0.0.1:8099/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "messages": [{"role": "user", "content": "In two sentences, what does a GPU kernel driver do?"}],
  "max_tokens": 128, "temperature": 0}' \
  | python3 -c "import json,sys; print(json.load(sys.stdin)['choices'][0]['message']['content'])"
```

Gemma 4 answers:

```plaintext
A GPU kernel driver acts as a bridge between the operating system and the graphics processing unit, managing the hardware resources and providing an interface for applications to execute parallel computations. It handles tasks such as memory management, command submission, and synchronization to efficiently utilize the GPU's processing power for graphics rendering and other parallel workloads.
```

With the drafter loaded, the server uses 2,974 MiB of the card's 23,034 MiB.

---

#### Step 8 — Compare the Two Drivers

Stop the server with Ctrl+C, since the drivers can only be switched while no program is using the card. Then:

```bash
scripts/ab.sh
```

The order is NVIDIA, nvdriver, NVIDIA, nvdriver, in one boot, with the same kernel, card, model and llama.cpp programs. The server test sends six prompts, one at a time, three times each, for replies of up to 256 tokens at temperature 0. Its speed is the median per prompt, averaged over the six with a geometric mean.

Average of the two runs per driver, in tokens per second:

| | NVIDIA 615.71.09 | nvdriver v0.5.0, patched | difference |
| --- | ---: | ---: | ---: |
| server, no drafter | 129.0 | 128.4 | -0.5% |
| server, with drafter | 191.8 | 191.2 | -0.3% |
| `llama-bench`, generating 128 tokens | 142.4 | 141.8 | -0.4% |
| `llama-bench`, reading a 512-token prompt | 8,763.7 | 8,625.0 | -1.6% |

Two runs on the same driver differ by up to 1.6%, so the first three rows are level. The prompt row is 1.6% lower, about the size of that run-to-run difference.

At temperature 0 the same setup should give the same text every time. The third reply to each prompt was compared, and all 24 from nvdriver match NVIDIA's exactly. The kernel log shows no GPU errors on either driver.

---

#### Step 9 — Find the Limit

`nvidia-smi` logged clocks and power once a second through each run. These are medians while the card was working:

| run | core clock | power | hottest |
| --- | ---: | ---: | ---: |
| 1, NVIDIA | 1,950 MHz | 71.8 W | 74 °C |
| 2, nvdriver | 1,905 MHz | 71.6 W | 79 °C |
| 3, NVIDIA | 1,905 MHz | 71.7 W | 80 °C |
| 4, nvdriver | 1,920 MHz | 71.6 W | 79 °C |

The L4 is a 72 W card, and it runs at that limit on both drivers.

---

#### 🔎 Tip: Compare Replies Only With the Same Drafter Setting

The drafter guesses tokens ahead and the model checks them. On this card, all 6 prompts get a different reply with the drafter on than with it off. The change is the same on both drivers, so it belongs to the llama.cpp and L4 combination.

---

#### Step 10 — Go Back to NVIDIA's Driver and Stop

```bash
scripts/switch.sh stock
```

```plaintext
0000:00:03.0 driver: nvidia
```

No reboot is needed. nvdriver is never installed, so a reboot also returns to NVIDIA's driver. Then copy the results back and stop the VM, from your own machine:

```bash
make pull
make stop
```

---

#### Compare and Contrast

The same rig on an Amazon EC2 `g6.xlarge` ran the same driver versions, llama.cpp commit, model files and prompts. Speed on nvdriver, in tokens per second:

| | L4 on Google Cloud | L4 on EC2 G6 | Google Cloud / EC2 |
| --- | ---: | ---: | ---: |
| server, no drafter | 128.4 | 137.8 | 0.93x |
| server, with drafter | 191.2 | 214.9 | 0.89x |
| generating 128 tokens, no server | 141.8 | 144.4 | 0.98x |
| nvdriver v0.5.0 starts the card | with the patch | as released | |

NVIDIA's driver shows the same gaps, so they come from the machines. Without the server the two cards are 2% apart. The host CPUs differ, an Intel Xeon at 2.20 GHz here and an AMD EPYC 7R13 on EC2, and this card ran hotter: 80 °C at most, against 63 °C.

---

#### So, Which One?

For speed, either one. The two drivers are level on this L4.

NVIDIA's driver is the choice for a VM that has to serve every day, because it is the supported one.

nvdriver suits anyone who wants a GPU driver they can read, build and change. This card is a good example: the log line named the missing piece, NVIDIA's open module showed the step, and 24 lines of Rust added it.

---

#### Summary

The goal of this article was to run a Rust GPU driver on a Google Cloud L4 and serve Gemma 4 with it. The key to the solution was asking the board's root of trust for the ROM before reading it, as NVIDIA's own driver does. The results were:

- 🟢 nvdriver v0.5.0 with one patch started the L4 and passed the CUDA check with 0 mismatches.
- 🟢 Gemma 4 E2B served at 191.2 tokens per second with the drafter, against 191.8 on NVIDIA's driver.
- 🟢 All 24 compared replies from nvdriver were identical to NVIDIA's.
- 🟢 Switching between the drivers worked both ways without a reboot.
- ⚠️ The drafter changes the text of the replies on the L4, on both drivers.
- ❌ nvdriver v0.5.0 as released does not start this card on Google Cloud.

Scope: one L4 in one `g2-standard-4` in `us-central1-a`, one request at a time, two runs per driver on 2027-01-01. The card started 11 of the 12 tests between 53 and 64 °C, above the 50 °C target. Long prompts, several requests at once, and hours of continuous serving were not tested. The setup parts ran side by side on this VM; `make remote-setup` runs the same parts one after another.

The strategy for running an independent GPU driver on a cloud L4 was validated with an incremental step by step approach.

---

#### References

- [The Google Cloud L4 rig on GitHub](https://github.com/xbill9/nvdriver-dev/tree/main/gpu-llamacpp-l4-2b-q4_0)
- [The EC2 G6 rig on GitHub](https://github.com/xbill9/nvdriver-dev/tree/main/gpu-llamacpp-g6-2b-q4_0)
- [The patch](https://github.com/xbill9/nvdriver-dev/blob/main/cloud/patches/ad10x-erot-eeprom-grant.patch)
- [A Rust GPU Driver on a Google Cloud T4](https://dev.to/gde/a-rust-gpu-driver-on-a-google-cloud-t4-gemma-4-at-the-speed-of-nvidias-own-2k50)
- [nvdriver on GitHub](https://github.com/nvdriver/nvdriver)
- [nvdriver issue #3765](https://github.com/nvdriver/nvdriver/issues/3765)
- [llama.cpp](https://github.com/ggml-org/llama.cpp)
- [Exact Q4_0 GGUF of Gemma 4 E2B](https://huggingface.co/xbill9/gemma-4-E2B-it-qat-q4_0-exact-gguf)
- [Exact Q4_0 drafter for Gemma 4 E2B](https://huggingface.co/xbill9/gemma-4-E2B-it-qat-assistant-q4_0-exact-gguf)
