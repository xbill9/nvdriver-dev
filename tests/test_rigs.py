"""Offline checks of every cloud rig: no GPU, no VM, no cloud account."""
import json, os, re, subprocess, sys, tempfile, unittest
from pathlib import Path
R = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(R / "cloud"))
import summarize
#       rig: (PCI id, sm level, GSP image, Ada boot files, cloud)
RIGS = {"gpu-llamacpp-t4-2b-q4_0": ("10de:1eb8", "75", "gsp_tu10x.bin", "0", "gcp"),
        "gpu-llamacpp-l4-2b-q4_0": ("10de:27b8", "89", "gsp_ga10x.bin", "1", "gcp"),
        "gpu-llamacpp-g6-2b-q4_0": ("10de:27b8", "89", "gsp_ga10x.bin", "1", "aws"),
        "gpu-llamacpp-nct4-2b-q4_0": ("10de:1eb8", "75", "gsp_tu10x.bin", "0", "azure")}
SAME = "NVDRIVER_REF NV_LIBS NV_RUN_SHA256 STOCK_DRIVER P2 LLAMA_REF CUDA_PKG MODEL_SHA256 DRAFT_SHA256 OVERRIDE_TENSORS PORT".split()


def sh(rig, code, **env):
    return subprocess.run(["bash", "-euc", code], cwd=R / rig, capture_output=True, text=True, env={**os.environ, **env})


