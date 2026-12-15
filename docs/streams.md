# Background streams

Import `z23cc/nativebit/streams` for ordered updates from background sources. A
`StreamGroup` owns the source handles and uses a [TaskGroup](../element/task_group.mbt)
to deliver updates on the UI thread. The package supports wasm, wasm-gc, JS,
and native. A producer can run on a native worker, in a browser adapter, or
anywhere that can expose a nonblocking inbox to the UI thread.

## Admission and delivery

Create a group with a maximum number of concurrent tickets and a release
callback. Start a stream with `start(ticket, open, after=cursor)`. Tickets
must increase across successful starts. When the group is full, `start`
returns false and leaves the ticket available for retry. `open` runs only
when a start is admitted.

Post producer updates from the UI thread. Each ticket has one pending slot.

| Update | Delivery |
| --- | --- |
| `Data(sequence, payload)` | Reliable and ordered. A fresh stream starts at sequence 1. Each admitted chunk advances the expected sequence by one. |
| `Progress(value)` | Replaceable. A later progress, data, or end update can supersede pending progress. |
| `End(Ok(()))` or `End(Err(error))` | Terminal. The handle is released when `poll()` delivers the update. |

Handle the result of each post.

| Result | Producer action |
| --- | --- |
| `Accepted` | Advance the producer after accepted data or end. |
| `Backpressured` | Keep the same data or terminal update for retry after the consumer polls. Progress can be omitted. |
| `Duplicate` | Drop a data replay at or below the admitted cursor. |
| `Gap(expected)` | Recover the missing sequence or fail the stream. |
| `Dropped` | Stop posting to this ticket. The ticket is unknown, cancelled, or already has an admitted end. |

`poll()` returns at most one update and rotates across ready tickets.
`cancel(ticket)` discards pending updates and releases the handle.
`dispose()` does the same for all tickets and closes admission permanently.
Release callbacks should signal cancellation without waiting for a worker to
exit. Keep all group operations and callbacks on the owning UI thread, and
keep the callbacks nonblocking and free of calls back into the group.

When bridging a worker, bound its inbox as well. Either keep an update in the
adapter until the group accepts it or drain the group before taking the next
update. The group bounds the number of pending values. The application
chooses payload sizes, worker queue limits, and retention for rendered data.

## Resume and UTF-8

Store the cursor after applying each delivered data update. To resume, open a
new ticket for the same logical stream with `after` set to that cursor. The
producer must be able to replay from the following sequence. Accepted but
unconsumed data may have been discarded by cancellation, so a producer's
last admitted sequence is unsuitable as a consumer checkpoint.

A source that already emits complete strings can post them as `Data`
payloads. For raw UTF-8, create a `Utf8Decoder::new(max_chunk_bytes)`. Feed
delivered byte chunks to `push` in sequence and append the returned text to
your consumer. A push may return an empty string when it ends inside a scalar.
The decoder carries up to three trailing bytes, preserves U+FEFF, and
rejects malformed or oversized chunks without changing its state. Call
`finish()` on a successful terminal update to catch a truncated final
scalar. Keep the decoder alongside its logical stream when resuming in
memory. For a cursor persisted independently of the decoder, checkpoint
only at a scalar boundary or replay from such a boundary.

## Run the macOS log viewer

From a source checkout on macOS with the MoonBit toolchain and Xcode command
line tools installed:

```sh
bash scripts/build_macos_host.sh
moon run examples/streams_demo --target native
```

The viewer shows a generated log feed from a native background worker with a
one-slot inbox. It retains the latest 12 entries. The play/pause button in
the window toolbar acts on the current stream state. **Pause** cancels the
current worker. **Resume** starts a new worker at the next sequence while
preserving the visible log and any undecoded bytes. Each entry deliberately
splits `✓` across two updates. After the final entry, **Replay** starts a
fresh feed. The worker never calls MoonBit.

The smoke command exercises the native worker, pause/resume between the
bytes of a scalar, bounded log retention, and completion without opening a
window.

```sh
moon run examples/streams_demo --target native -- --smoke
```

Verify the reusable package across all supported targets:

```sh
moon check streams --deny-warn --target all
moon test --package z23cc/nativebit/streams --deny-warn --target all
```
