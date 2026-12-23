# Benchmarks

Every figure here comes from `docs/results/`. Each cell is a mean over repeats;
`±` is the standard deviation across those repeats. Raw per-run rows are in
`bench_runs.csv` (340 rows) and `distributed/bench_runs_dist.csv` (52 rows), so
anything below can be recomputed rather than taken on trust. Sizes are in MiB
(1,048,576 bytes).

<!-- nav -->
<sub>[← README](../README.md) &nbsp;·&nbsp; [Architecture](ARCHITECTURE.md) &nbsp;·&nbsp; [Protocol](PROTOCOL.md) &nbsp;·&nbsp; Benchmarks &nbsp;·&nbsp; [Findings](FINDINGS.md) &nbsp;·&nbsp; [Security](SECURITY.md) &nbsp;·&nbsp; [Running](RUNNING.md)</sub>

---

## Method

| | |
|---|---|
| Runs recorded | **392** — 340 on loopback, 52 over Wi-Fi: 40 threading runs with two client machines, 12 parallel runs with one |
| Repeats | 10 per configuration on loopback, 5 (threading) and 3 (parallel) on hardware |
| Files received and CRC-verified | **2,935,076** |
| CRC mismatches | **0** |
| Reported | mean ± standard deviation, never a single sample |

**Controls.** The page cache is warmed before any timed run. In the Wi-Fi study,
threading modes are interleaved *within* each repeat rather than run in blocks,
so drift affects both equally, and clients are dealt alternately to the two
client machines. **The loopback sweep does not interleave**: it runs all of
`single`, then all of `multi`. Timing uses a monotonic clock, with the wall-clock span recorded alongside it.

[FINDINGS.md](FINDINGS.md) explains why each of those controls exists — each
one was added after it had already corrupted a result.

### Environments

| | Loopback | Wi-Fi |
|---|---|---|
| Server | WSL2, Core Ultra 5 125H, 18 logical cores | same host |
| Clients | same host | 2 × MacBook (macOS); one of them for the parallel runs |
| Link | loopback | 802.11, single subnet |
| Peak observed | ~2400 Mbit/s | 178 Mbit/s |

---

## 1. Threading — the headline comparison

Topic `cane`: 4,863 files, 57.9 MiB, no faults.

### Loopback

| clients | single, makespan | multi, makespan | single Mbit/s | multi Mbit/s |
|---:|---:|---:|---:|---:|
| 1 | 0.73 ±0.22 | 0.33 ±0.05 | 735 ±253 | 1521 ±226 |
| 2 | 0.81 ±0.26 | 0.40 ±0.08 | 1346 ±462 | 2532 ±391 |
| 4 | 2.43 ±0.44 | 1.04 ±1.18 | 823 ±133 | 3087 ±1298 |
| 8 | 4.01 ±1.12 | 1.45 ±0.59 | 1056 ±317 | **3361 ±1796** |

Speedup at 8 clients: **3.18×**

Treat that as an upper bound. With *one* client the mode should make no
difference, yet the table shows 2.1×, so part of the gap is run order.

### Three machines

| clients | single, makespan | multi, makespan | single Mbit/s | multi Mbit/s | speedup |
|---:|---:|---:|---:|---:|---:|
| 1 | 6.62 | 4.38 | 92 | 113 | 1.23× |
| 2 | 8.61 | 7.76 | 117 | 128 | 1.09× |
| 4 | 15.58 | 12.09 | 128 | 162 | 1.27× |
| 8 | 35.34 | 28.77 | 112 | 136 | **1.21×** |

**3.18× → 1.21×.** On loopback the bottleneck is CPU and extra threads convert
it directly into throughput. On a real link one thread already saturates the
medium, so the remaining headroom is small. The loopback figure is **2.6×** the real one.

![Threading advantage, loopback vs three machines](results/baseline_loopback_vs_3machine_advantage.svg)

![Aggregate throughput vs client count, loopback](results/baseline_throughput.svg)

![Aggregate throughput vs client count, three machines](results/baseline_3machine_throughput.svg)

---

## 2. Restart vs resume across the fault rate

Topic `scoiattolo`: 1,862 files, 24.2 MiB, **C = 2305 chunks**, on loopback. `p`
applies per 16 KiB chunk, so expected faults in a full pass is `C·p`. Every file
ends in its own short chunk, so C is counted per file; dividing the total size by
16 KiB gives 1,551, which is too low.

### restart

| p | expected faults/pass | makespan | Mbit/s | redundant MiB | × topic | reconnects |
|---:|---:|---:|---:|---:|---:|---:|
| 0 | 0.00 | 0.15 ±0.04 | 1404 | 0.0 | 0.00 | 0.0 |
| 0.0002 | 0.46 | 0.28 ±0.23 | 1106 | 6.3 ±10.6 | 0.26 | 0.6 |
| 0.0005 | 1.15 | 1.50 ±1.81 | 579 | 34.8 ±38.0 | 1.44 | 3.1 |
| 0.001 | 2.31 | 6.73 ±5.26 | 93 | 92.1 ±59.8 | 3.80 | 12.9 |
| 0.002 | 4.61 | **52.01 ±43.92** | 16 | **471.8 ±363.3** | **19.47** | 96.0 |

