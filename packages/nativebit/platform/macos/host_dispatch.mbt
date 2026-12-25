///|
#borrow(out_entries_u64)
extern "C" fn nb_host_peek_dispatch(
  app_handle : Int64,
  wait_ms : Int32,
  out_entries_u64 : FixedArray[UInt64],
  max_entries : Int32,
) -> Int32 = "nb_host_peek_dispatch"

///|
extern "C" fn nb_host_ack_barrier(app_handle : Int64, acked_serial : UInt64) = "nb_host_ack_barrier"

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
  guard @bindings.decode_events(self.handle, used_buf, n) is Some(events) else {
    raise EventPollFailed
  }
  events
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

  let buffers : @bindings.DispatchBuffers = {
    events: if nested {
      self.resize_poll_buf
    } else {
      self.poll_buf
    },
    cmd_str_buf: self.cmd_str_buf,
    pending_poll_error: self.pending_poll_error,
  }
  let batch = buffers.drain(
    self.handle,
    self.dispatch_buf,
    count,
    toolbar=true,
    nb_host_dialog_read~,
    nb_host_dialog_release~,
    nb_host_take_ax_action~,
  )
  if nested {
    self.resize_poll_buf = buffers.events
  } else {
    self.poll_buf = buffers.events
  }
  self.cmd_str_buf = buffers.cmd_str_buf
  self.pending_poll_error = buffers.pending_poll_error
  guard batch is Some(batch) else { raise EventPollFailed }
  batch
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
