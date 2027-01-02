---
title: "A Rust GPU Driver on Amazon EC2 G6: Gemma 4 at the Speed of NVIDIA's Own"
published: false
description: "nvdriver, a clean-room Rust kernel driver, runs on the NVIDIA L4 in an EC2 g6.xlarge and serves Gemma 4 E2B within 0.5% of NVIDIA's driver, with identical replies."
tags: aws, gemma, rust, nvidia
cover_image: https://raw.githubusercontent.com/xbill9/nvdriver-dev/main/gpu-llamacpp-g6-2b-q4_0/devto-cover.70b575c9.jpg
series: "Gemma 4 on a Rust GPU Driver"
---

nvdriver (`nvidia_rs.ko`) is a clean-room, open-source Linux kernel driver for NVIDIA GPUs, written in Rust. This article runs it on Amazon EC2, on the NVIDIA L4 in a `g6.xlarge` instance.

This article provides a step by step guide to launching a G6 instance, loading nvdriver on it, serving Gemma 4 E2B with llama.cpp, and comparing the result with NVIDIA's own driver on the same card.

https://github.com/xbill9/nvdriver-dev

---

#### The Findings

**nvdriver runs on EC2 G6.** Release v0.5.0 starts the L4 without changes, runs NVIDIA's own `nvidia-smi`, and passes a CUDA check with 0 wrong results out of 16,777,216.

**It serves Gemma 4 at the same speed as NVIDIA's driver.** The server ran within 0.1% without the drafter and within 0.5% with it.

**The replies are identical.** All 24 compared replies from nvdriver match NVIDIA's: six prompts, with and without the drafter, in two runs.

---

#### What Runs Where?

| | |
| --- | --- |
| Instance | `g6.xlarge` in `us-east-2`, 4 vCPUs, 16 GB, AMD EPYC 7R13 |
| System | Debian 13, kernel 6.12.123 |
| GPU | NVIDIA L4 (AD104), 24 GB, 72 W |
| NVIDIA's driver | 615.71.09, open kernel module |
| Rust driver | nvdriver v0.5.0, with NVIDIA's 580.178.04 libraries and firmware |
| Server | llama.cpp `7182ef71e`, built with CUDA 13.4 |
| Model | Gemma 4 E2B, exact Q4_0, with its drafter guessing 2 tokens ahead |

AWS lists the instance at $0.8048 per hour on demand in `us-east-2`. The 100 GB disk is billed separately.

---

#### At This Point You Should Have…

- An AWS account with a default VPC, and quota for 4 vCPUs of "Running On-Demand G and VT instances"
- The AWS CLI, signed in with `aws login`
- `git`, `make` and an SSH client on your own machine

---

#### Step 1: Launch the Instance

```bash
git clone https://github.com/xbill9/nvdriver-dev
cd nvdriver-dev/gpu-llamacpp-g6-2b-q4_0
make create
```

`make create` makes three things, all named `nvdriver-g6`: a key pair, a security group that admits SSH from your current address only, and the instance. The instance runs Debian's own Debian 13 image and requires IMDSv2. The command prints the instance id and its zone:

```plaintext
i-0123456789abcdef0	us-east-2c
```

Region, instance type and disk image are set in `rig.env`.

---

#### Tip: One Zone Can Be Out of GPUs

G6 capacity differs between Availability Zones. `make create` tries the default subnet of each zone in turn, and moves on only when EC2 reports a lack of capacity. Any other error stops it.

---

#### Step 2: Log In Once and Set a Time Limit

```bash
make login
make guard
```

`make login` opens one SSH connection that the other commands share for 4 hours. `make guard` schedules the instance to power off after 4 hours. The instance is created with its shutdown behavior set to `stop`, so that power-off stops the instance billing and keeps the disk.

---

#### Step 3: Build Everything

```bash
make remote-setup
```

This runs `setup.sh` on the instance, which:

- installs NVIDIA's 615.71.09 driver, used for the comparison
- installs the CUDA 13.4 compiler and builds llama.cpp for the L4 (`sm_89`)
- builds `nvidia_rs.ko` with a Rust toolchain in a folder of its own
- unpacks NVIDIA's 580.178.04 libraries beside the installed driver
- copies the GSP firmware and four Ada boot files under `/lib/firmware/nvidia`
- downloads the two Gemma 4 files and checks their SHA-256

---

#### Step 4: Load the Rust Driver

Open a shell on the instance over the shared connection:

```bash
scripts/vm.sh run
```

Then, on the instance:

```bash
cd ~/rig
scripts/switch.sh rs
scripts/check.sh
```

`switch.sh` unloads NVIDIA's modules and loads nvdriver. `check.sh` runs `nvidia-smi` and a CUDA program that verifies every result:

```plaintext
0000:31:00.0 driver: nvidia_rs
driver module: nvidia_rs
name, driver_version, pstate, clocks.max.sm [MHz], clocks.max.memory [MHz], power.limit [W], memory.total [MiB]
NVIDIA L4, 580.178.04, P0, 2040 MHz, 6251 MHz, 72.00 W, 23034 MiB
driver API 13000, NVIDIA L4, 22521 MiB, sm_89
vadd 16777216 floats: 0.815 ms/launch, 247.2 GB/s effective
checked 16777216 results, mismatches: 0
kernel log: no GPU errors
```

The version shown is 580.178.04 because those are the libraries nvdriver speaks to on this generation of card.

---

#### Step 5: Serve Gemma 4

```bash
scripts/serve.sh --draft
```

The server listens on the instance only, so the security group needs no extra port:

```plaintext
llama_server: model loaded
llama_server: listening on http://127.0.0.1:8099
```

