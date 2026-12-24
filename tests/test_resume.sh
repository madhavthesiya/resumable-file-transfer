#!/bin/bash
# Functional tests for Part2 Case 2 (fault injection WITH session management).
#
#   ./test_resume.sh [topics_root] [work_dir]
#
# The headline check is quantitative: after N faults the redundant bytes must
# be bounded by roughly N checkpoint intervals, not by N whole attempts as in
# Case 1.  That bound is the entire justification for session management, so it
# is asserted rather than eyeballed.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"

ROOT=${1:-$HERE/../.dataset/synthetic}
WORK=${2:-$HERE/../.work/resume}
BIN="$HERE/../src/resume"
TOPIC=topic_alpha

rm -rf "$WORK"; mkdir -p "$WORK"
SRV_PID=""
cleanup() { [ -n "$SRV_PID" ] && kill -9 "$SRV_PID" 2>/dev/null; wait 2>/dev/null; }
trap cleanup EXIT

start_server() {                       # start_server <p> [extra args...]
    local p=$1; shift
    PORT=$(free_port 30600)
    "$BIN/server" "$PORT" "$ROOT" "$p" "$@" > "$WORK/srv_$p.log" 2>&1 &
    SRV_PID=$!
    wait_port "$PORT" || { bad "server (p=$p) failed to listen"; tail -5 "$WORK/srv_$p.log"; return 1; }
    note "server listening on $PORT with p=$p"
}
stop_server() { kill -INT "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null; SRV_PID=""; }

hdr "Case 2 - build and CLI contract"
( cd "$BIN" && make clean >/dev/null && make > "$WORK/build.log" 2>&1 )
elf=0
for f in "$BIN"/*; do
    [ -f "$f" ] || continue
    [ "$(head -c4 "$f" | od -An -tx1 | tr -d "[:space:]")" = "7f454c46" ] && elf=$((elf+1))
done
check_eq "make produced exactly 2 ELF executables" "2" "$elf"
"$BIN/server" 31998 "$ROOT" >/dev/null 2>&1
check_eq "server without failure_probability exits 2" "2" "$?"

hdr "Case 2 - p=0 behaves like Part I and leaves no checkpoint behind"
start_server 0 --quiet || exit 1
"$BIN/client" 127.0.0.1 "$PORT" "$TOPIC" "$WORK/p0" --quiet > "$WORK/p0.out" 2>&1
check_eq "client exit status" "0" "$?"
check_eq "status"                  "ok" "$(result_field "$WORK/p0.out" status)"
check_eq "reconnects at p=0"       "0"  "$(result_field "$WORK/p0.out" reconnects)"
check_eq "redundant bytes at p=0"  "0"  "$(result_field "$WORK/p0.out" redundant_bytes)"
check_eq "crc failures"            "0"  "$(result_field "$WORK/p0.out" crc_fail)"
compare_trees "$ROOT/$TOPIC" "$WORK/p0/$TOPIC" "p=0 output"
if [ -f "$WORK/p0/$TOPIC/.checkpoint" ]; then
    bad "a .checkpoint file was left behind after a successful transfer"
else
    ok "no .checkpoint left behind after success"
fi
# compare_trees uses diff -r, which would have flagged a stray .checkpoint, so
# its absence is also confirmed independently above.
note "ACKs sent: $(result_field "$WORK/p0.out" acks), checkpoints written: $(result_field "$WORK/p0.out" ckpts)"
stop_server

hdr "Case 2 - faults are resumed, and redundancy stays bounded"
for p in 0.001 0.005 0.02; do
    start_server "$p" --quiet --seed 555 || exit 1
    out="$WORK/p$p"
    "$BIN/client" 127.0.0.1 "$PORT" "$TOPIC" "$out" --quiet > "$WORK/p$p.out" 2>"$WORK/p$p.err"
    rc=$?
    check_eq "p=$p: client exit status" "0" "$rc"
    check_eq "p=$p: status"             "ok" "$(result_field "$WORK/p$p.out" status)"
    check_eq "p=$p: crc failures"       "0"  "$(result_field "$WORK/p$p.out" crc_fail)"
    compare_trees "$ROOT/$TOPIC" "$out/$TOPIC" "p=$p output"

    rec=$(result_field "$WORK/p$p.out" reconnects)
    red=$(result_field "$WORK/p$p.out" redundant_bytes)
    res=$(result_field "$WORK/p$p.out" resumes)
    note "p=$p: $rec fault(s)/reconnect(s), $res resume handshake(s), $red redundant bytes"

    # Each fault can cost at most one checkpoint interval (64 KiB) of rework,
    # plus one chunk (16 KiB) of slack.  Case 1 at the same fault count would
    # re-send whole multi-megabyte attempts instead.
    if [ "${rec:-0}" -gt 0 ]; then
        ok "p=$p: faults occurred and were resumed"
        limit=$(( rec * (65536 + 16384) ))
        if [ "${red:-0}" -le "$limit" ]; then
            ok "p=$p: redundancy $red <= bound $limit ($rec x 80 KiB)"
        else
            bad "p=$p: redundancy $red exceeds the $limit byte bound"
        fi
        if [ "${res:-0}" -lt 1 ]; then
            bad "p=$p: reconnected but performed no resume handshake"
        fi
    else
        note "p=$p: no fault fired this run"
    fi
    stop_server
done

hdr "Case 2 - killing the CLIENT mid-transfer and restarting it resumes"
# This is the test the checkpoint exists for: the client process dies, so its
# in-memory state is gone and only the on-disk record can save the work.
start_server 0 --quiet --chunk 512 --sndbuf 4096 || exit 1
KPORT=$PORT
NF=$(ls -1 "$ROOT/topic_beta" | wc -l)
"$BIN/client" 127.0.0.1 "$KPORT" topic_beta "$WORK/kill" --quiet --rcvbuf 4096 \
    > "$WORK/kill1.out" 2> "$WORK/kill1.err" &
CLI=$!
mid=0
for i in $(seq 1 500); do
    got=$(ls -1 "$WORK/kill/topic_beta" 2>/dev/null | grep -cv '^\.checkpoint' || true)
    if [ "$got" -ge 5 ] && [ "$got" -lt "$NF" ]; then mid=1; break; fi
    [ "$got" -ge "$NF" ] && break
    sleep 0.01
done
check_eq "client reached mid-transfer before being killed" "1" "$mid"
kill -9 "$CLI" 2>/dev/null; wait "$CLI" 2>/dev/null
part=$(ls -1 "$WORK/kill/topic_beta" | grep -cv '^\.checkpoint' || true)
note "client killed with SIGKILL after $part/$NF files"

if [ -f "$WORK/kill/topic_beta/.checkpoint" ]; then
    ok "a .checkpoint survived the SIGKILL"
    note "checkpoint contents:"
    sed 's/^/        /' "$WORK/kill/topic_beta/.checkpoint"
    ck_idx=$(sed -n 's/^file_idx=//p' "$WORK/kill/topic_beta/.checkpoint")
    if [ "${ck_idx:-0}" -ge 1 ]; then ok "checkpoint records real progress (file_idx=$ck_idx)"
    else bad "checkpoint records no progress"; fi
    if grep -q '^crc32=' "$WORK/kill/topic_beta/.checkpoint"; then
        ok "checkpoint carries its CRC line"
    else bad "checkpoint has no CRC line"; fi
else
    bad "no .checkpoint was written before the client was killed"
fi

# Restart the client with the identical command line; it must resume by itself.
"$BIN/client" 127.0.0.1 "$KPORT" topic_beta "$WORK/kill" --quiet --rcvbuf 4096 \
    > "$WORK/kill2.out" 2> "$WORK/kill2.err"
check_eq "restarted client exit status" "0" "$?"
check_eq "restarted client status"      "ok" "$(result_field "$WORK/kill2.out" status)"
res2=$(result_field "$WORK/kill2.out" resumes)
if [ "${res2:-0}" -ge 1 ]; then ok "the restart resumed an existing session ($res2 resume)"
else bad "the restart did not resume; it started over"; fi
# The resumed run must have fetched strictly less than the whole topic.
total=$(cd "$ROOT/topic_beta" && du -cb . | tail -1 | cut -f1)
got2=$(result_field "$WORK/kill2.out" payload_bytes)
if [ "${got2:-0}" -lt "${total:-0}" ]; then
    ok "the restart transferred only $got2 of $total bytes (it really resumed)"
else
    bad "the restart transferred $got2 bytes of a $total byte topic: no saving"
fi
compare_trees "$ROOT/topic_beta" "$WORK/kill/topic_beta" "resumed-after-kill output"
stop_server

hdr "Case 2 - a corrupt checkpoint is detected and ignored"
start_server 0 --quiet || exit 1
"$BIN/client" 127.0.0.1 "$PORT" topic_gamma "$WORK/corrupt" --quiet >/dev/null 2>&1
# Forge a checkpoint whose CRC line does not match its body.
mkdir -p "$WORK/corrupt/topic_gamma"
printf 'magic=IT305-CKPT1\nsession=0000000000001234\ntopic=topic_gamma\nfile_count=5\nfile_idx=2\nbyte_offset=999\ncrc32=deadbeef\n' \
    > "$WORK/corrupt/topic_gamma/.checkpoint"
"$BIN/client" 127.0.0.1 "$PORT" topic_gamma "$WORK/corrupt" > "$WORK/corrupt.out" 2>"$WORK/corrupt.err"
check_eq "a corrupt checkpoint does not stop the client" "0" "$?"
if grep -q "failed its CRC check" "$WORK/corrupt.err"; then
    ok "the corrupt checkpoint was detected by its CRC and ignored"
else
    bad "the corrupt checkpoint was not reported"; tail -3 "$WORK/corrupt.err"
fi
compare_trees "$ROOT/topic_gamma" "$WORK/corrupt/topic_gamma" "output after a corrupt checkpoint"

hdr "Case 2 - a stale session is refused and the client falls back to a fresh one"
# Point a valid-looking checkpoint at a session id the server has never heard
# of.  The server must refuse, and the client must start over by itself.
rm -rf "$WORK/stale"; mkdir -p "$WORK/stale/topic_gamma"
body='magic=IT305-CKPT1\nsession=00000000deadbee1\ntopic=topic_gamma\nfile_count=5\nfile_idx=1\nbyte_offset=0\n'
printf "$body" > "$WORK/stale/topic_gamma/.body"
crc=$(printf "$body" | python3 -c 'import sys,zlib;print("%08x"%zlib.crc32(sys.stdin.buffer.read()))')
{ printf "$body"; printf 'crc32=%s\n' "$crc"; } > "$WORK/stale/topic_gamma/.checkpoint"
rm -f "$WORK/stale/topic_gamma/.body"
"$BIN/client" 127.0.0.1 "$PORT" topic_gamma "$WORK/stale" > "$WORK/stale.out" 2>"$WORK/stale.err"
check_eq "client recovers from an unknown session" "0" "$?"
if grep -q "refused the resume" "$WORK/stale.err"; then
    ok "the server refused the stale resume and the client restarted"
else
    bad "the stale resume was not refused"; tail -5 "$WORK/stale.err"
fi
check_eq "the fallback transfer succeeded" "ok" "$(result_field "$WORK/stale.out" status)"
check_eq "one refusal was recorded" "1" "$(result_field "$WORK/stale.out" rejects)"
compare_trees "$ROOT/topic_gamma" "$WORK/stale/topic_gamma" "output after a refused resume"
stop_server

hdr "Case 2 - idle sessions are evicted"
start_server 0 --quiet --idle 1 || exit 1
IPORT=$PORT
"$BIN/client" 127.0.0.1 "$IPORT" topic_beta "$WORK/idle" --quiet --chunk 512 >/dev/null 2>&1 &
CLI=$!
sleep 0.05
kill -9 "$CLI" 2>/dev/null; wait "$CLI" 2>/dev/null
sleep 3.5                               # longer than --idle 1 plus the 1 s reap tick
if grep -qE "evicted .* idle session|evicted after" "$WORK/srv_0.log"; then
    ok "the reaper evicted the abandoned session"
else
    note "no eviction logged (the transfer may have completed before the kill)"
fi
stop_server

# ---- regressions ------------------------------------------------------------
# These need files of known sizes, so they serve small trees of their own.

serve_tree() {                         # serve_tree <root> <p> [extra args...]
    local root=$1 p=$2; shift 2
    PORT=$(free_port 30600)
    SRVLOG="$WORK/srv_tree.log"
    "$BIN/server" "$PORT" "$root" "$p" "$@" > "$SRVLOG" 2>&1 &
    SRV_PID=$!
    wait_port "$PORT" || { bad "server for $root failed to listen"; tail -5 "$SRVLOG"; return 1; }
}

hdr "Case 2 - a fault on the last chunk of a file does not count it twice"
# The server used to record "file 0, offset <size>" where the client says
# "file 1, offset 0".  The output was right; files, useful_bytes and crc_ok
# were not.  Faults are seeded, so these three runs always hit that boundary.
PETS="$WORK/pets_root"; mkdir -p "$PETS/pets"
head -c 40000  /dev/urandom > "$PETS/pets/cat.jpg"
head -c 200000 /dev/urandom > "$PETS/pets/dog.jpg"
: > "$PETS/pets/empty.txt"
boundary=0
for seed in 8 13 18; do
    serve_tree "$PETS" 0.08 --quiet --seed "$seed" || exit 1
    "$BIN/client" 127.0.0.1 "$PORT" pets "$WORK/eof$seed" --quiet --backoff 1 \
        > "$WORK/eof$seed.out" 2>&1
    check_eq "seed $seed: client exit status" "0" "$?"
    check_eq "seed $seed: files counted once" "3" "$(result_field "$WORK/eof$seed.out" files)"
    check_eq "seed $seed: useful bytes equal the topic size" "240000" \
             "$(result_field "$WORK/eof$seed.out" useful_bytes)"
    grep -qE 'offset (40000/40000|200000/200000)' "$SRVLOG" && boundary=$((boundary+1))
    if grep -q "clamping to what was sent" "$SRVLOG"; then
        bad "seed $seed: an honest client was clamped"
    else
        ok "seed $seed: the honest claim was accepted as it stood"
    fi
    stop_server
done
# Guards the test itself: without a boundary fault the checks above prove nothing.
check_eq "every seed really faulted at an end of file" "3" "$boundary"

hdr "Case 2 - a claim beyond what was sent is clamped"
BIGR="$WORK/big_root"; mkdir -p "$BIGR/big"
head -c 8000000 /dev/urandom > "$BIGR/big/a.bin"
head -c 4000000 /dev/urandom > "$BIGR/big/z.bin"
serve_tree "$BIGR" 0 --quiet --sndbuf 4096 || exit 1
got=$(python3 - "$PORT" <<'PY'
import socket, struct, sys
port = int(sys.argv[1])
def conn():
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
    s.settimeout(5); s.connect(("127.0.0.1", port)); return s
def msg(s):
    def exact(n):
        b = b""
        while len(b) < n:
            k = s.recv(n - len(b))
            if not k: raise EOFError
            b += k
        return b
    t, _, n = struct.unpack(">BBI", exact(6)); return t, exact(n)
s = conn(); s.sendall(struct.pack(">BBIH", 0x10, 0, 5, 3) + b"big")
sid = msg(s)[1][:8]
while msg(s)[0] != 0x04: pass                    # one data chunk is enough
s.close()
claim = 7999999
s = conn(); s.sendall(struct.pack(">BBI", 0x12, 0, 20) + sid + struct.pack(">IQ", 0, claim))
_, idx, off = struct.unpack(">QIQ", msg(s)[1])
print("clamped" if idx == 0 and 0 < off < claim else "idx=%d off=%d" % (idx, off))
PY
)
check_eq "a forged position is pulled back to what was sent" "clamped" "$got"
stop_server

hdr "Case 2 - damaged local data is discarded instead of failing for ever"
# The checkpoint says the first bytes of a.bin are good; they are not.  Without
# a recovery path every later run would resume, fail the CRC and stop.  Small
# buffers keep the server mid-topic, so its session is still alive.
serve_tree "$BIGR" 0 --quiet --chunk 1024 --sndbuf 4096 || exit 1
D="$WORK/damaged/big"; caught=0
for try in 1 2 3 4 5; do
    rm -rf "$WORK/damaged"
    "$BIN/client" 127.0.0.1 "$PORT" big "$WORK/damaged" --quiet --rcvbuf 4096 >/dev/null 2>&1 &
    CLI=$!
    until [ -f "$D/.checkpoint" ] || ! kill -0 "$CLI" 2>/dev/null; do :; done
    kill -9 "$CLI" 2>/dev/null; wait "$CLI" 2>/dev/null
    if grep -q '^file_idx=0$' "$D/.checkpoint" 2>/dev/null; then caught=1; break; fi
done
check_eq "client was killed inside the first file" "1" "$caught"
printf 'XXXX' | dd of="$D/a.bin" bs=1 seek=100 conv=notrunc 2>/dev/null
"$BIN/client" 127.0.0.1 "$PORT" big "$WORK/damaged" > "$WORK/damaged.out" 2> "$WORK/damaged.err"
check_eq "client recovers from damaged local data" "0" "$?"
check_eq "exactly one CRC mismatch was seen" "1" "$(grep -c 'CRC mismatch' "$WORK/damaged.err")"
check_eq "files reported after the recovery" "2" "$(result_field "$WORK/damaged.out" files)"
compare_trees "$BIGR/big" "$WORK/damaged/big" "output after the recovery"

# When the server's own copy is wrong a retry cannot help: fail once, cleanly.
printf 'XXXX' | dd of="$BIGR/big/a.bin" bs=1 seek=100 conv=notrunc 2>/dev/null
timeout 60 "$BIN/client" 127.0.0.1 "$PORT" big "$WORK/badsrv" > "$WORK/badsrv.out" 2> "$WORK/badsrv.err"
check_eq "a file changed on the server is a failure" "1" "$?"
check_eq "it is not fetched again and again" "1" "$(result_field "$WORK/badsrv.out" attempts)"
if [ -f "$WORK/badsrv/big/.checkpoint" ]; then bad "the failed run left a checkpoint behind"
else ok "the failed run left no checkpoint behind"; fi
stop_server

hdr "Case 2 - a topic name with a space can resume"
# The name was written whole but read back with %s, which stops at a space, so
# the checkpoint of such a topic was always rejected and all progress lost.
SPR="$WORK/spaced_root"
mkdir -p "$SPR/my  pets"
head -c  40000 /dev/urandom > "$SPR/my  pets/a.bin"
head -c 200000 /dev/urandom > "$SPR/my  pets/b.bin"
serve_tree "$SPR" 0.08 --quiet --seed 60 || exit 1
caught=0
for try in $(seq 1 20); do
    rm -rf "$WORK/spaced"
    "$BIN/client" 127.0.0.1 "$PORT" "my  pets" "$WORK/spaced" --quiet --retries 0 >/dev/null 2>&1
    if grep -q '^file_idx=1$' "$WORK/spaced/my  pets/.checkpoint" 2>/dev/null; then caught=1; break; fi
done
check_eq "a transfer stopped after its first file" "1" "$caught"
"$BIN/client" 127.0.0.1 "$PORT" "my  pets" "$WORK/spaced" --quiet > "$WORK/spaced.out" 2> "$WORK/spaced.err"
check_eq "the next run succeeds" "ok" "$(result_field "$WORK/spaced.out" status)"
check_eq "its checkpoint was accepted" "0" "$(grep -c malformed "$WORK/spaced.err")"
got=$(result_field "$WORK/spaced.out" useful_bytes)
if [ "${got:-240000}" -lt 240000 ]; then ok "it resumed: only $got of 240000 bytes were still missing"
else bad "it started again from zero ($got bytes)"; fi
compare_trees "$SPR/my  pets" "$WORK/spaced/my  pets" "output of a topic with spaces"
stop_server

hdr "Case 2 - counters are right after a server restart"
# A new server does not know the session, so the topic is fetched again.  Files
# finished before the restart used to be counted twice, which hid the waste.
start_server 0 --quiet --chunk 512 --sndbuf 4096 || exit 1
RPORT=$PORT
"$BIN/client" 127.0.0.1 "$RPORT" topic_beta "$WORK/srvrestart" --quiet --rcvbuf 4096 \
    > "$WORK/srvrestart.out" 2> "$WORK/srvrestart.err" &
CLI=$!
mid=0
for i in $(seq 1 500); do
    idx=$(sed -n 's/^file_idx=//p' "$WORK/srvrestart/topic_beta/.checkpoint" 2>/dev/null)
    [ "${idx:-0}" -ge 3 ] && { mid=1; break; }
    kill -0 "$CLI" 2>/dev/null || break
    sleep 0.01
done
check_eq "the client had finished some files" "1" "$mid"
kill -9 "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null
"$BIN/server" "$RPORT" "$ROOT" 0 --quiet --chunk 512 --sndbuf 4096 > "$WORK/srv_again.log" 2>&1 &
SRV_PID=$!
wait_port "$RPORT" || bad "restarted server failed to listen"
wait "$CLI"
check_eq "client exit status" "0" "$?"
check_eq "the resume was refused once" "1" "$(grep -c 'refused the resume' "$WORK/srvrestart.err")"
check_eq "each file is counted once" "$NF" "$(result_field "$WORK/srvrestart.out" files)"
size=$(find "$ROOT/topic_beta" -type f -printf '%s\n' | awk '{s+=$1} END {print s}')
check_eq "useful bytes equal the topic size" "$size" "$(result_field "$WORK/srvrestart.out" useful_bytes)"
red=$(result_field "$WORK/srvrestart.out" redundant_bytes)
if [ "${red:-0}" -gt 0 ]; then ok "the repeated bytes are reported as redundant ($red)"
else bad "the repeated bytes were hidden"; fi
compare_trees "$ROOT/topic_beta" "$WORK/srvrestart/topic_beta" "output after a server restart"
stop_server

hdr "Case 2 - a server that freezes counts as a dropped connection"
# A stopped process still has a live TCP connection: no FIN and no RST arrive,
# so only a receive limit can notice it.  Small buffers keep it mid-transfer.
start_server 0 --quiet --chunk 512 --sndbuf 4096 || exit 1
timeout 60 "$BIN/client" 127.0.0.1 "$PORT" topic_beta "$WORK/frozen" --quiet --rcvbuf 4096 \
    --recv-timeout-ms 300 > "$WORK/frozen.out" 2> "$WORK/frozen.err" &
CLI=$!
until [ -f "$WORK/frozen/topic_beta/.checkpoint" ] || ! kill -0 "$CLI" 2>/dev/null; do :; done
kill -STOP "$SRV_PID"
sleep 1
kill -CONT "$SRV_PID"
if wait "$CLI"; then ok "client finished after the server came back"
else bad "client did not recover from a frozen server"; tail -5 "$WORK/frozen.err"; fi
if grep -q "no data from the server for 300 ms" "$WORK/frozen.err"; then ok "the silence was noticed"
else bad "the silence was not reported"; fi
rec=$(result_field "$WORK/frozen.out" reconnects)
if [ "${rec:-0}" -ge 1 ]; then ok "it reconnected and resumed ($rec reconnect(s))"
else bad "it never reconnected"; fi
compare_trees "$ROOT/topic_beta" "$WORK/frozen/topic_beta" "output after a frozen server"
stop_server

hdr "Case 2 - a slow client gets all its data, and keeps its session until then"
# The whole topic fits into the socket buffers, so the server is done sending
# long before this client has read it.  The server used to close after 500 ms
# of silence and forget the session: the next ACK was answered with a reset, the
# buffered data was lost, and a resume was refused.
SLOW="$WORK/slow_root"; mkdir -p "$SLOW/slow"
head -c 100000 /dev/urandom > "$SLOW/slow/a.bin"
serve_tree "$SLOW" 0 --quiet --sndbuf 400000 || exit 1
got=$(python3 - "$PORT" <<'PY'
import socket, struct, sys, time
port = int(sys.argv[1])
def exact(s, n):
    b = b""
    while len(b) < n:
        k = s.recv(n - len(b))
        if not k: raise EOFError
        b += k
    return b
def msg(s):
    t, _, n = struct.unpack(">BBI", exact(s, 6)); return t, exact(s, n)
def start(rcvbuf=0):
    s = socket.socket(); s.settimeout(5)
    if rcvbuf: s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, rcvbuf)
    s.connect(("127.0.0.1", port))
    s.sendall(struct.pack(">BBIH", 0x10, 0, 6, 4) + b"slow"); return s, msg(s)[1][:8]
def ack(sid): return struct.pack(">BBI", 0x15, 0, 20) + sid + struct.pack(">IQ", 0, 16384)
# 1. Two pauses longer than the old limit, with an ACK after each.
s, sid = start(); data = 0; end = "reset"
try:
    for _ in range(2):
        time.sleep(0.8); s.sendall(ack(sid))
    time.sleep(0.2)
    while True:
        t, p = msg(s)
        if t == 0x04: data += len(p)
        if t == 0x05: end = "done"; break
except (OSError, EOFError): pass
s.close()
def resume(sid):
    time.sleep(0.3)
    s = socket.create_connection(("127.0.0.1", port)); s.settimeout(5)
    s.sendall(struct.pack(">BBI", 0x12, 0, 20) + sid + struct.pack(">IQ", 0, 16384))
    idx = struct.unpack(">QIQ", msg(s)[1])[1]
    return "refused" if idx == 0xffffffff else "resumed"
# 2. Drop the connection with everything still unread, then resume.
s, sid = start(); time.sleep(0.8); s.close(); r2 = resume(sid)
# 3. Say goodbye (FIN) while most of the data has not even arrived, then resume.
k, sid = start(4096); time.sleep(0.8); k.shutdown(socket.SHUT_WR); r3 = resume(sid)
print("%s %d,%s,%s" % (end, data, r2, r3))
PY
)
check_eq "a slow reader receives everything" "done 100000" "$(echo "$got" | cut -d, -f1)"
check_eq "a client that dropped with unread data can resume" "resumed" "$(echo "$got" | cut -d, -f2)"
check_eq "a client that closed before the data arrived can resume" "resumed" "$(echo "$got" | cut -d, -f3)"
stop_server

hdr "Case 2 - a connection that sends no request is dropped"
start_server 0 --quiet --first-msg-ms 500 || exit 1
took=$(python3 - "$PORT" <<'PY'
import socket, sys, time
s = socket.create_connection(("127.0.0.1", int(sys.argv[1]))); s.settimeout(5)
t = time.monotonic()
try:
    s.recv(1); print(int((time.monotonic() - t) * 1000))
except socket.timeout:
    print(99999)
PY
)
if [ "$took" -ge 400 ] && [ "$took" -lt 3000 ]; then ok "silent peer dropped after $took ms (limit 500)"
else bad "silent peer was not dropped near its 500 ms limit ($took ms)"; fi
"$BIN/client" 127.0.0.1 "$PORT" topic_gamma "$WORK/afterdrop" --quiet > "$WORK/afterdrop.out" 2>&1
check_eq "a normal client still works" "ok" "$(result_field "$WORK/afterdrop.out" status)"
stop_server

hdr "Case 2 - concurrent clients with faults"
start_server 0.003 --quiet --seed 99 || exit 1
pids=(); n=4
for ((i = 0; i < n; i++)); do
    "$BIN/client" 127.0.0.1 "$PORT" "$TOPIC" "$WORK/conc$i" --quiet \
        > "$WORK/conc$i.out" 2> "$WORK/conc$i.err" &
    pids+=($!)
done
allok=1
for p in "${pids[@]}"; do wait "$p" || allok=0; done
if [ $allok -eq 1 ]; then ok "all $n concurrent clients completed"
else bad "a concurrent client failed"; tail -8 "$WORK"/conc*.err; fi
badtrees=0
for ((i = 0; i < n; i++)); do
    diff -r "$ROOT/$TOPIC" "$WORK/conc$i/$TOPIC" >/dev/null 2>&1 || badtrees=$((badtrees+1))
done
check_eq "every concurrent output tree is byte-identical" "0" "$badtrees"
tr_=0; tred=0
for ((i = 0; i < n; i++)); do
    r=$(result_field "$WORK/conc$i.out" reconnects); tr_=$((tr_ + ${r:-0}))
    d=$(result_field "$WORK/conc$i.out" redundant_bytes); tred=$((tred + ${d:-0}))
done
note "$tr_ fault(s) across $n clients, $tred redundant bytes in total"
# Each client must have had its own session; a shared or crossed session would
# show up as a CRC failure or a diff, both already checked above.
sess=$(grep -c "new session" "$WORK/srv_0.003.log" || true)
note "server opened $sess session(s)"
if kill -0 "$SRV_PID" 2>/dev/null; then ok "server survived all injected faults"
else bad "server died during fault injection"; fi
stop_server

hdr "Case 2 vs Case 1 - redundancy under an identical fault pattern"
# Same topic, same p, same seed, both cases.  This is the headline comparison
# of Part II, so it is asserted here as well as measured by the benchmark.
C1="$HERE/../src/restart"
( cd "$C1" && make >/dev/null 2>&1 )
SEED=31337
P=0.004
start_server "$P" --quiet --seed "$SEED" || exit 1
"$BIN/client" 127.0.0.1 "$PORT" "$TOPIC" "$WORK/cmp_c2" --quiet > "$WORK/cmp_c2.out" 2>&1
c2_rc=$?
stop_server
PORT=$(free_port 30900)
"$C1/server" "$PORT" "$ROOT" "$P" --quiet --seed "$SEED" > "$WORK/cmp_c1_srv.log" 2>&1 &
SRV_PID=$!
wait_port "$PORT" || bad "Case 1 server failed to listen"
"$C1/client" 127.0.0.1 "$PORT" "$TOPIC" "$WORK/cmp_c1" --quiet > "$WORK/cmp_c1.out" 2>&1
c1_rc=$?
stop_server

check_eq "Case 2 comparison run succeeded" "0" "$c2_rc"
check_eq "Case 1 comparison run succeeded" "0" "$c1_rc"
r1=$(result_field "$WORK/cmp_c1.out" redundant_bytes)
r2=$(result_field "$WORK/cmp_c2.out" redundant_bytes)
f1=$(result_field "$WORK/cmp_c1.out" reconnects)
f2=$(result_field "$WORK/cmp_c2.out" reconnects)
note "Case 1: $f1 fault(s), $r1 redundant bytes"
note "Case 2: $f2 fault(s), $r2 redundant bytes"
if [ "${f2:-0}" -gt 0 ] && [ "${r2:-0}" -lt "${r1:-1}" ]; then
    ok "session management cut redundant bytes from $r1 to $r2"
elif [ "${f2:-0}" -eq 0 ]; then
    note "no faults fired in the Case 2 run, so there is nothing to compare"
else
    bad "Case 2 redundancy ($r2) is not below Case 1 ($r1)"
fi

summary "PART 2 CASE 2"
