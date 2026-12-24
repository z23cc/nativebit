///|
fn terminal_mods(mods : UInt32) -> Int32 {
  (if (mods & @engine.mod_shift) != 0U { 1 } else { 0 }) +
  (if (mods & @engine.mod_alt) != 0U { 2 } else { 0 }) +
  (if (mods & @engine.mod_ctrl) != 0U { 4 } else { 0 })
}

///|
fn terminal_key(
  m : @terminal.Modes,
  k : @signal.KeyInput,
  meta : Bool,
) -> String? {
  let vk = k.key_code
  let n = terminal_mods(k.mods)
  let esc = "\u001b"
  let prefix = if (n & 2) != 0 { esc } else { "" }
  let csi = (base : String, letter : String, ss3 : Bool) => {
    if n == 0 {
      (if ss3 { esc + "O" } else { esc + "[" }) + base + letter
    } else {
      esc +
      "[" +
      (if base.is_empty() { "1" } else { base }) +
      ";\{n+1}" +
      letter
    }
  }
  if vk == @engine.vk_tab {
    return if (n & 4) != 0 {
      None
    } else {
      Some(if (n & 1) == 1 { esc + "[Z" } else { prefix + "\t" })
    }
  }
  if vk == @engine.vk_return || vk == @engine.vk_keypad_enter {
    return Some(prefix + "\r")
  }
  if vk == @engine.vk_escape {
    return Some(prefix + esc)
  }
  if vk == @engine.vk_backspace {
    return Some(prefix + "\u007f")
  }
  for
    i, code in [
      @engine.vk_up, @engine.vk_down, @engine.vk_right, @engine.vk_left, @engine.vk_home,
      @engine.vk_end,
    ] {
    if vk == code {
      return Some(
        csi("", ["A", "B", "C", "D", "H", "F"][i], m.application_cursor),
      )
    }
  }
  for i, code in [@engine.vk_f1, @engine.vk_f2, @engine.vk_f3, @engine.vk_f4] {
    if vk == code {
      return Some(csi("", ["P", "Q", "R", "S"][i], true))
    }
  }
  for
    i, code in [
      @engine.vk_forward_delete, @engine.vk_page_up, @engine.vk_page_down, @engine.vk_f5,
      @engine.vk_f6, @engine.vk_f7, @engine.vk_f8, @engine.vk_f9, @engine.vk_f10,
      @engine.vk_f11, @engine.vk_f12,
    ] {
    if vk == code {
      return Some(
        csi(
          ["3", "5", "6", "15", "17", "18", "19", "20", "21", "23", "24"][i],
          "~",
          false,
        ),
      )
    }
  }
  if (n & 4) != 0 {
    if vk == @engine.vk_space {
      return Some(prefix + "\u0000")
    }
    if k.chars.iter().next() is Some(c) {
      let bytes = @terminal.encode_key(Control(c))
      if !bytes.is_empty() {
        return Some(prefix + @utf8.decode_lossy(bytes))
      }
    }
  } else if meta && (n & 2) != 0 && !k.chars.is_empty() && k.selector == 0U {
    return Some(prefix + k.chars)
  }
  None
}

///|
fn terminal_paste(text : String, bracket : Bool) -> String {
  let out = StringBuilder()
  let mut cr = false
  for c in text {
    if c == '\r' || c == '\n' {
      if c == '\r' || !cr {
        out.write_char('\r')
      }
    } else if c == '\t' ||
      (c.to_int() >= 32 && (c.to_int() < 127 || c.to_int() > 159)) {
      out.write_char(c)
    }
    cr = c == '\r'
  }
  let s = out.to_string()
  if bracket && !s.is_empty() {
    "\u001b[200~" + s + "\u001b[201~"
  } else {
    s
  }
}