### resume

| p | expected faults/pass | makespan | Mbit/s | redundant MiB | reconnects |
|---:|---:|---:|---:|---:|---:|
| 0 | 0.00 | 0.86 ±0.22 | 260 | **0.0** | 0.0 |
| 0.0002 | 0.46 | 1.21 ±0.69 | 230 | **0.0** | 0.5 |
| 0.0005 | 1.15 | 1.05 ±0.66 | 236 | **0.0** | 1.7 |
| 0.001 | 2.31 | 3.03 ±1.04 | 76 | **0.0** | 5.4 |
| 0.002 | 4.61 | **3.33 ±3.10** | 98 | **0.0** | 8.0 |

Three things to read off this:

**Resuming clients read almost nothing twice.** The column rounds to zero. In the
50 runs, with up to 22 reconnects each, 11 re-read something, and never more than
32 KiB. No run had a CRC failure, so nothing was skipped either.

**Much of the time is waiting.** Each reconnect is preceded by a backoff that
reaches 500 ms after six reconnects and does not reset. At p = 0.002 that is about
46 of restart's 52 seconds, and 2.1 of resume's 3.3. Repeating the ten seeds with
`--backoff 0` gave 6.0 s against 1.3 s: a gap of about 4.6×, not 15×.

**Restart is superlinear.** From p = 0.001 to p = 0.002 the fault rate doubles
and the time goes up **7.7×** (6.73 → 52.01 s). And the deviation at p = 0.002
is 84% of the mean: restart is not merely slow, it is unpredictable, because
completion depends on the worst luck in the whole run rather than the average.

![Redundant bytes re-sent, restart vs resume](results/restart_vs_resume_redundant.svg)

![Throughput under fault injection, restart vs resume](results/restart_vs_resume_throughput.svg)

---

### What "redundant" counts

The figures above are counted by the **client**: payload it read, minus payload it
kept. When the server closes a connection that still has unread ACKs, the kernel
sends RST, and the client's kernel drops data that had arrived but was not read
yet. The client never sees those bytes, so it cannot count them. The server can.

Ten seeds at p = 0.002 with `--backoff 0`, counted on both sides (loopback, repeated
in December 2026; these rows are not in the archived CSV):

| Mean per run | restart | resume |
|---|---:|---:|
| payload the server sent | 520.2 MB | 30.6 MB |
| payload the client read | 520.2 MB | 25.4 MB |
| ratio, restart to resume, at the server | | **17.0×** |

So the saving is about 20× in bytes received and 17× in bytes sent. To repeat it,
start the server with `--csv` and sum its `payload_bytes` column. (These are MB of
1,000,000 bytes.)

---

## 3. The crossover, modelled and measured

Resume is not free. On an identical workload with **no faults**:

| implementation | makespan | Mbit/s | vs baseline | overhead % |
|---|---:|---:|---:|---:|
| baseline (multi-threaded) | 0.09 ±0.01 | **2384 ±350** | 1.00× | 0.458 |
| restart | 0.10 ±0.03 | 2228 ±521 | 0.93× | 0.458 |
| **resume** | 0.56 ±0.08 | **375 ±57** | **0.16×** | 0.619 |
| parallel, K=1 | 0.69 ±0.10 | 301 ±39 | 0.13× | 0.962 |
| parallel, K=4 | 0.53 ±0.04 | 387 ±31 | 0.16× | 0.962 |

*(This experiment exists so the comparison is like-for-like: the other tables
each use whichever topic suits what they measure, so their p = 0 rows sit on
different workloads and cannot be divided by one another.)*

![Fault-free throughput, all four implementations](results/faultfree_comparison_throughput.svg)

Resume costs **6.4×** in clean throughput. ACKs are not waited for and nothing is
synced by default, so neither explains it. The cost is mostly file-system work: a
checkpoint is created and renamed at the end of every file, 1,862 times here.
Writing the output to a RAM disk instead of ext4 cut resume from 1.38 s to 0.29 s
in a repeat (n = 6; baseline 0.23 s and 0.13 s). With `--fsync 1` it took 8.1 s.

The two designs do not differ by a constant factor. Restart needs one complete
pass without a fault, so its cost is **exponential in transfer length**, while
resume's is linear in the number of faults. Counting partial passes, the expected
number of chunks restart sends is `((1-p)^(-C) - 1) / p`. Setting that to 6.4 times
the topic:

```
((1-p)^(-C) - 1) / (p·C) = 6.4,   C = 2305   ⇒   p ≈ 0.0013
```

Measured:

| p | restart | resume | winner |
|---:|---:|---:|---|
| 0.001 | 93 Mbit/s | 76 Mbit/s | **restart** |
| 0.002 | 16 Mbit/s | 98 Mbit/s | **resume** |

