///|
#borrow(out_entries_u64)
extern "C" fn nb_host_peek_dispatch(
  app_handle : Int64,
  wait_ms : Int32,
  out_entries_u64 : FixedArray[UInt64],
  max_entries : Int32,
) -> Int32 = "nb_host_peek_dispatch"

///|
extern "C" fn nb_host_consume_dispatch_entry(
  app_handle : Int64,
  channel : UInt32,
  payload_handle : UInt64,
) = "nb_host_consume_dispatch_entry"

///|
#borrow(out_buf, out_req_bytes)
extern "C" fn nb_host_take_event_group(
  app_handle : Int64,
  group_handle : UInt64,
  out_buf : FixedArray[Byte],
  out_cap : Int32,
  out_req_bytes : FixedArray[Int32],
) -> Int32 = "nb_host_take_event_group"

///|
#borrow(out_meta4, out_u64, out_xy2, out_str_buf, out_str_bytes)
extern "C" fn nb_host_take_host_command(
  app_handle : Int64,
  cmd_handle : UInt64,
  out_meta4 : FixedArray[UInt32],
  out_u64 : FixedArray[UInt64],
  out_xy2 : FixedArray[Float],
  out_str_buf : FixedArray[Byte],
  str_cap : Int32,
  out_str_bytes : FixedArray[Int32],
) -> Int32 = "nb_host_take_host_command"

///|
extern "C" fn nb_host_ack_barrier(app_handle : Int64, acked_serial : UInt64) = "nb_host_ack_barrier"

///|
extern "C" fn nb_host_retire_barrier(app_handle : Int64, exact_serial : UInt64) = "nb_host_retire_barrier"

///|
extern "C" fn nb_host_app_confirm_quit(
  app_handle : Int64,
  quit_token : UInt64,
) -> Int32 = "nb_host_app_confirm_quit"

///|
extern "C" fn nb_host_app_accept_quit(
  app_handle : Int64,
  quit_token : UInt64,
) -> Int32 = "nb_host_app_accept_quit"

///|
extern "C" fn nb_host_app_cancel_quit(
  app_handle : Int64,
  quit_token : UInt64,
) -> Int32 = "nb_host_app_cancel_quit"

///|
#borrow(out_buf)
extern "C" fn nb_host_poll_events(
  app_handle : Int64,
  wait_ms : Int32,
  out_buf : FixedArray[Byte],
  out_cap : Int32,
) -> Int32 = "nb_host_poll_events"

///|
/// Pull-based drain of the C→MoonBit binary event ring (`wait_ms < 0` blocks with 0% idle CPU once
/// `NSApp` is bootstrapped by window creation; returns immediately with `[]` before any window exists).
/// Reuses an internal buffer (0 bytes allocated on empty wakes, zero intermediate copy on decode).
/// Optional `on_live_resize` is invoked strictly on the main thread during macOS modal window-border
/// live resize (coalesced before CoreAnimation's transaction commit, non-reentrant).
pub fn AppContext::poll_events(
  self : AppContext,
  wait_ms~ : Int32 = 0,
  on_live_resize? : () -> Unit,
) -> Array[@engine.HostEvent] raise HostError {
  if self.handle == 0L {
    return []
  }
  let nested = self.in_poll
  if !nested {
    self.in_poll = true
  }
  let prev_hook = active_live_resize_hooks.get(self.handle)
  let hooked = match on_live_resize {
    Some(cb) => {
      active_live_resize_hooks[self.handle] = cb
      nb_host_set_live_resize_callback(self.handle, fn(h) {
        nb_live_resize_trampoline(h)
      })
      true
    }
    None => false
  }

  let mut cur_wait = wait_ms
  let mut n : Int32 = -1
  let mut used_buf = if nested { self.resize_poll_buf } else { self.poll_buf }
  let mut attempts = 0
  while attempts < 6 {
    used_buf = if nested { self.resize_poll_buf } else { self.poll_buf }
    n = nb_host_poll_events(self.handle, cur_wait, used_buf, used_buf.length())
    if n == -2 {
      // NB_POLL_BUFFER_TOO_SMALL: future-proof growth up to 1 MiB (v1 max record is 65535B)
      let next_cap = used_buf.length() * 2
      if next_cap > 1048576 {
        break
      }
      let grown = FixedArray::make(next_cap, b'\x00')
      if nested {
        self.resize_poll_buf = grown
      } else {
        self.poll_buf = grown
      }
      cur_wait = 0
      attempts = attempts + 1
      continue
    }
    break
  }

  if hooked {
    match prev_hook {
      Some(old) => active_live_resize_hooks[self.handle] = old
      None => {
        active_live_resize_hooks.remove(self.handle)
        nb_host_clear_live_resize_callback(self.handle)
      }
    }
  }
  if !nested {
    self.in_poll = false
  }

  if n == -3 {
    raise CommandPending
  }
  guard n >= 0 else { raise EventPollFailed }
  if n == 0 {
    return []
  }
  let events = try @engine.decode_event_ring(used_buf, byte_len=n) catch {
    _ => raise EventPollFailed
  } noraise {
    evs => evs
  }
  for ev in events {
    match ev {
      Key(_, _, _, _, _, _, _, _, _, _, interps) =>
        for i = 0; i < interps.length(); i = i + 1 {
          match interps[i] {
            SpillRef(spill_id) =>
              match @bindings.resolve_ime_spill(self.handle, spill_id) {
                Some(resolved) => interps[i] = resolved
                None => raise EventPollFailed
              }
            _ => ()
          }
        }
      _ => ()
    }
  }
  events
}

