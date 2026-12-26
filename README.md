<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg">
    <img alt="resumable-file-transfer" src="docs/assets/logo-light.svg" height="64">
  </picture>
</p>

<p align="center">
  <strong>A fault-tolerant file-distribution system in C11, built four times over.</strong><br>
  A client asks for a <em>topic</em> and the server streams every file in it, CRC-verified,<br>
  surviving connections that break mid-transfer — and every number here says how it was measured.
</p>

<p align="center">
  <a href="https://github.com/madhavthesiya/resumable-file-transfer/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/madhavthesiya/resumable-file-transfer/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="C11" src="https://img.shields.io/badge/C-C11-blue">
  <img alt="platform" src="https://img.shields.io/badge/platform-Linux%20%7C%20macOS%20client-lightgrey">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-green"></a>
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> &nbsp;·&nbsp;
  <a href="#results">Results</a> &nbsp;·&nbsp;
  <a href="#how-it-works">How it works</a> &nbsp;·&nbsp;
  <a href="#decisions-worth-defending">Decisions</a> &nbsp;·&nbsp;
  <a href="#documentation">Documentation</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/stats-dark.svg">
    <img alt="20x less traffic under faults, 498 MiB to 24 MiB received. Zero CRC mismatches across 2,935,076 files received. 5.33x throughput from 1 to 8 connections over Wi-Fi. 392 benchmark runs, 340 on loopback and 52 over Wi-Fi." src="docs/assets/stats-light.svg" width="100%">
  </picture>
</p>

<p align="center">
  <a href="https://youtu.be/OrVb5daHLWg"><img src="docs/demo/preview.gif" alt="The same 1,200-file folder sent twice with the same chance of a break. Starting over, the client receives 250 MB. Resuming, it receives 28 MB. The folder is 28 MB." width="100%"></a><br>
  <a href="https://youtu.be/OrVb5daHLWg"><strong>Watch the 75-second demo</strong></a> &nbsp;·&nbsp; <a href="https://youtu.be/Nev4J_OYEPs">Full version, 2 minutes</a>
</p>

The project set out to compare restarting a broken transfer against resuming it. The more
durable result was about **measurement**: two of the benchmarks, run on one machine and then
over Wi-Fi, gave very different answers, wrong in opposite directions.