**Mean throughput flips between 0.001 and 0.002, and the model says 0.0013.**

That is agreement, not proof. The model ignores backoff and resume's own cost per
fault. The measure matters too: by mean *time*, resume already wins at p = 0.001
(3.03 s against 6.73 s), because a few very fast restart runs lift the average
throughput. An earlier version of this page reached 0.0012 from C = 1551 and
`e^(C·p)`; the chunk count was too low and the formula charged every failed pass as
a full one, and the two errors nearly cancelled.

### Large files

Topic `gatto`, 144 MiB, where single files are big. At p = 0.0001 — a fault rate
**twenty times lower**:

| | makespan | Mbit/s | redundant MiB |
|---|---:|---:|---:|
| restart | 1.00 ±0.80 | 2208 | **156.0 ±156.2** |
| resume | 1.18 ±0.93 | 1287 | **0.0** |

Restart re-read 156 MiB — **more than the entire topic** — on roughly one expected
fault per pass. It was still slightly faster on average: loopback moves the extra
data almost for free. On a slow link the same bytes would decide the result.

---

## 4. Parallel connections

### Loopback, fault-free

| K | makespan | Mbit/s | speedup |
|---:|---:|---:|---:|
| 1 | 3.65 ±2.25 | 196 | 1.00× |
| 2 | 2.63 ±1.10 | 225 | 1.15× |
| 4 | 1.39 ±0.34 | 366 | **1.87×** |
| 8 | 1.68 ±1.01 | 337 | 1.72× |

**K=8 is worse than K=4.** With no latency to hide, additional connections
contend for the same CPU and pay coordination overhead for nothing.

### Wi-Fi, one client machine, fault-free

| K | makespan | Mbit/s | speedup |
|---:|---:|---:|---:|
| 1 | 54.88 | 9 | 1.00× |
| 2 | 32.82 | 15 | 1.67× |
| 4 | 18.87 | 26 | 2.91× |
| 8 | 10.29 | 47 | **5.33×** |

**1.72× → 5.33×, and still climbing at K=8** (n = 3 per row). The ceiling was never
found, so this is a trend, not a maximum. No file here reaches the 512 KiB split
threshold, so the gain comes from fetching several files at once, not from ranges.

![Parallel-connection speedup, loopback vs Wi-Fi](results/parallel_3machine_speedup.svg)

### Why the baseline is still faster

On the same files over the same kind of link, `baseline` with **one** connection
took 4.38 s (113 Mbit/s, section 1). `parallel` took 10.29 s at K = 8 and 54.88 s at
K = 1. The two experiments were not run side by side, but the gap is far too large
to be noise.

So a single TCP stream does not leave this link idle. The request pattern does.
`baseline` asks once and receives everything. `parallel` asks for one item, waits
for it to finish, then asks for the next, which costs a round trip per file:
(54.88 − 4.38) s over 4,863 files is about 10 ms each. K connections hide most of
that wait instead of removing it. A local test with 10 ms of added round-trip delay
showed the same shape: 200 small files took 2.70 s at K = 1, 0.46 s at K = 8 and
0.06 s with `baseline`.

The fix is to pipeline: send several requests without waiting. The server would
first need a request queue per socket, because today a second request would
overwrite the output of the first.

### Under faults

| K | makespan | Mbit/s | speedup | reconnects |
|---:|---:|---:|---:|---:|
| 1 | 3.26 ±0.98 | 161 | 1.00× | 5.7 |
| 4 | 1.49 ±0.20 | 331 | **2.06×** | 5.7 |

Same number of faults, **2.06× faster**, because a broken connection costs one
byte range while the other three keep working.

---

## 5. Runs behind each figure

| Figure | Runs |
|---|---:|
| Any single cell in the tables above | 10 (loopback), 3–5 (hardware) |
| 3.18× threading speedup | 20 |
| 1.21× threading speedup on hardware | 10 |
| restart vs resume at p = 0.002 | 20 |
| 6.4× clean-case cost of resume | 20 |
| 5.33× at K=8 on hardware | 6 |
| 0 CRC failures | **all 392 runs** |

---

## Reproducing

```bash
make bench                 # full sweep, writes to docs/results/
python3 bench/summarize.py # regenerate the summary tables
python3 bench/plot_results.py
```

The Wi-Fi runs need two or three hosts; `bench/run_dist.sh` drives them over
SSH. `docker compose up` approximates the shape on one machine, but containers
on a bridge network share a kernel, so those numbers sit closer to loopback
than to a real link — which is the entire point of the comparison above.

## A note on the first distributed pass

`docs/results/distributed_pass1/` holds 40 runs that are **biased**: all
single-threaded runs executed before all multi-threaded ones, with a cold page
cache at the start. It is kept, labelled, with its own README. The corrected
run is `docs/results/distributed/`. Deleting the flawed pass would hide a real
result about method, and the difference between the two is itself evidence that
the control matters.