///|
/// The application owns the byte stream. A shortcut lookup must be pure because
/// a host may ask before dispatch. Ctrl+Tab and Ctrl+Shift+Tab leave the field.
pub fn Ui::terminal_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  t : @terminal.Terminal,
  viewport_h~ : Double,
  on_input~ : (Bytes) -> Unit,
  on_resize~ : (Int32, Int32) -> Unit,
  shortcut~ : (@signal.KeyInput) -> (() -> Unit)? = _ => None,
  option_as_meta~ : () -> Bool = () => false,
  palette~ : AnsiPalette = AnsiPalette::new(),
  motion? : @signal.WorkbenchExt,
) -> LogView {
  let view = self.output_view(
    sc,
    parent,
    key,
    Screen(t),
    viewport_h,
    default_code_row_h_pt,
    palette,
    input=true,
  )
  let pane = view.pane
  let driver = self.driver
  let node = pane.content
  let sc = node.scope()
  let send = (s : String) => {
    if !s.is_empty() {
      view.jump_to_latest()
      on_input(@utf8.encode(s))
    }
  }
  let edit = sc.signal(@engine.TextEditState::new())
  let mut rev = 0UL
  let settle = (value : String) => {
    rev += 1UL
    edit.set(@engine.TextEditState::new())
    send(value)
  }
  let mirror = () => {
    let state = edit.peek()
    @signal.TextMirror::{
      text: state.text,
      selection: (state.anchor, state.focus),
      marked: if state.has_marked() {
        Some((0, state.text.length()))
      } else {
        None
      },
      number: rev,
    }
  }
  let region = pane.region
  let chord = (k : @signal.KeyInput) => {
    if k.key_code == @engine.vk_tab && (k.mods & @engine.mod_ctrl) != 0U {
      return None
    }
    if shortcut(k) is Some(action) {
      return Some(action)
    }
    if (k.mods & @engine.mod_meta) != 0U {
      return None
    }
    let code = @engine.normalize_chord(k.key_code, k.mods, k.chars)
    let primary = driver.primary_mod()
    if primary == @engine.mod_ctrl {
      let ctrl_shift = primary | @engine.mod_shift
      if code == @engine.chord_char(ctrl_shift, 'c') {
        return Some(() => region.copy())
      }
      if code == @engine.chord_char(ctrl_shift, 'v') ||
        (code == @engine.chord_char(primary, 'c') && region.has_selection()) {
        return None
      }
    }
    let meta = primary != @engine.mod_meta || option_as_meta()
    terminal_key(t.modes(), k, meta).map(s => () => send(s))
  }
  let overlay = self.terminal_overlay(
    sc,
    view,
    t,
    edit,
    on_input,
    on_resize,
    motion?,
  )
  driver.adopt_text_target(node, key, {
    chord,
    key: _ => false,
    mirror: _ => mirror(),
    read: mirror,
    revision: () => rev,
    edit: e => {
      match e.change {
        Insert(text) => settle(text)
        Compose(text, (a, b)) =>
          edit.set(
            @engine.TextEditState::new().apply_set_marked_text(
              -1,
              0,
              a,
              b - a,
              text,
              [],
            ),
          )
        Settle => settle(edit.peek().text)
      }
    },
    finish: keep => settle(if keep { edit.peek().text } else { "" }),
    is_composing: () => edit.peek().has_marked(),
    is_read_only: () => false,
    select_all: () => region.select_all(),
    replace: (_, _) => false,
    paste: (clip, _) => {
      send(terminal_paste(clip.text, t.modes().bracketed_paste))
    },
    copy: _ => {
      let text = region.selected_text()
      if driver.primary_mod() == @engine.mod_ctrl {
        region.clear()
      }
      if text.is_empty() {
        None
      } else {
        Some(@signal.Clip::text(text))
      }
    },
    overlay: () => {
      if edit.peek().has_marked() {
        Some({
          text: overlay.id(),
          edit: edit.peek(),
          offset: edit.peek().focus,
          revision: rev.to_int(),
        })
      } else {
        None
      }
    },
  })
  |> ignore
  view
}