> [!IMPORTANT]
> **Not a production file-transfer tool.** No authentication, no encryption, and CRC-32 detects
> accidental corruption rather than tampering. Sessions live in memory and are lost on restart.
> For real deployments use `rsync` or `rclone`. Use this to see how resumable transfer is built
> and proven — and what it costs. [Threat model](docs/SECURITY.md) · [Known limitations](#known-limitations)

## Inside

<table>
  <tr>
    <td width="50%" valign="top">
      <b>Resume that re-sends almost nothing</b><br>
      A broken transfer continues from its last checkpoint. Across 50 runs with up to 22 reconnects, no client read more than <b>32 KiB</b> twice. <a href="#results">Measured</a>
    </td>
    <td width="50%" valign="top">
      <b>A client that is never trusted</b><br>
      A resuming client claims a byte offset; the server takes <code>min(claimed, sent)</code>, the tightest bound the server can justify from what it knows. <a href="docs/ARCHITECTURE.md#6-a-resuming-client-is-not-trusted-clamp-to-sent-not-acknowledged">Why <em>sent</em>, not <em>acked</em></a>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>Benchmarks that caught themselves lying</b><br>
      Loopback overstated threading 2.6× and understated parallel connections 3.1×. A cold page cache doubled a result. A clock ran backwards. <a href="docs/FINDINGS.md">All four</a>
    </td>
    <td valign="top">
      <b>Survives a killed client</b><br>
      Checkpoints are written to a temporary file, then <code>rename()</code>d, so the next run finds a record that is wholly old or wholly new. Power loss is a different matter: nothing is synced by default. <a href="docs/ARCHITECTURE.md#7-checkpoints-write-a-temporary-file-then-rename">Details</a>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>One thread per client, not per connection</b><br>
      K parallel connections share a session, served by one <code>epoll</code> thread reading with <code>pread</code>. Server threads stay O(clients), and per-socket state needs no lock. <a href="docs/ARCHITECTURE.md#9-parallel-transfers-one-thread-per-client-not-per-connection">Details</a>
    </td>
    <td valign="top">
      <b>Tested by trying to break it</b><br>
      442 checks, ASan/UBSan/TSan, and a fuzzer against the three decoders that consume bytes a stranger chose. All on every push. <a href="#correctness">Details</a>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>A crossover with a model behind it</b><br>
      A simple restart model puts the break-even fault rate near p ≈ 0.0013. The measured inversion falls inside 0.001–0.002. <a href="docs/BENCHMARKS.md#3-the-crossover-modelled-and-measured">The derivation</a>
    </td>
    <td valign="top">
      <b>Runs on three machines, or in three containers</b><br>
      The real study used a Linux server and two macOS clients. <code>docker compose up</code> reproduces the shape on one. <a href="#quick-start">Quick start</a>
    </td>
  </tr>
</table>

> [!TIP]
> **If you read one page:** [the four ways the measurements lied](docs/FINDINGS.md) — a cold cache
> that doubled a speedup, a single sample that was 2.9× off, a clock that ran backwards, and
> loopback itself.

## Quick start

A C11 compiler and Python 3. Nothing else — the test corpus is generated, not vendored.

```bash
git clone https://github.com/madhavthesiya/resumable-file-transfer.git
cd resumable-file-transfer
make                 # builds all four implementations
make test            # generates a corpus, runs 442 checks
```

Move some files:

```bash
make demo-dataset
./src/baseline/server 34000 .dataset/demo multi &
./src/baseline/client 127.0.0.1 34000 images /tmp/out
kill %1
```

The client prints a `RESULT` line with bytes moved, elapsed time, throughput and `crc_fail=0`.
The host may be a DNS name as well as an address.

Three nodes without three machines:

```bash
docker compose up --build            # 1 server, 2 client containers
docker compose --profile faults up   # restart vs resume, side by side
```

[All options and build details](docs/RUNNING.md) &nbsp;·&nbsp; [Reproducing the benchmarks](docs/BENCHMARKS.md#reproducing)

## Results

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/results/baseline_loopback_vs_3machine_advantage-dark.svg">
    <img alt="Bar chart. The multi-threading advantage is 3.18x on loopback and 1.21x across three machines." src="docs/results/baseline_loopback_vs_3machine_advantage.svg" width="100%">
  </picture>
</p>

| Optimisation | Loopback said | Wi-Fi said | |
|---|---:|---:|---|
| Thread per client | **3.18×** | **1.21×** | overstated 2.6× |
| 8 parallel connections | **1.72×** | **5.33×** | understated 3.1× |

Same workload, different bottleneck. Loopback has almost no propagation delay, so it flatters
anything that hides CPU work and penalises anything that exists to hide latency. **Tested on one
laptop, this project would have shipped two wrong conclusions.**

The threading runs used two client machines, the parallel runs one. Two cautions apply. The
loopback threading runs were not interleaved, so part of the 3.18× may be run order. And 5.33× is
measured against the parallel client's own K = 1, which is slow: on the same files the plain
baseline, with one connection, reached 113 Mbit/s against 47 for K = 8.
[Why, and what would fix it](docs/BENCHMARKS.md#why-the-baseline-is-still-faster)

### Restart vs resume

The original question. Same fault rate, same 24 MiB topic, faults injected per 16 KiB chunk at
p = 0.002, on loopback, mean of 10 seeded runs:

| | restart | resume |
|---|---:|---:|
| Bytes received | 498.4 MiB | **24.4 MiB** |
| Of those, received more than once | 471.8 MiB | **< 0.01 MiB** |
| Completion time | 52.0 s | **3.33 s** |
| Received beyond the topic size | 1956 % | **0.77 %** |

Most of the time gap is waiting: clients back off for up to 500 ms before each reconnect, which is
about 46 of the 52 seconds. With `--backoff 0` the same seeds took 6.0 s against 1.3 s. And these are
counts at the client. The server sends about 5 MB per run that dies in socket buffers when a
connection is reset ([details](docs/BENCHMARKS.md#what-redundant-counts)).

<details>
<summary><b>The full sweep across the fault rate</b></summary>
<br>

**restart** — no checkpoint, so a fault restarts the whole topic

| p | faults/pass | makespan | Mbit/s | redundant MiB | × topic | reconnects |
|---:|---:|---:|---:|---:|---:|---:|
| 0 | 0.00 | 0.15 ±0.04 | 1404 | 0.0 | 0.00 | 0.0 |
| 0.0002 | 0.46 | 0.28 ±0.23 | 1106 | 6.3 ±10.6 | 0.26 | 0.6 |
| 0.0005 | 1.15 | 1.50 ±1.81 | 579 | 34.8 ±38.0 | 1.44 | 3.1 |
| 0.001 | 2.31 | 6.73 ±5.26 | 93 | 92.1 ±59.8 | 3.80 | 12.9 |
| 0.002 | 4.61 | **52.01 ±43.92** | 16 | **471.8 ±363.3** | 19.47 | 96.0 |

**resume** — continues from the last checkpoint

| p | faults/pass | makespan | Mbit/s | redundant MiB | reconnects |
|---:|---:|---:|---:|---:|---:|
| 0 | 0.00 | 0.86 ±0.22 | 260 | **0.0** | 0.0 |
| 0.0002 | 0.46 | 1.21 ±0.69 | 230 | **0.0** | 0.5 |
| 0.0005 | 1.15 | 1.05 ±0.66 | 236 | **0.0** | 1.7 |
| 0.001 | 2.31 | 3.03 ±1.04 | 76 | **0.0** | 5.4 |
| 0.002 | 4.61 | **3.33 ±3.10** | 98 | **0.0** | 8.0 |

Mean ± standard deviation over 10 repeats.

</details>

**Where resume loses.** With no faults at all it costs **6.4× throughput** — 2384 → 375 Mbit/s —
mostly because it creates and renames a checkpoint file at the end of every file, and this topic is
1,862 small ones. Restart's cost grows exponentially with transfer length, so past some fault rate it
must lose. A simple model puts that point near p ≈ 0.0013, and measured throughput flips between
p = 0.001 and p = 0.002. [The model and its limits](docs/BENCHMARKS.md#3-the-crossover-modelled-and-measured)

**Limits of these numbers.** The faults are synthetic: a server closing connections, on
loopback only. One wireless topology, one subnet — "real network" and
"wireless" cannot be separated from this data. The parallel speedup had not plateaued at K = 8,
so 5.33× is a trend, not a ceiling. Loopback figures come from a laptop under WSL2 and vary
run to run, which is why every cell carries a deviation.

[Full method, all results, and the first biased pass we kept](docs/BENCHMARKS.md)

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.svg">
    <img alt="Server and client. The server builds an immutable topic table before listening, accepts with one thread per client, tracks sessions in a mutex-guarded table and injects faults per 16 KiB chunk. Data flows over TCP in 16 KiB chunks behind a 6-byte big-endian header, acknowledged with REQ_ACK. The client writes to disk while folding bytes into a running CRC-32, checkpoints every 64 KiB with an atomic rename, and on a break reconnects and claims a position the server clamps." src="docs/assets/architecture-light.svg" width="100%">
  </picture>
</p>

The server scans the dataset once, before `listen()`, sorting each topic's files and computing a
CRC-32 for each. That table is never mutated again, so serving a request takes no lock. A client
asks for a topic by name, and files arrive in 16 KiB chunks behind a fixed 6-byte header.

Everything after that is about what happens when the connection breaks.

### The four implementations

Each adds one idea to the one before. They are separate programs rather than one binary behind
flags, so each reads start to finish without tracing conditionals, and no benchmark comparison
shares a code path a flag might skip.

| | Adds | On a broken connection |
|---|---|---|
| [`src/baseline/`](src/baseline/) | thread per client | fails |
| [`src/restart/`](src/restart/) | probabilistic fault injection | deletes what it received, starts at file 0 |
| [`src/resume/`](src/resume/) | sessions + checkpoints | continues from the last checkpoint |
| [`src/parallel/`](src/parallel/) | K connections, byte ranges | retries only the broken range |

How much that costs in code is itself a result: adding fault handling to the 533-line baseline
server added 174 lines and removed 182, because the fault path threads through every send and every
partial write. **Resumability is not a feature you bolt on.**

## Decisions worth defending

**A resuming client is not trusted.** It reports a position; the server takes
`min(claimed, actually_sent)`. A client cannot hold bytes that were never transmitted, so *sent* is
the tightest bound the server can justify, and using it rather than *acknowledged* avoids re-sending data the client already has on disk.
→ [`src/resume/server.c:534`](src/resume/server.c#L534)

**Position is `(file_index, byte_offset)`, and finishing file 5 is `(6, 0)`.** Never `(5, size)`.
If file 6 were zero-length the two would be indistinguishable, and a resume could skip or
duplicate a file. The rule has to hold on both sides at every moment: the server once recorded
`(5, size)` when a fault hit the last chunk of a file, and files were counted twice until a
regression test pinned it.

**`p` is per 16 KiB chunk, not per transfer.** This is what makes restart's cost *exponential* in
transfer length while resume's stays linear in the number of faults, so the two do not differ by a
constant factor.
→ [`src/common/fault_inject.c`](src/common/fault_inject.c) — 54 lines

**`connect()` is bounded, and resolves names.** A host that drops SYNs says nothing, and a
blocking connect waits out the kernel's retry schedule — over two minutes. It is now driven
non-blocking against a deadline, which also removes the `EINTR`-retry trap: an interrupted
`connect()` keeps running, so calling it again returns `EALREADY`.
→ [`src/common/netutil.c:137`](src/common/netutil.c#L137)

[Every decision, including the alternatives rejected](docs/ARCHITECTURE.md)

## Correctness

| | |
|---|---|
| Benchmark runs recorded | **392** — 340 loopback, 52 over Wi-Fi (40 on three machines, 12 on two) |
| Files received and CRC-verified | **2,935,076** |
| CRC mismatches | **0** |
| Redundant bytes read by a `resume` client | at most 32 KiB per run in the fault sweep, 80 KiB in any run |
| Automated checks | **442** — 120 unit, 322 across four functional suites |
| Sanitizers | ASan, UBSan, TSan — over `baseline`, and over `resume` and `parallel` with faults |
| Fuzzing | payload readers, framing, name safety |
| CI | gcc · clang · macOS client · containers · every push |

The fuzzer targets the only code that consumes bytes a stranger chose. It asserts invariants
rather than merely waiting for a crash: the payload cursor never passes the end, a declared
length above the limit is always rejected, and any name containing `/` or equal to `.` or `..`
is always refused.

```bash
make check                   # test + sanitizers + fuzz, as CI runs it
make fuzz FUZZ_SECONDS=60
```

## Known limitations

Stated here rather than left to be discovered.

- **Sessions live in memory.** A server restart loses them; the client's resume is refused and it
  starts a fresh session.
- **No authentication or encryption.** CRC-32 detects accidental corruption, not tampering.
  [Where TLS would attach](docs/SECURITY.md#if-this-were-to-be-deployed)
- **IPv4 only.** The server binds `AF_INET`; the client resolves A records only.
- **Not safe against power loss.** Nothing is synced by default, and `--fsync 1` syncs only the
  checkpoint record. A final CRC check catches the damage and the topic is fetched again.
- **`parallel` waits one round trip per file.** On many small files it is slower than `baseline`
  at every K measured. Pipelining requests is the fix, and is not implemented.
- **The parallel speedup had not plateaued at K = 8**, so that figure is a trend.
- **One network topology was measured.**

## Documentation

| Page | Read it for |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | every design decision, and the alternatives rejected |
| [Protocol](docs/PROTOCOL.md) | wire format, message catalogue, state machine |
| [Benchmarks](docs/BENCHMARKS.md) | method, all results, the crossover derivation |
| [Findings](docs/FINDINGS.md) | four ways the measurements lied, and how each was caught |
| [Security](docs/SECURITY.md) | threat model, what is and is not defended |
| [Running it](docs/RUNNING.md) | options, Docker, the three-machine setup |

[Contributing](CONTRIBUTING.md) &nbsp;·&nbsp; [The original academic report](docs/academic-report.pdf)

## Origin

Built as the term project for IT305 (Computer Networks) by a six-person team formed from lab
groups 88 and 92. **Madhav Thesiya** led the project and owned the wire protocol, the session and
resume design, the benchmark harness and the three-machine study. Contributions from Meet
Virugama (topic table, threading), Krish Vamja (fault injection), Pritkumar Zania (session
state), Om Sutariya (checkpoint persistence) and Shlok Ukani (parallel connections) are recorded
in [docs/contributions.csv](docs/contributions.csv).

This repository restructures that work for public use: the implementations were renamed from
their assignment labels, the build and tests were made self-contained, and CI, containerisation
and fuzzing were added. The graded submission is preserved unchanged in
[docs/academic-report.pdf](docs/academic-report.pdf).

<br>

<p align="center">
  <sub>Made by <a href="https://www.linkedin.com/in/madhavthesiya/">Madhav Thesiya</a>
  &nbsp;·&nbsp; <a href="LICENSE">MIT License</a></sub>
</p>