class Rig(unittest.TestCase):
    def vm(self, rig, cmd, replies="", **env):
        """Run scripts/vm.sh with cloud tools that log their arguments. Returns (result, log)."""
        with tempfile.TemporaryDirectory() as t:
            for tool in ("gcloud", "aws", "az", "ssh", "ssh-keygen", "curl"):
                p = Path(t, tool); p.write_text(f'#!/bin/bash\necho "{tool} $*" >> "{t}/log"\ncase "{tool} $*" in\n{replies}\n*) ;; esac\n'); p.chmod(0o755)
            (Path(t) / "log").touch(); (Path(t) / ".ssh").mkdir()
            r = sh(rig, f"scripts/vm.sh {cmd}", PATH=f"{t}:{os.environ['PATH']}", HOME=t, PROJECT="proj", **env)
            return r, (Path(t) / "log").read_text()

    def test_every_cloud_rig_is_listed(self):
        self.assertEqual(sorted(RIGS), sorted(p.parent.name for p in R.glob("*/rig.env")))

    def test_rig_env(self):
        for rig, want in RIGS.items():
            with self.subTest(rig):
                r = sh(rig, '. scripts/common.sh; echo "$GPU_PCI_ID|$CUDA_ARCH|$GSP_FW|$ADA_BOOT_FILES|$CLOUD"; echo "$ROOT"; echo "$OVERRIDE_TENSORS"')
                self.assertEqual(r.stdout.splitlines(), ["|".join(want), str(R / rig), r"per_layer_token_embd\.weight=CUDA0"], r.stderr)
                self.assertEqual(sh(rig, '. scripts/common.sh; echo "$P2"', P2="1").stdout, "1\n")

    def test_cloud_rigs_compare_like_with_like(self):
        vals = {rig: sh(rig, ". scripts/common.sh; " + "; ".join(f'echo "${v}"' for v in SAME)).stdout for rig in RIGS}
        self.assertEqual(len(set(vals.values())), 1, vals)
        self.assertEqual(len(next(iter(vals.values())).split()), len(SAME))

    def test_named_patch_exists_and_is_pushed(self):
        for rig in RIGS:
            name = sh(rig, '. scripts/common.sh; echo "${NVDRIVER_PATCH:-}"').stdout.strip()
            self.assertEqual(bool(name), rig == "gpu-llamacpp-l4-2b-q4_0")
            if name: self.assertIn("+++ b/src/nvidia/kernel/", (R / rig / "scripts/patches" / name).read_text())

    def test_login_through_iap(self):
        rep = "*) ;;"
        self.assertIn("--tunnel-through-iap", self.vm("gpu-llamacpp-l4-2b-q4_0", "login", rep)[1])
        self.assertNotIn("iap", self.vm("gpu-llamacpp-l4-2b-q4_0", "login", rep, IAP="")[1])
        self.assertNotIn("iap", self.vm("gpu-llamacpp-t4-2b-q4_0", "login", rep)[1])

    def test_refuses_to_run_outside_a_rig(self):
        r = subprocess.run([str(R / "cloud/check.sh")], cwd=R, capture_output=True, text=True)
        self.assertEqual(r.returncode, 1); self.assertIn("run this from a rig directory", r.stderr)

    def test_create_on_compute_engine(self):
        _, t4 = self.vm("gpu-llamacpp-t4-2b-q4_0", "create"); _, l4 = self.vm("gpu-llamacpp-l4-2b-q4_0", "create")
        # Word for word the command of the original T4 rig.
        self.assertEqual(t4.strip(), "gcloud compute instances create debian13b --zone us-west2-b --project proj --machine-type n1-standard-2 "
            "--accelerator type=nvidia-tesla-t4,count=1 --maintenance-policy TERMINATE --image-family debian-13 --image-project debian-cloud "
            "--boot-disk-size 100GB --boot-disk-type pd-balanced --no-shielded-secure-boot")
        self.assertIn("--machine-type g2-standard-4 --maintenance-policy TERMINATE", l4); self.assertNotIn("--accelerator", l4)

    def test_attach_is_t4_only(self):
        for rig in list(RIGS)[1:]:
            r, log = self.vm(rig, "attach")
            self.assertEqual((r.returncode, log), (1, "")); self.assertIn("make create", r.stderr)

    AWS = """*get-parameter*) echo ami-1;; *RootDeviceName*) echo /dev/xvda;; curl*) echo 192.0.2.7;; *create-security-group*) echo sg-1;;"""

    def test_create_on_ec2(self):
        r, log = self.vm("gpu-llamacpp-g6-2b-q4_0", "create", self.AWS); self.assertEqual(r.returncode, 0, r.stderr)
        run = next(x for x in log.splitlines() if "run-instances" in x)
        for part in ("--region us-east-2", "--image-id ami-1", "--instance-type g6.xlarge", "--security-group-ids sg-1", "--instance-initiated-shutdown-behavior stop", "DeviceName=/dev/xvda"):
            self.assertIn(part, run)
        self.assertEqual(re.findall(r"--cidr (\S+)", log), ["192.0.2.7/32"])      # SSH for this address only

    def test_ec2_create_tries_the_next_zone(self):
        rep = self.AWS + """*describe-subnets*) echo subnet-1 subnet-2;; *subnet-1*) echo InsufficientInstanceCapacity >&2; exit 254;;"""
        r, log = self.vm("gpu-llamacpp-g6-2b-q4_0", "create", rep); self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(re.findall(r"run-instances.*--subnet-id (\S+)", log), ["subnet-1", "subnet-2"])
        r, log = self.vm("gpu-llamacpp-g6-2b-q4_0", "create", self.AWS + """*describe-subnets*) echo subnet-1 subnet-2;; *run-instances*) echo UnauthorizedOperation >&2; exit 254;;""")
        self.assertEqual(r.returncode, 1); self.assertEqual(log.count("run-instances"), 1)     # only a lack of capacity moves on

    def test_ec2_create_refuses_a_second_instance(self):
        r, log = self.vm("gpu-llamacpp-g6-2b-q4_0", "create", "*describe-instances*) echo i-1;;")
        self.assertEqual(r.returncode, 1); self.assertNotIn("run-instances", log)

    def test_ec2_login_and_stop(self):
        rep = "*PublicIpAddress*) echo 198.51.100.9;; *describe-instances*) echo i-1;; curl*) echo 192.0.2.7;; *IpPermissions*) echo 192.0.2.7/32;; *describe-security-groups*) echo sg-1;;"
        r, log = self.vm("gpu-llamacpp-g6-2b-q4_0", "login", rep); self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("admin@198.51.100.9", log); self.assertNotIn("authorize-security-group-ingress", log)
        _, log = self.vm("gpu-llamacpp-g6-2b-q4_0", "login", rep, SSH_FROM="203.0.113.5/32"); self.assertIn("--cidr 203.0.113.5/32", log)
        self.assertIn("stop-instances --instance-ids i-1", self.vm("gpu-llamacpp-g6-2b-q4_0", "stop", rep)[1])

    AZ = """*"group exists"*) echo false;; *publicIps*) echo 198.51.100.9;; curl*) echo 192.0.2.7;;"""

    def test_azure_create_guard_and_stop(self):
        rig = "gpu-llamacpp-nct4-2b-q4_0"
        r, log = self.vm(rig, "create", self.AZ); self.assertEqual(r.returncode, 0, r.stderr)
        for part in ("group create -n nvdriver-nct4 -l eastus", "--size Standard_NC4as_T4_v3", "--enable-secure-boot false", "--nsg-rule NONE", "--source-address-prefixes 192.0.2.7/32"):
            self.assertIn(part, log)
        r, log = self.vm(rig, "create", '*"group exists"*) echo true;;'); self.assertEqual(r.returncode, 1); self.assertNotIn("vm create", log)
        self.assertRegex(self.vm(rig, "guard")[1], r"vm auto-shutdown .*--time \d{4}")     # not a shutdown inside the VM: that keeps billing
        self.assertIn("vm deallocate", self.vm(rig, "stop")[1])
        self.assertIn("rig@198.51.100.9", self.vm(rig, "login", self.AZ)[1])

    def test_push_archive_carries_real_scripts(self):
        for rig in RIGS:
            out = subprocess.run(f"tar -C {rig} --exclude=.git --exclude=runs --exclude=__pycache__ -hcz . | tar -tzv", shell=True, cwd=R, capture_output=True, text=True, check=True).stdout
            self.assertRegex(out, r"-rwx\S+ .* \./scripts/switch\.sh"); self.assertNotIn(" -> ", out); self.assertNotIn("./runs", out)

    def test_cuda_check_runs_on_every_card(self):
        self.assertIn(".target sm_75", (R / "cloud/cudatest.py").read_text())     # the lowest level here; newer cards compile it too

    def test_local_links_resolve(self):
        for md in [*R.glob("*.md"), *R.glob("*/README.md")]:
            for link in re.findall(r"\]\((?!https?:|#)([^)#]+)", md.read_text()):
                self.assertTrue((md.parent / link).exists(), f"{md.relative_to(R)}: {link}")

    def test_summary(self):
        with tempfile.TemporaryDirectory() as t:
            for n, (d, v, last) in enumerate([("stock", 100, "b"), ("rs", 90, "b"), ("stock", 100, "b"), ("rs", 100, "x")], 1):
                p = Path(t, f"{n}-{d}"); p.mkdir()
                (p / "bench.json").write_text(json.dumps([{"n_prompt": 512, "n_gen": 0, "avg_ts": v}, {"n_prompt": 0, "n_gen": 128, "avg_ts": v}]))
                (p / "serve.jsonl").write_text("\n".join(json.dumps({"arm": a, "geo": v, "shas": ["a", last]}) for a in ("plain", "draft")))
                (p / "dmesg-errors.txt").write_text("Xid 31\n" if n == 4 else "")
            out = summarize.report(summarize.load(t))
        self.assertIn("| server | 100.0 / 100.0 | 90.0 / 100.0 | 0.950 |", out)
        self.assertIn("plain: 3 of 4 nvdriver replies identical", out)
        self.assertIn("stock 0, nvdriver 1", out)


if __name__ == "__main__":
    unittest.main()
