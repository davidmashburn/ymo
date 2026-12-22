# Durable local ymo reconnect trial

From the ymo root, run `pixi run experiments/local_sync/run.sh` with a C11
compiler and SQLite development files available. The runner builds one
executable and launches three successive pairs of Mojo processes. It checks
both exit codes per phase and removes the private temporary directory on exit.

Each process owns one replica. The server writes only `server.db` and the
client writes only `client.db`. Each audits its own log before and after the
exchange. The only communication is through a private Unix-domain socket.
A new socket and new processes start each phase. Only the two databases carry
state across restarts.

1. **Cut.** The server seeds `[1,2,3,4,5]`. The client commits the deletion of
   3, sends the frame length and one payload byte, then shuts down its write
   side. The server rejects the truncated frame before journal admission.
   The server has one receipt and the client has two when both exit.
2. **Resume.** Fresh replicas recover different arrays with equal state
   vectors. They exchange diffs anyway. The client's delete-only diff must
   match the Yjs v1 fixture from `tests/simulated.mojo`. Both now see
   `[1,2,4,5]`. The server inserts 7 in the gap and both reach revision 3.
   The client also rejects a 4097-byte length without waiting for a body.
3. **Retry.** Two more processes check all three durable receipts. Each
   retries its last local edit with the original request ID and stale base,
   then resends the original wire diff. The receiver compares the bytes
   against its own stored update and retries admission. Both journal heads
   must stay at 3. Both replicas compare visible values, clocks and delete sets.

The script assigns fixed stream, actor and command IDs to the three original
operations. Only the author uses `Journal.edit`. The other replica uses
`Journal.receive`. A reverse diff containing already-known deletes must leave
the sender's snapshot unchanged. It creates no new edit or receipt.

The Mojo `Channel` in `local_channel.mojo` can also drive a separate test
program. Include this directory on the Mojo import path and link
`transport.c`. Call `local_start` once per process, pass its listener to
`Channel` and close the server listener after accepting. The channel owns
the connected descriptor. Run one pair per private working directory and
remove `peer.sock` between launches.

Each frame carries a four-byte big-endian length and 1–4096 payload bytes.
The C shim limits each read and write to two bytes to exercise fragmented
headers and payloads. A 15-second process alarm bounds blocking socket calls.

## Observed run

On Darwin arm64 with Mojo 1.1.0 and Apple Clang 21, ten complete trials
passed with alternating launch order. A separate read-only SQLite check
confirmed the expected IDs and unchanged rows across retries. The Mojo
1.2.0 run also passed with request binding enabled. Opposite peers retain
different local/remote bindings for the same operation and update bytes.
Output order within each phase may vary.

```text
client cut head 2 [1,2,4,5] clock 5
server cut head 1 [1,2,3,4,5] clock 5
server resume head 3 [1,2,7,4,5] clock 6
client resume head 3 [1,2,7,4,5] clock 6
server retry head 3 [1,2,7,4,5] clock 6
client retry head 3 [1,2,7,4,5] clock 6
```

## Trust boundary

Directory permissions restrict access, but another process running as the
same user could connect. The fixed exchange order assumes two cooperative
peers. This trial provides no authentication, agent command endpoint, daemon
or network listener. An untrusted agent would need a separate host interface
that verifies the actor, allowed operation, document and revision before
creating edits. Both peers exit normally after a deliberately broken frame.
Crash injection during SQLite commit is covered separately by `tests/journal.sh`.
