"""Figures an article derives from a rig's raw runs:  python3 scripts/derive.py runs/<date>-ab [other rig's ab run] > evidence/derived.txt"""
import json, re, statistics as st, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
from summarize import load
KEYS = ("prompt 512", "generate 128", "server", "server, drafter")


def means(run):
    a = load(run); return a, {d: {k: st.mean(x[k] for x in a[d]) for k in KEYS} for d in a}


def main(run, other=None):
    a, m = means(run); run = Path(run)
    for k in KEYS:
        s, r = m["stock"][k], m["rs"][k]
        print(f"{k}: NVIDIA {s:,.1f}, nvdriver {r:,.1f}, {100 * (r / s - 1):+.1f}%; largest gap between two runs on one driver {max(100 * (max(v) / min(v) - 1) for v in ([x[k] for x in a[d]] for d in a)):.1f}%")
    for d, n in (("stock", "NVIDIA"), ("rs", "nvdriver")): print(f"gain from the drafter, {n}: {m[d]['server, drafter'] / m[d]['server']:.2f}x")
    v = {d: [next(x["samples_ts"] for x in json.loads(p.read_text()) if x["n_prompt"] == 512) for p in sorted(run.glob(f"*-{d}/bench.json"))] for d in a}
    for n, pick in (("first repeat", lambda r: r[:1]), ("other four repeats", lambda r: r[1:])):
        x, y = (st.mean(st.mean(pick(r)) for r in v[d]) for d in ("stock", "rs")); print(f"512-token prompt, {n}: NVIDIA {x:,.1f}, nvdriver {y:,.1f}, {100 * (y / x - 1):+.1f}%")
    ref = a["stock"][0]["shas"]
    print("nvdriver replies identical to NVIDIA's:", sum(x == y for r in a["rs"] for k in ref for x, y in zip(r["shas"][k], ref[k], strict=True)), "of", sum(len(s) for r in a["rs"] for s in r["shas"].values()))
    print("prompts whose reply changes with the drafter:", sum(x != y for x, y in zip(ref["plain"], ref["draft"], strict=True)), "of", len(ref["plain"]))
    warm = [int(x.split()[2]) for p in run.glob("*/warm.txt") for x in p.read_text().splitlines()]; print("tests started above 50 C:", len(warm), "of 12")
    if other:
        _, o = means(other)
        for k in KEYS: print(f"against {Path(other).parts[-3]}, {k}, nvdriver: {m['rs'][k]:,.1f} / {o['rs'][k]:,.1f} = {m['rs'][k] / o['rs'][k]:.2f}x; NVIDIA: {m['stock'][k]:,.1f} / {o['stock'][k]:,.1f} = {m['stock'][k] / o['stock'][k]:.2f}x")


if __name__ == "__main__":
    main(*sys.argv[1:])
