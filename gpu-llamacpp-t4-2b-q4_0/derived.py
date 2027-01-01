"""Figures the article derives from the raw runs:  python3 derived.py > evidence/derived.txt   (from this directory)"""
import json, re, statistics as st, sys
from datetime import datetime
from pathlib import Path
sys.path.insert(0, "scripts")
from summarize import load
a = load("runs/2027-01-01-ab"); m = {d: {k: st.mean(x[k] for x in a[d]) for k in ("prompt 512", "generate 128", "server", "server, drafter")} for d in a}
for k in m["stock"]: print(f"{k}: NVIDIA {m['stock'][k]:.1f}, nvdriver {m['rs'][k]:.1f}, ratio {m['rs'][k]/m['stock'][k]:.3f}, {100*(m['rs'][k]/m['stock'][k]-1):+.1f}%")
for d in a: print(f"drafter gain on the T4, {d}: {m[d]['server, drafter']/m[d]['server']:.2f}x")
t = Path("evidence/rtx3050-ab-summary.txt").read_text()
g = {k: {d: st.mean(json.loads(v)) for d, v in re.findall(r"(stock|rs) (\[[^]]+\])", re.search(rf"^{k} .*", t, re.M)[0])} for k in ("plain", "draft")}
for k, n in (("plain", "server"), ("draft", "server, drafter")): print(f"RTX 3050 {k}: NVIDIA {g[k]['stock']:.1f} nvdriver {g[k]['rs']:.1f}; T4 / RTX 3050 on nvdriver {m['rs'][n]/g[k]['rs']:.2f}")
print(f"drafter gain on the RTX 3050, NVIDIA: {g['draft']['stock']/g['plain']['stock']:.2f}x, nvdriver: {g['draft']['rs']/g['plain']['rs']:.2f}x")
sd = {p.parent.name: next(round(x["stddev_ts"]) for x in json.loads(p.read_text()) if x["n_prompt"] == 512) for p in sorted(Path("runs/2027-01-01-ab").glob("*/bench.json"))}
print("512-token prompt, standard deviation over 5 repeats, tok/s:", sd)
v = {d: [next(x["samples_ts"] for x in json.loads(p.read_text()) if x["n_prompt"] == 512) for p in sorted(Path("runs/2027-01-01-ab").glob(f"*-{d}/bench.json"))] for d in a}
for n, pick in (("first repeat", lambda r: r[:1]), ("other four repeats", lambda r: r[1:])):
    x, y = (st.mean(st.mean(pick(r)) for r in v[d]) for d in ("stock", "rs")); print(f"512-token prompt, {n}: NVIDIA {x:.1f}, nvdriver {y:.1f}, {100*(y/x-1):+.1f}%")
w = [int(l.split()[2]) for p in sorted(Path("runs/2027-01-01-ab").glob("*/warm.txt")) for l in p.read_text().splitlines()]; print(f"tests started above 50 C: {len(w)} of {3*sum(map(len, v.values()))}, {min(w)} to {max(w)} C")
s = a["stock"][0]["shas"]; same = sum(x == y for x, y in zip(s["plain"], s["draft"], strict=True)); print(f"prompts whose reply is the same with and without the drafter: {same} of 6, different: {6-same}")
print("replies identical across all four parts:", all(x["shas"] == s for d in a for x in a[d]), "; replies compared per part: 12 (the third repeat of 6 prompts, with and without the drafter), 48 over 4 parts, 24 of them from nvdriver")
for k in ("plain", "draft"):   # the first reply in each log is the warm-up
    n = [int(x) for p in sorted(Path("runs/2027-01-01-ab").glob(f"*/server-{k}.log")) for x in re.findall(r"(?<!prompt) eval time =.*?/\s*(\d+) tokens", p.read_text())[1:]]
    print(f"reply length, {k}: longest {max(n)} tokens in {n.count(max(n))} of {len(n)} replies, the others {sorted(set(n) - {max(n)})}")
b = Path("evidence/build-times.txt").read_text(); f = lambda n: datetime.fromisoformat(re.search(rf"modified (\S+ \S{{8}})\S* \S+  \S*{n}$", b, re.M)[1])
print(f"llama.cpp build: {(f('llama-bench') - f('CMakeCache.txt')).total_seconds()/60:.0f} minutes")
r = json.loads(Path("runs/2027-01-01-serve/reply-draft.json").read_text())["timings"]; print(f"drafted {r['draft_n']}, accepted {r['draft_n_accepted']}, {100*r['draft_n_accepted']/r['draft_n']:.0f}%")