From a second shell on the instance, opened the same way:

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

#### Step 6: Compare the Two Drivers

Stop the server with Ctrl+C, since the drivers can only be switched while no program is using the card. Then:

```bash
scripts/ab.sh
```

The order is NVIDIA, nvdriver, NVIDIA, nvdriver, in one boot, with the same kernel, card, model and llama.cpp programs. The server test sends six prompts, one at a time, three times each, for replies of up to 256 tokens at temperature 0. Its speed is the median per prompt, averaged over the six with a geometric mean.

Average of the two runs per driver, in tokens per second:

| | NVIDIA 615.71.09 | nvdriver v0.5.0 | difference |
| --- | ---: | ---: | ---: |
| server, no drafter | 137.9 | 137.8 | -0.1% |
| server, with drafter | 215.9 | 214.9 | -0.5% |
| `llama-bench`, generating 128 tokens | 144.8 | 144.4 | -0.3% |
| `llama-bench`, reading a 512-token prompt | 9,190.9 | 9,154.2 | -0.4% |

Two runs on the same driver differ by up to 0.9%, so the two drivers are level.

At temperature 0 the same setup should give the same text every time. The third reply to each prompt was compared, and all 24 from nvdriver match NVIDIA's exactly. The kernel log shows no GPU errors on either driver.

---

#### Step 7: Find the Limit

`nvidia-smi` logged clocks and power once a second through each run. These are medians while the card was working:

| run | core clock | power | hottest |
| --- | ---: | ---: | ---: |
| 1, NVIDIA | 2,025 MHz | 71.9 W | 60 °C |
| 2, nvdriver | 1,965 MHz | 71.9 W | 62 °C |
| 3, NVIDIA | 1,950 MHz | 72.2 W | 63 °C |
| 4, nvdriver | 1,980 MHz | 71.8 W | 63 °C |

The L4 is a 72 W card, and it runs at that limit on both drivers.

---

#### Tip: Compare Replies Only With the Same Drafter Setting

The drafter guesses tokens ahead and the model checks them. On this card, all 6 prompts get a different reply with the drafter on than with it off. The change is the same on both drivers, so it belongs to the llama.cpp and L4 combination.

---

#### Step 8: Go Back to NVIDIA's Driver and Stop

```bash
scripts/switch.sh stock
```

```plaintext
0000:31:00.0 driver: nvidia
```

No reboot is needed. nvdriver is never installed, so a reboot also returns to NVIDIA's driver. Then copy the results back and stop the instance, from your own machine:

```bash
make pull
make stop
```

A stopped instance still bills for its disk. Terminate it in the EC2 console when the work is finished; the disk is deleted with it.

---

#### Compare and Contrast

An earlier article ran the same llama.cpp commit, model files and prompts on a Tesla T4. Speed on nvdriver, in tokens per second:

| | Tesla T4, 70 W | L4 on G6, 72 W | L4 / T4 |
| --- | ---: | ---: | ---: |
| server, no drafter | 106.3 | 137.8 | 1.30x |
| server, with drafter | 125.6 | 214.9 | 1.71x |
| reading a 512-token prompt | 3,527.0 | 9,154.2 | 2.60x |

The two cards have nearly the same power limit. The drafter helps more on the L4, where it raises server speed 1.56x, against 1.18x on the T4. The two machines also differ in CPU and kernel.

---

#### So, Which One?

For speed, either one. The two drivers are level on this instance.

NVIDIA's driver is the choice for an instance that has to serve every day, because it is the supported one.

nvdriver suits anyone who wants a GPU driver they can read, build and change. A G6 instance is a good place to try it: it costs under a dollar an hour, and it can be terminated when the test is done.

---

#### Summary

The goal of this article was to run a Rust GPU driver on Amazon EC2 G6 and serve Gemma 4 with it. The key to the solution was keeping NVIDIA's 580.178.04 libraries and firmware beside the installed driver, so that one card could move between both drivers in the same boot. The results were:

- nvdriver v0.5.0 loaded on the EC2 L4 without a patch and passed the CUDA check with 0 mismatches.
- Gemma 4 E2B served at 214.9 tokens per second with the drafter, against 215.9 on NVIDIA's driver.
- All 24 compared replies from nvdriver were identical to NVIDIA's.
- Switching between the drivers worked both ways without a reboot.
- The drafter changes the text of the replies on the L4, on both drivers.

Scope: one L4 in one `g6.xlarge` in `us-east-2`, one request at a time, two runs per driver on 2027-01-01. Long prompts, several requests at once, and hours of continuous serving were not tested. The setup parts ran side by side on this instance; `make remote-setup` runs the same parts one after another.

---

#### References

- [The G6 rig on GitHub](https://github.com/xbill9/nvdriver-dev/tree/main/gpu-llamacpp-g6-2b-q4_0)
- [A Rust GPU Driver on a Google Cloud T4](https://dev.to/gde/a-rust-gpu-driver-on-a-google-cloud-t4-gemma-4-at-the-speed-of-nvidias-own-2k50)
- [nvdriver on GitHub](https://github.com/nvdriver/nvdriver)
- [Amazon EC2 G6 instances](https://aws.amazon.com/ec2/instance-types/g6/)
- [llama.cpp](https://github.com/ggml-org/llama.cpp)
- [Exact Q4_0 GGUF of Gemma 4 E2B](https://huggingface.co/xbill9/gemma-4-E2B-it-qat-q4_0-exact-gguf)
- [Exact Q4_0 drafter for Gemma 4 E2B](https://huggingface.co/xbill9/gemma-4-E2B-it-qat-assistant-q4_0-exact-gguf)
