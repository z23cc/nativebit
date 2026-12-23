///|
#derive(Debug)
priv suberror DemoError {
  SmokeFailed
  UnsupportedFrame
  MountFailed(Int32)
}

///|
fn window_size(win : @host.NativeWindow) -> (Float, Float, Float) {
  let (px_w, px_h, scale) = win.metrics()
  let scale = if scale > 0.0 { scale } else { 1.0 }
  (Float::from_int(px_w) / scale, Float::from_int(px_h) / scale, scale)
}

///|
fn grid_size(
  width : Float,
  height : Float,
  cell_width : Float,
) -> (Int32, Int32) {
  (
    @terminal.clamp_rows(
      ((height - 2.0 * padding - footer_height) / line_height).to_int(),
    ),
    @terminal.clamp_columns(((width - 2.0 * padding) / cell_width).to_int()),
  )
}

///|
/// Whether the window took a frame that shows the smoke command's result. Only a frame staged
/// once the result was there counts, accepted at once or on a later resend; a resend of an older
/// frame held for retry does not.
priv struct SmokeProbe {
  /// The frame in flight was staged with the result on screen.
  mut staged : Bool
  mut presented : Bool
}

///|
/// Records one flush; `ready` says whether the demo shows the result now.
fn SmokeProbe::observe(
  self : SmokeProbe,
  ready : Bool,
  outcome : @runtime_abi.FlushOutcome,
) -> Unit {
  match outcome {
    Frame(Staged(_), result) => {
      self.staged = ready
      if ready && result is Some(Accepted) {
        self.presented = true
      }
    }
    Frame(HeldForRetry, Some(Accepted)) =>
      if self.staged {
        self.presented = true
      }
    _ => ()
  }
}

///|
fn run(smoke : Bool) -> Unit raise {
  let host = @host.AppContext::new()
  defer host.destroy()
  let mut quit_token : UInt64 = 0UL
  defer (if quit_token != 0UL { ignore(host.confirm_quit(quit_token)) })
  let win = @host.NativeWindow::new(host, b"NativeBit Terminal", 790, 530)
  defer win.destroy()
  let shaper = @host.MacosTextShaper::for_window(host, win)
  let probe = @engine.TextLayoutPort::shape_styled(
    shaper,
    @engine.StyledText::new("MMMMMMMM", cell_style(), -1.0),
  )
  let cell_width = (probe.width_pt / 8.0).max(1.0)
  @engine.TextLayoutPort::release_shape(shaper, probe.shape_id)
  let (w, h, scale) = window_size(win)
  let (rows, columns) = grid_size(w, h, cell_width)
  let shell = @pty.Session::start(rows, columns)
  defer shell.close()
  let demo = Demo::new(shell, cell_width, rows, columns)
  let view = TerminalView::load(demo, w, h)
  // The scene and its shapes are released while the window and its text shaper still exist.
  defer {
    view.host.driver().scene().release_all_shapes(shaper)
    view.host.close() |> ignore
  }
  let input : Input = { marked: false, edit_seq: 0UL, }
  win.sync_ime_model(true, 1U, 0UL, "", 0, 0, -1, 0)
  win.show()
  if smoke {
    input.handle(
      demo,
      Key(win.window_id(), 0UL, 0U, 0U, Down, false, false, 1U, 0UL, "", [
        InsertText(-1, 0, "printf '%s%s\\n' NATIVEBIT_ TERMINAL_OK; exit 17"),
      ]),
    )
    input.handle(
      demo,
      Key(
        win.window_id(),
        0UL,
        @engine.vk_return,
        0U,
        Down,
        false,
        false,
        1U,
        0UL,
        "",
        [],
      ),
    )
  }
  let deadline = @host.host_now_ns() + 5_000_000_000UL
  let mut closed = false
  let mut smoke_presented = false
  let probe = SmokeProbe::{ staged: false, presented: false, }
  let mut render_failed : Error? = None
  let mut viewport = (w, h, scale)
  // A new viewport or an exposed window owes a frame the scene cannot see.
  let mut window_dirty = true
  let turn = fn(batch : @nbhost.DispatchBatch) -> Unit raise {
    for item in batch.items {
      match item {
        Command(AppQuitRequested(token)) => {
          quit_token = token
          closed = true
        }
        Events(_, events) =>
          for event in events {
            match event {
              Signal(_, _, CloseRequested) => closed = true
              Signal(_, _, WindowExposed) => window_dirty = true
              _ => input.handle(demo, event)
            }
          }
        _ => ()
      }
    }
    if batch.max_barrier_serial != 0UL {
      host.ack_barrier(batch.max_barrier_serial)
    }
    if closed {
      return
    }
    if !input.marked && input.edit_seq != 0UL {
      win.sync_ime_model(true, 1U, input.edit_seq, "", 0, 0, -1, 0)
    }
    demo.pump()
    let next = window_size(win)
    if viewport != next {
      viewport = next
      window_dirty = true
      let (width, height, _) = next
      let (rows, columns) = grid_size(width, height, cell_width)
      demo.resize(rows, columns)
    }
    if demo.changed {
      demo.changed = false
      view.refresh()
      let (row, column) = demo.terminal.cursor()
      win.sync_ime_geometry(
        1U,
        0,
        @nb.Rect::new(
          padding + Float::from_int(column) * cell_width,
          padding + Float::from_int(row) * line_height,
          cell_width,
          line_height,
        ),
        invalidate_coords=true,
      )
    }
    let host = view.host
    if host.state() is Loaded {
      let rc = host.mount()
      guard rc == 0 else { raise MountFailed(rc) }
    }
    if !window_dirty && !host.needs_frame() {
      return
    }
    window_dirty = false
    host.driver().set_frame_time_ns(@host.host_now_ns())
    let (width, height, scale) = viewport
    match
      host.flush(
        shaper,
        submit=packet => win.submit_packet(packet),
        viewport_w=width,
        viewport_h=height,
        scale~,
        clear_color=background,
      ) {
      Frame(_, Some(UnsupportedFeature)) => raise UnsupportedFrame
      Frame(EncodeFailed, _) => raise UnsupportedFrame
      outcome =>
        if smoke {
          probe.observe(
            demo.status == Exited(17) &&
            demo.terminal.transcript().contains("NATIVEBIT_TERMINAL_OK"),
            outcome,
          )
          smoke_presented = probe.presented
        }
    }
  }
  let on_live_resize = fn() {
    turn(host.poll_dispatch()) catch {
      error => render_failed = Some(error)
    }
  }
  while !closed {
    let batch = host.poll_dispatch(wait_ms=16, on_live_resize~)
    if render_failed is Some(error) {
      raise error
    }
    turn(batch)
    if smoke {
      if smoke_presented {
        return
      }
      if @host.host_now_ns() >= deadline {
        raise SmokeFailed
      }
    }
  }
  if smoke {
    raise SmokeFailed
  }
}

///|
fn main {
  let smoke = @env.args().contains("--smoke")
  run(smoke) catch {
    error => {
      println(@debug.to_string(error))
      @env.exit(1)
    }
  }
  if smoke {
    println("NATIVEBIT_TERMINAL_SMOKE_PASS")
  }
}
