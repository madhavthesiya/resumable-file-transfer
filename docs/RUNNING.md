# Running it

Building, every command-line option, Docker, and the three-machine setup.

<!-- nav -->
<sub>[← README](../README.md) &nbsp;·&nbsp; [Architecture](ARCHITECTURE.md) &nbsp;·&nbsp; [Protocol](PROTOCOL.md) &nbsp;·&nbsp; [Benchmarks](BENCHMARKS.md) &nbsp;·&nbsp; [Findings](FINDINGS.md) &nbsp;·&nbsp; [Security](SECURITY.md) &nbsp;·&nbsp; Running</sub>

[Build](#build) · [Commands](#commands) · [Options](#options) · [Reading the output](#reading-the-output) · [Docker](#docker) · [Three machines](#three-machines) · [Troubleshooting](#troubleshooting)

---

## Build

A C11 compiler and Python 3. That is the whole dependency list — the test corpus is generated
rather than vendored, so a fresh clone needs no download and no setup step.

```bash
git clone https://github.com/madhavthesiya/resumable-file-transfer.git
cd resumable-file-transfer
make                      # all four implementations
make test                 # 439 checks
make check                # test + sanitizers + fuzz, as CI runs it
```

| Target | Does |
|---|---|
| `make` | builds `server` and `client` in each of the four `src/` directories |
| `make test` | unit tests, then the four functional suites |
| `make check` | the above plus ASan/UBSan/TSan and the fuzzer |
| `make dataset` | generates `.dataset/` — boundary cases and degenerate topics |
| `make demo-dataset` | adds `.dataset/demo/` — larger corpus for benchmarks and the demo |
| `make bench` | the full benchmark sweep, writing to `docs/results/` |
| `make fuzz FUZZ_SECONDS=60` | the protocol fuzzer alone |
| `make clean` / `make distclean` | binaries and scratch / also the generated corpus |

> [!NOTE]
> **macOS builds the clients only.** The `resume` and `parallel` servers use `epoll` and
> `eventfd`, which are Linux-only. Use `make -C src/<impl> client` on a Mac; CI does exactly this
> and verifies all four clients run.

### A dataset is just a directory of directories

Each sub-directory is a topic, and its files are what a client receives. Point the server at any
such tree:

```
my-data/
├── images/      ← topic "images"
├── documents/   ← topic "documents"
└── archives/    ← topic "archives"
```

```bash
python3 tools/make_dataset.py --out /tmp/corpus --demo    # or bring your own
```

File contents are seeded on each file's path, so the corpus is byte-identical on every machine
and CRC values are stable.

---

## Commands

Run any binary with no arguments to get its usage. The four pairs differ only in what they add.

```bash
# baseline — threading comparison, no faults
./src/baseline/server  <port> <topics_root> [single|multi]
./src/baseline/client  <server_host> <port> <topic> <output_dir>

# restart — fault injection, client restarts from byte zero
./src/restart/server   <port> <topics_root> <failure_probability>
./src/restart/client   <server_host> <port> <topic> <output_dir>

# resume — fault injection, client resumes from its checkpoint
./src/resume/server    <port> <topics_root> <failure_probability>
./src/resume/client    <server_host> <port> <topic> <output_dir>

# parallel — resume over K connections, retrying only a broken range
./src/parallel/server  <port> <topics_root> <failure_probability>
./src/parallel/client  <server_host> <port> <topic> <output_dir> [K]
```

`<server_host>` accepts a DNS name as well as a dotted-quad address.
`<failure_probability>` is applied **per 16 KiB chunk**, not per transfer — see
[why that matters](BENCHMARKS.md#2-restart-vs-resume-across-the-fault-rate).

A worked example:

```bash
make demo-dataset
./src/resume/server 34000 .dataset/demo 0.001 &
./src/resume/client 127.0.0.1 34000 images /tmp/out
kill %1
```

---

## Options

Every option has a working default; none is required.

### Servers

| Option | Applies to | Default | Effect |
|---|---|---|---|
| `--chunk <uint>` | all | 16384 | file data bytes per message |
| `--idle <uint>` | resume, parallel | 60 | evict a session after N idle seconds |
| `--first-msg-ms <uint>` | resume | 5000 | drop a connection that sends no request for this long; 0 = never |
| `--seed <uint>` | restart, resume, parallel | time-based | pin the fault seed for a reproducible run |
| `--nodelay <int>` | all | 1 | 1 disables Nagle |
| `--sndbuf <int>` | all | kernel's | `SO_SNDBUF` in bytes |
| `--log <path>` | all | – | also append logs to a file |
| `--csv <path>` | all | – | append a per-transfer row |
| `--quiet` / `--verbose` | all | – | warnings only / debug detail |

### Clients

| Option | Applies to | Default | Effect |
|---|---|---|---|
| `--conns <int>` | parallel | 4 | parallel connections, same as the `K` positional |
| `--split <u64>` | parallel | 524288 | range-split files at or above N bytes |
| `--ckpt <uint>` | resume, parallel | 65536 | checkpoint every N bytes |
| `--fsync <int>` | resume, parallel | 0 | 1 syncs each checkpoint record, not the file data; much slower on small files |
| `--retries <uint>` | restart, resume, parallel | 500 | maximum reconnection attempts |
| `--backoff <uint>` | restart, resume, parallel | 10 | initial backoff ms, doubling to a 500 ms cap |
| `--recv-timeout-ms <uint>` | restart, resume, parallel | 30000 | treat this much silence from the server as a dropped connection; 0 = never |
| `--rcvbuf <int>` | all | kernel's | `SO_RCVBUF` in bytes |
| `--nodelay <int>` | all | 1 | 1 disables Nagle |
| `--log` / `--csv` / `--label` | all | – | log file, CSV row, tag for that row |
| `--quiet` | all | – | warnings and errors only |

> [!TIP]
> `--seed` on the server and `--label` on the client are what make a benchmark run reproducible
> and attributable. The seed is logged on every run, so any result — including a failure — can be
> replayed exactly.

---

## Reading the output

Every client prints one `RESULT` line:

```
RESULT case=resume topic=images status=ok files=1200 useful_bytes=28273250
  payload_bytes=28273250 redundant_bytes=0 wire_rx_bytes=28325586
  elapsed_s=0.262923 goodput_mbps=860.275 overhead_pct=0.1851
  reconnects=0 retries=0 faults=0 crc_ok=1200 crc_fail=0
```

| Field | Means |
|---|---|
| `useful_bytes` | file content actually delivered |
| `payload_bytes` | content sent, including anything sent more than once |
| `redundant_bytes` | the difference — **the headline number for restart vs resume** |
| `wire_rx_bytes` | everything received, including headers |
| `overhead_pct` | wire bytes above useful bytes |
| `reconnects` / `faults` | how many times the connection broke |
| `crc_ok` / `crc_fail` | files verified · **`crc_fail` must be 0** |

The server logs every connection with its peer address, which is what makes a three-machine run
self-evidencing:

```
10.100.77.122:50185: GET images (1200 files, 27.0 MB)
10.100.77.155:49821: GET images (1200 files, 27.0 MB)
```

---

## Docker

One image, both roles. Three containers on a bridge network reproduce the shape of the
three-machine study without three machines.

```bash
docker compose up --build              # 1 server + 2 client containers
docker compose --profile faults up     # restart and resume, side by side
docker compose --profile parallel up   # K parallel connections
docker compose down -v
```

Knobs, as environment variables:

```bash
MODE=single docker compose up          # single-threaded server
CLIENTS=4 docker compose up            # 4 clients per client container
PROB=0.002 docker compose --profile faults up
CONNS=8 TOPIC=archives docker compose --profile parallel up
```

Or run the image directly:

```bash
docker build -t rft .
docker run --rm -p 34000:34000 rft server          # IMPL=baseline by default
docker run --rm -e IMPL=resume -e PROB=0.001 rft server
```

> [!WARNING]
> Containers on a bridge network share a kernel, so these numbers sit closer to loopback than to
> a real link — which is the [entire point](BENCHMARKS.md) of the three-machine comparison.
> Use Docker to see the system work, not to measure it.

---

## Three machines

What the study actually used: one Linux server, two clients, one subnet.

**On the server**

```bash
hostname -I                                        # tell the clients this address
./src/baseline/server 34000 /path/to/corpus multi
```

**On each client**

```bash
./src/baseline/client <server-ip> 34000 images ./out
```

Run several clients at once on each machine to compare threading modes — the makespan is the
wall time until the last one finishes.

Four things that cost us an afternoon, so they are worth stating:

- **Campus wireless often has client isolation**, so two machines on it cannot address each other
  at all. A phone hotspot gives an ordinary private subnet.
- **A Windows host running the server under WSL2** needs `networkingMode=mirrored` in `.wslconfig`
  and an inbound firewall rule for the port range.
- **Warm the page cache before timing anything.** The same single-threaded round took 12 s cold
  and 5 s warm — more than half of an apparent speedup was disk caching. Run one throwaway
  transfer first.
- **Interleave the conditions.** Running all of mode A then all of mode B lets drift and cache
  state masquerade as a result. [What that cost us](FINDINGS.md#2-run-order-through-the-page-cache)

`bench/run_dist.sh` drives the whole sweep over SSH if you would rather not do it by hand.

---

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `Connection refused` | nothing listening | start the server; check the port |
| `Connection timed out` after exactly 10 s | SYN dropped — firewall or a host that vanished | open the port; the bound is `NET_CONNECT_TIMEOUT_MS` |
| `cannot resolve '<name>'` | DNS, or a typo | use an address, or fix resolution |
| `Address already in use` | previous server in `TIME_WAIT` | use the next port, or wait |
| `dataset not found` | wrong root | point at the directory *containing* the topics |
| `unknown topic` | topic is not a sub-directory of the root | `ls` the root; names are case-sensitive |
| `epoll.h: No such file` on macOS | building a Linux-only server | `make -C src/<impl> client` |
| `Permission denied` running a script | exec bit lost in transit | `chmod +x tests/*.sh bench/*.sh` |
| `bad interpreter: /bin/bash^M` | CRLF line endings | `.gitattributes` prevents this; re-clone |

Still stuck? The server's `--verbose` prints every message it handles, and the client's `--log`
keeps a copy.