///|
fn Ui::terminal_overlay(
  self : Ui,
  sc : @signal.Scope,
  view : LogView,
  t : @terminal.Terminal,
  edit : @signal.Signal[@engine.TextEditState],
  write : (Bytes) -> Unit,
  resize : (Int32, Int32) -> Unit,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let d = self.driver
  let pane = view.pane
  let node = pane.content
  let focus = d.watch_focus(node)
  let active = () => focus() && d.window_active()
  let mono = @engine.TextFormat::new(family=Mono)
  let sample = self.text(
    sc,
    node,
    () => "0000000000",
    size=12,
    color=_ => @nb.Color::transparent(),
    format=mono,
    layout=@engine.LayoutStyle::default().with_absolute(),
  )
  d.set_ax_hidden(sample, true) |> ignore
  let measure = d.watch_layout(sample)
  let advance = () => (measure().w / 10.0).max(1.0)
  let h = Float::from_double(pane.row_h_pt)
  let mut reported = false
  sc.effect(() => {
    let (w, height) = pane.horizontal.viewport()
    if w > 6 && height > 0 && measure().w > 0 {
      let rows = @terminal.clamp_rows((height / pane.row_h_pt).to_int())
      let cols = @terminal.clamp_columns(
        ((w - 6) / advance().to_double()).to_int(),
      )
      if !reported || t.size() != (rows, cols) {
        reported = true
        t.resize(rows, cols)
        resize(rows, cols)
      }
    }
  })
  let mut had_focus = false
  sc.effect(() => {
    view.epoch.get() |> ignore
    let bytes = t.take_replies()
    if !bytes.is_empty() {
      write(bytes)
    }
    let now = active()
    if now != had_focus && t.modes().focus {
      write(if now { b"\x1b[I" } else { b"\x1b[O" })
    }
    had_focus = now
  })
  let blink = sc.signal(true)
  if motion is Some(m) {
    let timer = d.timer(sc, () => blink.set(!blink.peek()))
    sc.effect(() => {
      view.epoch.get() |> ignore
      blink.get() |> ignore
      if active() && t.modes().blink && !m.reduced_motion() {
        timer.start(550)
      } else {
        timer.stop()
        blink.set_if_changed(true) |> ignore
      }
    })
  }
  let bar = self.surface(sc, node)
  let pos = (dy : Float) => {
    view.epoch.get() |> ignore
    let (r, c) = t.cursor()
    let top = Float::from_int(r + t.history_length()) * h -
      Float::from_double(pane.scroll.offset().1)
    @engine.LayoutStyle::default().with_absolute(
      left=Pt(6 + advance() * Float::from_int(c)),
      top=Pt(top + dy),
      z=1,
    )
  }
  bar.bind_layout(() => {
    let shape = t.modes().shape
    let tall : Float = if shape is Underline { 2.0 } else { h }
    pos(h - tall)
    .with_w(
      Pt(
        if shape is Bar {
          2.0
        } else {
          advance() * Float::from_int(t.cursor_width())
        },
      ),
    )
    .with_h(Pt(tall))
  })
  bar.bind_paint(() => {
    view.epoch.get() |> ignore
    if !t.cursor_visible() || edit.get().has_marked() || !blink.get() {
      None
    } else {
      Some({
        ..@engine.PaintStyle::default(),
        bg: self.palette.get().text_primary.with_opacity(
          if active() {
            0.55
          } else {
            0.22
          },
        ),
      })
    }
  })
  let preedit = self.text(
    sc,
    node,
    () => edit.get().text,
    size=12,
    color=p => p.text_primary,
    format=mono,
  )
  preedit.bind_layout(() => pos(0))
  preedit.bind_text_runs(() => {
    if edit.get().has_marked() {
      [
        @engine.TextRun::new(
          0,
          edit.get().text.length(),
          background=self.palette.get().bg_surface,
          underline=true,
        ),
      ]
    } else {
      []
    }
  })
  let mut down = false
  let mut last = (0, 0, 0)
  let send = (x : Float, y : Float, button : Int32, mods : UInt32, up : Bool) => {
    let (rows, cols) = t.size()
    let col = ((x - 6) / advance()).floor().to_int().clamp(min=0, max=cols - 1) +
      1
    let row = ((y + Float::from_double(pane.y())) / h).floor().to_int() -
      t.history_length() +
      1
    if row >= 1 && row <= rows {
      let b = button + terminal_mods(mods) * 4
      if (button == 32 || button == 35) && last == (col, row, b) {
        return
      }
      last = (col, row, b)
      let end = if up { "m" } else { "M" }
      write(@utf8.encode("\u001b[<\{b};\{col};\{row}\{end}"))
    }
  }
  let reports = (mods : UInt32) => {
    t.modes().mouse != 0 &&
    t.modes().sgr_mouse &&
    (mods & @engine.mod_shift) == 0U
  }
  d.on_drag(node, e => {
    if e.phase is Down {
      down = reports(e.mods)
    }
    if down {
      let up = e.phase is Up || e.phase is Cancel
      if !(e.phase is Move) || t.modes().mouse >= 1002 {
        send(
          e.x - e.rect.x,
          e.y - e.rect.y,
          if e.phase is Move {
            32
          } else {
            0
          },
          e.mods,
          up,
        )
      }
      if up {
        down = false
      }
    } else {
      pane.region.pointer(e)
    }
  })
  |> ignore
  let pointer = d.watch_pointer(node)
  sc.effect(() => {
    if pointer() is Some((x, y)) &&
      !down &&
      t.modes().sgr_mouse &&
      t.modes().mouse == 1003 {
      send(x, y, 35, 0U, false)
    }
  })
  let rest = Ref(0.0F)
  d.on_wheel(pane.list.node(), e => {
    let arrows = t.alternate() &&
      t.modes().alternate_scroll &&
      t.modes().mouse == 0 &&
      (e.mods & @engine.mod_shift) == 0U
    guard arrows || reports(e.mods) else {
      rest.val = 0
      return false
    }
    if !e.precise || e.phase is (Began | Cancelled) {
      rest.val = 0
    }
    guard e.dy.is_finite() && !(e.phase is Cancelled) else { return false }
    let n = if e.precise { wheel_rows(rest, e.dy, h) } else { 1 }
    if e.phase is Ended || e.momentum is Ended {
      rest.val = 0
    }
    guard n > 0 && e.dy != 0 else { return e.dy != 0 }
    if arrows {
      let app = t.modes().application_cursor
      let prefix = if app { b"\x1bO" } else { b"\x1b[" }
      let arrow = if e.dy > 0 { b"B" } else { b"A" }
      write((prefix + arrow).repeat(if e.precise { n } else { 3 }))
      return true
    }
    for _ in 0..<n {
      send(e.x, e.y, if e.dy > 0 { 65 } else { 64 }, e.mods, false)
    }
    true
  })
  |> ignore
  preedit
}

///|
fn wheel_rows(rest : Ref[Float], delta : Float, h : Float) -> Int32 {
  if rest.val * delta < 0 {
    rest.val = 0
  }
  let dy = (rest.val + delta).clamp(min=-300 * h, max=300 * h)
  let rows = (dy / h).to_int()
  rest.val = dy - Float::from_int(rows) * h
  rows.abs()
}