///|
fn decode_length_prefixed_utf8_strings(
  buf : FixedArray[Byte],
  byte_len : Int32,
  count : Int32,
) -> Array[String] {
  let out : Array[String] = []
  let mut off = 0
  let limit = if byte_len < buf.length() { byte_len } else { buf.length() }
  if limit <= 0 {
    return out
  }
  let mut remaining = count
  while remaining > 0 && off <= limit - 4 {
    let slen = buf[off].to_int() |
      (buf[off + 1].to_int() << 8) |
      (buf[off + 2].to_int() << 16) |
      (buf[off + 3].to_int() << 24)
    off = off + 4
    if slen < 0 || slen > limit - off {
      break
    }
    let slice = Bytes::makei(slen, fn(i) { buf[off + i] })
    out.push(@utf8.decode_lossy(slice))
    off = off + slen
    remaining = remaining - 1
  }
  out
}

///|
/// Drain the app-level 64-bit sequenced dispatch ledger in strict arrival order, returning both
/// `HostEvent` groups and out-of-band `HostCommand` items together with the highest 64-bit
/// focus-barrier serial observed in this batch (`docs/phase3-spec.md` §2.1).
pub fn AppContext::poll_dispatch(
  self : AppContext,
  wait_ms~ : Int32 = 0,
  on_live_resize? : () -> Unit,
) -> @host.DispatchBatch raise HostError {
  if self.handle == 0L {
    return { items: [], max_barrier_serial: 0UL, }
  }
  if self.pending_poll_error {
    self.pending_poll_error = false
    raise EventPollFailed
  }
  let nested = self.in_poll
  if !nested {
    self.in_poll = true
  }
  let prev_hook = active_live_resize_hooks.get(self.handle)
  let hooked = match on_live_resize {
    Some(cb) => {
      active_live_resize_hooks[self.handle] = cb
      nb_host_set_live_resize_callback(self.handle, fn(h) {
        nb_live_resize_trampoline(h)
      })
      true
    }
    None => false
  }

  let max_entries = self.dispatch_buf.length() / 3
  let count = nb_host_peek_dispatch(
    self.handle,
    wait_ms,
    self.dispatch_buf,
    max_entries,
  )

  if hooked {
    match prev_hook {
      Some(old) => active_live_resize_hooks[self.handle] = old
      None => {
        active_live_resize_hooks.remove(self.handle)
        nb_host_clear_live_resize_callback(self.handle)
      }
    }
  }
  if !nested {
    self.in_poll = false
  }

  guard count >= 0 else { raise EventPollFailed }
  if count == 0 {
    return { items: [], max_barrier_serial: 0UL, }
  }

  // Entries are peeked non-destructively and consumed one-by-one only AFTER exact-size payload
  // retrieval succeeds; any failure retains unconsumed entries & barriers for lossless recovery.
  let items : Array[@host.DispatchItem] = []
  let mut max_barrier : UInt64 = 0UL
  let meta4 : FixedArray[UInt32] = FixedArray::make(4, 0U)
  let u64_out : FixedArray[UInt64] = FixedArray::make(1, 0UL)
  let xy2 : FixedArray[Float] = FixedArray::make(2, 0.0)
  let req_bytes_out : FixedArray[Int32] = FixedArray::make(1, 0)
  let str_bytes_out : FixedArray[Int32] = FixedArray::make(1, 0)

  for i = 0; i < count; i = i + 1 {
    let barrier_serial = self.dispatch_buf[i * 3 + 0]
    let chan_win = self.dispatch_buf[i * 3 + 1]
    let channel = (chan_win & 0xFFFFFFFFUL).to_uint()
    let win_id = ((chan_win >> 32) & 0xFFFFFFFFUL).to_uint()
    let payload_handle = self.dispatch_buf[i * 3 + 2]
    if channel == 1U {
      // NB_DISPATCH_CHAN_EVENT_RING
      let mut used_buf = if nested {
        self.resize_poll_buf
      } else {
        self.poll_buf
      }
      req_bytes_out[0] = 0
      let mut n = nb_host_take_event_group(
        self.handle,
        payload_handle,
        used_buf,
        used_buf.length(),
        req_bytes_out,
      )
      if n == -2 {
        let needed = req_bytes_out[0]
        if needed > used_buf.length() && needed <= 67108864 {
          let grown = FixedArray::make(needed, b'\x00')
          if nested {
            self.resize_poll_buf = grown
          } else {
            self.poll_buf = grown
          }
          used_buf = grown
          n = nb_host_take_event_group(
            self.handle,
            payload_handle,
            used_buf,
            used_buf.length(),
            req_bytes_out,
          )
        }
      }
      if n < 0 {
        if !items.is_empty() {
          break
        }
        raise EventPollFailed
      }
      if n == 0 {
        // Purged/tombstoned between peek and take: trim ONLY this handle's tombstone (never consume a live follower!).
        nb_host_consume_dispatch_entry(self.handle, 1U, payload_handle)
      } else {
        let events = try @engine.decode_event_ring(used_buf, byte_len=n) catch {
          _ => {
            // Payload was already removed by take_event_group and is irrecoverable:
            // consume it and retire ONLY its exact barrier (never earlier prefix barriers!).
            nb_host_consume_dispatch_entry(self.handle, 1U, payload_handle)
            if barrier_serial != 0UL {
              nb_host_retire_barrier(self.handle, barrier_serial)
            }
            if !items.is_empty() {
              self.pending_poll_error = true
              break
            }
            raise EventPollFailed
          }
        } noraise {
          evs => evs
        }
        let mut spill_ok = true
        for ev in events {
          match ev {
            Key(_, _, _, _, _, _, _, _, _, _, interps) =>
              for j = 0; j < interps.length(); j = j + 1 {
                match interps[j] {
                  SpillRef(spill_id) =>
                    match @bindings.resolve_ime_spill(self.handle, spill_id) {
                      Some(resolved) => interps[j] = resolved
                      None => {
                        spill_ok = false
                        break
                      }
                    }
                  _ => ()
                }
              }
            _ => ()
          }
          if !spill_ok {
            break
          }
        }
        if !spill_ok {
          // Discard any remaining unread SpillRefs owned by this abandoned group.
          for ev in events {
            match ev {
              Key(_, _, _, _, _, _, _, _, _, _, interps) =>
                for j = 0; j < interps.length(); j = j + 1 {
                  match interps[j] {
                    SpillRef(rem_sid) => {
                      let _ = @bindings.resolve_ime_spill(self.handle, rem_sid)
                    }
                    _ => ()
                  }
                }
              _ => ()
            }
          }
          // Payload was already removed by take_event_group and references a missing spill:
          // consume it and retire ONLY its exact barrier; return valid prefix then report error on next poll.
          nb_host_consume_dispatch_entry(self.handle, 1U, payload_handle)
          if barrier_serial != 0UL {
            nb_host_retire_barrier(self.handle, barrier_serial)
          }
          if !items.is_empty() {
            self.pending_poll_error = true
            break
          }
          raise EventPollFailed
        }
        nb_host_consume_dispatch_entry(self.handle, 1U, payload_handle)
        if barrier_serial > max_barrier {
          max_barrier = barrier_serial
        }
        if !events.is_empty() {
          items.push(Events(win_id, events))
        }
      }
    } else if channel == 2U {
      // NB_DISPATCH_CHAN_HOST_CMD
      str_bytes_out[0] = 0
      let mut ok = nb_host_take_host_command(
        self.handle,
        payload_handle,
        meta4,
        u64_out,
        xy2,
        self.cmd_str_buf,
        self.cmd_str_buf.length(),
        str_bytes_out,
      )
      if ok == -2 {
        let needed = str_bytes_out[0]
        if needed > self.cmd_str_buf.length() && needed <= 67108864 {
          self.cmd_str_buf = FixedArray::make(needed, b'\x00')
          ok = nb_host_take_host_command(
            self.handle,
            payload_handle,
            meta4,
            u64_out,
            xy2,
            self.cmd_str_buf,
            self.cmd_str_buf.length(),
            str_bytes_out,
          )
        }
      }
      if ok < 0 {
        if !items.is_empty() {
          break
        }
        raise EventPollFailed
      }
      nb_host_consume_dispatch_entry(self.handle, 2U, payload_handle)
      if ok == 1 && barrier_serial > max_barrier {
        max_barrier = barrier_serial
      }
      if ok == 1 {
        let kind = meta4[0]
        let cw_id = meta4[1]
        let u32_arg = meta4[2]
        let status_or_cnt = meta4[3]
        let packed_len = str_bytes_out[0]
        if kind == 1U {
          items.push(Command(AppQuitRequested(u64_out[0])))
        } else if kind == 2U {
          items.push(Command(MenuCommand(cw_id, u64_out[0], u32_arg)))
        } else if kind == 8U {
          items.push(Command(ToolbarAction(cw_id, u32_arg)))
        } else if kind == 3U {
          let req_id = u64_out[0]
          let d_status : FixedArray[UInt32] = FixedArray::make(1, 0U)
          let d_count : FixedArray[UInt32] = FixedArray::make(1, 0U)
          let d_bytes : FixedArray[Int32] = FixedArray::make(1, 0)
          let mut rd = nb_host_dialog_read(
            self.handle,
            req_id,
            d_status,
            d_count,
            self.cmd_str_buf,
            self.cmd_str_buf.length(),
            d_bytes,
          )
          if rd == -2 {
            let needed = d_bytes[0]
            if needed > self.cmd_str_buf.length() && needed <= 67108864 {
              self.cmd_str_buf = FixedArray::make(needed, b'\x00')
              rd = nb_host_dialog_read(
                self.handle,
                req_id,
                d_status,
                d_count,
                self.cmd_str_buf,
                self.cmd_str_buf.length(),
                d_bytes,
              )
            }
          }
          let res : @host.DialogResult = if rd == 1 {
            nb_host_dialog_release(self.handle, req_id)
            if d_status[0] == 0U {
              Cancelled
            } else if d_status[0] == 1U {
              Selected(
                decode_length_prefixed_utf8_strings(
                  self.cmd_str_buf,
                  d_bytes[0],
                  d_count[0].reinterpret_as_int(),
                ),
              )
            } else {
              let errs = decode_length_prefixed_utf8_strings(
                self.cmd_str_buf,
                d_bytes[0],
                1,
              )
              Failed(if errs.is_empty() { "dialog failed" } else { errs[0] })
            }
          } else if rd < 0 {
            // Finalized native dialog record exceeded the 64 MiB read buffer cap or errored:
            // ALWAYS release the native record and surface explicit Failed (never empty Selected([])!).
            nb_host_dialog_release(self.handle, req_id)
            Failed("dialog result exceeds 64 MiB buffer limit")
          } else if status_or_cnt == 0U {
            Cancelled
          } else if status_or_cnt == 1U {
            Selected(
              decode_length_prefixed_utf8_strings(
                self.cmd_str_buf,
                packed_len,
                u32_arg.reinterpret_as_int(),
              ),
            )
          } else {
            let errs = decode_length_prefixed_utf8_strings(
              self.cmd_str_buf,
              packed_len,
              1,
            )
            Failed(if errs.is_empty() { "dialog failed" } else { errs[0] })
          }
          items.push(Command(DialogCompleted(req_id, res)))
        } else if kind == 4U {
          let paths = decode_length_prefixed_utf8_strings(
            self.cmd_str_buf,
            packed_len,
            status_or_cnt.reinterpret_as_int(),
          )
          if u32_arg == 1U && paths is [text] {
            items.push(Command(TextDropped(cw_id, xy2[0], xy2[1], text)))
          } else if u32_arg == 0U {
            items.push(Command(FilesDropped(cw_id, xy2[0], xy2[1], paths)))
          }
        }
      }
    } else if channel == 3U {
      // NB_DISPATCH_CHAN_AX_ACTION
      let ax_meta3 : FixedArray[UInt32] = FixedArray::make(3, 0U)
      let ax_pk : FixedArray[UInt64] = FixedArray::make(1, 0UL)
      let ax_len : FixedArray[Int32] = FixedArray::make(1, 0)
      let mut ok = nb_host_take_ax_action(
        self.handle,
        payload_handle,
        ax_meta3,
        ax_pk,
        self.cmd_str_buf,
        self.cmd_str_buf.length(),
        ax_len,
      )
      if ok == -2 {
        let needed = ax_len[0]
        if needed > self.cmd_str_buf.length() && needed <= 67108864 {
          self.cmd_str_buf = FixedArray::make(needed, b'\x00')
          ok = nb_host_take_ax_action(
            self.handle,
            payload_handle,
            ax_meta3,
            ax_pk,
            self.cmd_str_buf,
            self.cmd_str_buf.length(),
            ax_len,
          )
        }
      }
      if ok < 0 {
        if !items.is_empty() {
          break
        }
        raise EventPollFailed
      }
      nb_host_consume_dispatch_entry(self.handle, 3U, payload_handle)
      if ok == 1 && barrier_serial > max_barrier {
        max_barrier = barrier_serial
      }
      if ok == 1 {
        let blen = ax_len[0]
        let txt = if blen > 0 {
          let slice = Bytes::makei(blen, fn(idx) { self.cmd_str_buf[idx] })
          @utf8.decode_lossy(slice)
        } else {
          ""
        }
        if @host.AxAction::from_wire(ax_meta3[0], ax_pk[0], txt) is Some(action) {
          items.push(AxAction(ax_meta3[1], action, rev=ax_meta3[2]))
        }
      }
    } else {
      nb_host_consume_dispatch_entry(self.handle, channel, payload_handle)
      if barrier_serial > max_barrier {
        max_barrier = barrier_serial
      }
    }
  }
  { items, max_barrier_serial: max_barrier, }
}

