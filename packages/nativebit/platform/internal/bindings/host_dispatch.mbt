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
extern "C" fn nb_host_retire_barrier(app_handle : Int64, exact_serial : UInt64) = "nb_host_retire_barrier"

///|
pub fn decode_events(
  handle : Int64,
  used_buf : FixedArray[Byte],
  n : Int32,
) -> Array[@engine.HostEvent]? {
  let events = try @engine.decode_event_ring(used_buf, byte_len=n) catch {
    _ => return None
  } noraise {
    evs => evs
  }
  for ev in events {
    match ev {
      Key(_, _, _, _, _, _, _, _, _, _, interps) =>
        for i = 0; i < interps.length(); i = i + 1 {
          match interps[i] {
            SpillRef(spill_id) =>
              match resolve_ime_spill(handle, spill_id) {
                Some(resolved) => interps[i] = resolved
                None => return None
              }
            _ => ()
          }
        }
      _ => ()
    }
  }
  Some(events)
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
pub(all) struct DispatchBuffers {
  mut events : FixedArray[Byte]
  mut cmd_str_buf : FixedArray[Byte]
  mut pending_poll_error : Bool
}

///|
pub fn DispatchBuffers::drain(
  self : DispatchBuffers,
  handle : Int64,
  dispatch_buf : FixedArray[UInt64],
  count : Int32,
  toolbar~ : Bool,
  nb_host_dialog_read~ : (
    Int64,
    UInt64,
    FixedArray[UInt32],
    FixedArray[UInt32],
    FixedArray[Byte],
    Int32,
    FixedArray[Int32],
  ) -> Int32,
  nb_host_dialog_release~ : (Int64, UInt64) -> Unit,
  nb_host_take_ax_action~ : (
    Int64,
    UInt64,
    FixedArray[UInt32],
    FixedArray[UInt64],
    FixedArray[Byte],
    Int32,
    FixedArray[Int32],
  ) -> Int32,
) -> @host.DispatchBatch? {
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
    let barrier_serial = dispatch_buf[i * 3 + 0]
    let chan_win = dispatch_buf[i * 3 + 1]
    let channel = (chan_win & 0xFFFFFFFFUL).to_uint()
    let win_id = ((chan_win >> 32) & 0xFFFFFFFFUL).to_uint()
    let payload_handle = dispatch_buf[i * 3 + 2]
    if channel == 1U {
      // NB_DISPATCH_CHAN_EVENT_RING
      let mut used_buf = self.events
      req_bytes_out[0] = 0
      let mut n = nb_host_take_event_group(
        handle,
        payload_handle,
        used_buf,
        used_buf.length(),
        req_bytes_out,
      )
      if n == -2 {
        let needed = req_bytes_out[0]
        if needed > used_buf.length() && needed <= 67108864 {
          let grown = FixedArray::make(needed, b'\x00')
          self.events = grown
          used_buf = grown
          n = nb_host_take_event_group(
            handle,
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
        return None
      }
      if n == 0 {
        // Purged/tombstoned between peek and take: trim ONLY this handle's tombstone (never consume a live follower!).
        nb_host_consume_dispatch_entry(handle, 1U, payload_handle)
      } else {
        let events = try @engine.decode_event_ring(used_buf, byte_len=n) catch {
          _ => {
            // Payload was already removed by take_event_group and is irrecoverable:
            // consume it and retire ONLY its exact barrier (never earlier prefix barriers!).
            nb_host_consume_dispatch_entry(handle, 1U, payload_handle)
            if barrier_serial != 0UL {
              nb_host_retire_barrier(handle, barrier_serial)
            }
            if !items.is_empty() {
              self.pending_poll_error = true
              break
            }
            return None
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
                    match resolve_ime_spill(handle, spill_id) {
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
                      let _ = resolve_ime_spill(handle, rem_sid)
                    }
                    _ => ()
                  }
                }
              _ => ()
            }
          }
          // Payload was already removed by take_event_group and references a missing spill:
          // consume it and retire ONLY its exact barrier; return valid prefix then report error on next poll.
          nb_host_consume_dispatch_entry(handle, 1U, payload_handle)
          if barrier_serial != 0UL {
            nb_host_retire_barrier(handle, barrier_serial)
          }
          if !items.is_empty() {
            self.pending_poll_error = true
            break
          }
          return None
        }
        nb_host_consume_dispatch_entry(handle, 1U, payload_handle)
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
        handle,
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
            handle,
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
        return None
      }
      nb_host_consume_dispatch_entry(handle, 2U, payload_handle)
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
        } else if toolbar && kind == 8U {
          items.push(Command(ToolbarAction(cw_id, u32_arg)))
        } else if kind == 3U {
          let req_id = u64_out[0]
          let d_status : FixedArray[UInt32] = FixedArray::make(1, 0U)
          let d_count : FixedArray[UInt32] = FixedArray::make(1, 0U)
          let d_bytes : FixedArray[Int32] = FixedArray::make(1, 0)
          let mut rd = nb_host_dialog_read(
            handle,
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
                handle,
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
            nb_host_dialog_release(handle, req_id)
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
            nb_host_dialog_release(handle, req_id)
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
        handle,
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
            handle,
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
        return None
      }
      nb_host_consume_dispatch_entry(handle, 3U, payload_handle)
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
      nb_host_consume_dispatch_entry(handle, channel, payload_handle)
      if barrier_serial > max_barrier {
        max_barrier = barrier_serial
      }
    }
  }
  Some({ items, max_barrier_serial: max_barrier, })
}