///|
/// Explicitly acknowledge a 64-bit focus barrier serial after all preceding events/commands & IME
/// models have been processed and synced, allowing OS pumping of subsequent keyboard events.
pub fn AppContext::ack_barrier(self : AppContext, serial : UInt64) -> Unit {
  // AppKit may take focus without a ledger entry. Earlier keys still belong
  // to the old focus until the caller has applied the entire batch.
  if self.view_focus is Some(windows) {
    for sync in windows.values().to_array() {
      sync()
    }
  }
  if self.handle != 0L && serial != 0UL {
    nb_host_ack_barrier(self.handle, serial)
  }
}

///|
/// Confirm a pending non-modal quit request identified by `quit_token` (triggers `NSTerminateNow`).
pub fn AppContext::confirm_quit(self : AppContext, quit_token : UInt64) -> Bool {
  self.handle != 0L &&
  quit_token != 0UL &&
  nb_host_app_confirm_quit(self.handle, quit_token) != 0
}

///|
/// Accept a quit when the caller owns teardown and will return from its run loop.
pub fn AppContext::accept_quit(self : AppContext, quit_token : UInt64) -> Bool {
  self.handle != 0L &&
  quit_token != 0UL &&
  nb_host_app_accept_quit(self.handle, quit_token) != 0
}

///|
/// Cancel a pending non-modal quit request identified by `quit_token`.
pub fn AppContext::cancel_quit(self : AppContext, quit_token : UInt64) -> Bool {
  self.handle != 0L &&
  quit_token != 0UL &&
  nb_host_app_cancel_quit(self.handle, quit_token) != 0
}
