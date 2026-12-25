///|
/// How long the delete key is held before it clears the text.
let pad_clear_ms : Int32 = 500

///|
priv enum PadDo {
  Insert(String)
  Delete
  Clear
  Run(() -> Unit)
}

///|
/// A key of a `Ui::number_pad` besides the digits. `name` is what AX reads.
pub struct PadKey {
  label : String
  name : String
  priv word : WidgetText?
  priv act : PadDo
}

///|
/// Types `text`, or its own label: "00", "#", "+". It is typed as the digits are, so what does not
/// fit is left out.
pub fn PadKey::insert(
  label : String,
  text~ : String = label,
  name~ : String = label,
) -> PadKey {
  { label, name, word: None, act: Insert(text), }
}

///|
/// Empties the text, for those who cannot hold the delete key.
pub fn PadKey::clear(label~ : String = "C", name? : String) -> PadKey {
  {
    label,
    name: name.unwrap_or("Clear"),
    word: if name is None {
      Some(Clear)
    } else {
      None
    },
    act: Clear,
  }
}

///|
/// Runs something of the app's, such as confirming the number.
pub fn PadKey::action(
  label : String,
  run : () -> Unit,
  name~ : String = label,
) -> PadKey {
  { label, name, word: None, act: Run(run), }
}

///|
/// What a `Ui::number_pad` types. Without `decimals` the text is a string of digits, such as a PIN
/// or a telephone number, and keeps its leading zeros. With them it is a number of at most that many
/// decimals after `separator`, and a digit takes the place of a lone zero. `max_length` counts
/// characters, `0` for no limit.
///
/// `left` is the key beside the zero, in place of the separator. `extra` keys come below, three to a
/// row.
pub struct NumberPadSpec {
  decimals : Int32
  separator : Char
  max_length : Int32
  left : PadKey?
  extra : Array[PadKey]
}

///|
pub fn NumberPadSpec::new(
  decimals~ : Int32 = 0,
  separator~ : Char = '.',
  max_length~ : Int32 = 0,
  left? : PadKey,
  extra~ : Array[PadKey] = [],
) -> NumberPadSpec {
  {
    decimals: decimals.max(0),
    separator,
    max_length: max_length.max(0),
    left,
    extra: extra.copy(),
  }
}

///|
/// `text` after `typed` was typed at its end, character by character. What the spec has no room or
/// place for is left out.
pub fn NumberPadSpec::type_text(
  self : NumberPadSpec,
  text : String,
  typed : String,
) -> String {
  let mut out = text
  for c in typed {
    let next = if self.decimals == 0 {
      out + c.to_string()
    } else {
      let at = out.to_array().search_by(o => o == self.separator)
      if c == self.separator {
        if at is Some(_) {
          continue
        } else if out.is_empty() || out == "-" {
          "\{out}0\{c}"
        } else {
          out + c.to_string()
        }
      } else if at is Some(i) && out.char_length() - i - 1 >= self.decimals {
        continue
      } else if c is ('0'..<='9') && (out == "0" || out == "-0") {
        out[:out.length() - 1].to_owned() + c.to_string()
      } else {
        out + c.to_string()
      }
    }
    if self.max_length > 0 && next.char_length() > self.max_length {
      continue
    }
    out = next
  }
  out
}

///|
fn drop_last_char(text : String) -> String {
  let chars = text.to_array()
  chars.pop() |> ignore
  String::from_array(chars)
}

///|
/// The keys of a telephone or a till: digits, a separator where the number has decimals, and delete.
/// The caller owns `value` and shows it, in whatever form; `on_change` gets the next text and is not
/// called when a key changes nothing. Its keys stay enabled then, also at `max_length` and with the
/// text empty, so that focus and what AX reads do not come and go with the text.
///
/// Holding the delete key clears the text. The pad is one Tab stop and the arrows move between its
/// keys; Space presses the one with focus. While focus is in the pad the keyboard types into it too:
/// digits, `.` or `,` for the separator, Backspace, and with the primary modifier Backspace to clear.
/// Return calls `on_submit` when it is given and otherwise presses the key with focus.
///
/// With `secret`, for a PIN, an `InputTrace` does not say which key was pressed. What the app shows and
/// logs is its own to keep secret.
///
/// AX reads a group named `label` of buttons. It has no way to hold one, so give a pad for long
/// numbers a `PadKey::clear`. Returns the pad's node.
pub fn Ui::number_pad(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> String,
  on_change : (String) -> Unit,
  spec~ : NumberPadSpec = NumberPadSpec::new(),
  on_submit? : () -> Unit,
  enabled~ : () -> Bool = always,
  allow_digit~ : (Int32) -> Bool = _ => true,
  secret~ : Bool = false,
  width~ : Float = 240.0,
) -> @signal.NodeHandle {
  let graph = sc.graph()
  let send = (edit : (String) -> String) => {
    if enabled() {
      let was = graph.untrack(value)
      let next = edit(was)
      if next != was {
        on_change(next)
      }
    }
  }
  let act = (what : PadDo) => {
    match what {
      Insert(text) => send(was => spec.type_text(was, text))
      Delete => send(drop_last_char)
      Clear => send(_ => "")
      Run(run) => if enabled() { run() }
    }
  }
  let root = self.add_box(sc, parent, key)
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width)).with_max_w(Pct(100.0)),
    direction: Column,
    flex_shrink: 0.0,
    gap: self.metrics.get().space(Sm),
  })
  if secret {
    root.bind_control_flags(() => @engine.ctrl_secret_input)
  }
  roving_horizontal(root) |> ignore
  self.driver.set_ax_role(root, Some(Group)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
  let separator = spec.separator.to_string()
  let left = match spec.left {
    None if spec.decimals > 0 =>
      Some({
        ..PadKey::insert(separator, name="Decimal separator"),
        word: Some(DecimalSeparator),
      })
    own => own
  }
  let cells : Array[PadKey?] = Array::makei(9, i => {
    Some(PadKey::insert((i + 1).to_string()))
  })
  cells.push(left)
  cells.push(Some(PadKey::insert("0")))
  cells.push(
    Some({ label: "⌫", name: "Delete", word: Some(Delete), act: Delete, }),
  )
  for extra in spec.extra {
    cells.push(Some(extra))
  }
  let digit_of = (i : Int32) => {
    if i >= 0 && i < 9 {
      Some(i + 1)
    } else if i == 10 {
      Some(0)
    } else {
      None
    }
  }
  let cell_enabled = (i : Int32) => {
    match digit_of(i) {
      Some(d) => () => enabled() && allow_digit(d)
      None => enabled
    }
  }
  let nodes : Array[(@signal.NodeHandle, () -> Bool)?] = []
  // The next enabled key above or below, past empty places and disallowed digits.
  let step = (from : Int32, by : Int32) => {
    let mut at = from + by
    while at >= 0 && at < nodes.length() {
      if nodes[at] is Some((node, ok)) && graph.untrack(ok) {
        self.driver.focus_id(node.id()) |> ignore
        return
      }
      at = at + by
    }
  }
  let mut row = root
  for i, cell in cells {
    if i % 3 == 0 {
      row = self.add_box(
        sc,
        root,
        part_key_at(key, 0x50414452UL, (i / 3).to_uint64()),
      )
      row.bind_layout(() => {
        ..@engine.LayoutStyle::default(),
        direction: Row,
        flex_shrink: 0.0,
        gap: self.metrics.get().space(Sm),
      })
    }
    let node_key = part_key_at(key, 0x5041444BUL, i.to_uint64())
    match cell {
      Some(pad_key) => {
        let ok = cell_enabled(i)
        nodes.push(
          Some(
            (
              self.pad_button(
                sc,
                row,
                node_key,
                pad_key,
                () => if graph.untrack(ok) { act(pad_key.act) },
                () => act(Clear),
                on_submit,
                ok,
                by => step(i, by),
              ),
              ok,
            ),
          ),
        )
      }
      None => {
        self.add_box(sc, row, node_key, layout=pad_cell()) |> ignore
        nodes.push(None)
      }
    }
  }
  while nodes.length() % 3 != 0 {
    let node_key = part_key_at(key, 0x5041444BUL, nodes.length().to_uint64())
    self.add_box(sc, row, node_key, layout=pad_cell()) |> ignore
    nodes.push(None)
  }
  let backspace = @engine.chord_key(0U, @engine.vk_backspace)
  let digits = Array::makei(10, i => {
    let digit = i.to_string()
    let chord = @engine.chord_char(0U, digit.iter().next().unwrap())
    (chord, () => if graph.untrack(() => allow_digit(i)) { act(Insert(digit)) })
  })
  self.driver.on_keys(
    root,
    () => {
      guard enabled() else { return [] }
      let keys = [
        ..digits,
        (backspace, () => act(Delete)),
        (
          @engine.chord_key(self.driver.primary_mod(), @engine.vk_backspace),
          () => act(Clear),
        ),
      ]
      if spec.decimals > 0 {
        for c in ".," {
          keys.push((@engine.chord_char(0U, c), () => act(Insert(separator))))
        }
      }
      keys
    },
    repeat=chord => {
      chord == backspace || digits.iter().any(digit => digit.0 == chord)
    },
  )
  |> ignore
  root
}

///|
/// A third of its row, whatever stands in it.
fn pad_cell() -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_grow: 1.0,
    flex_shrink: 1.0,
  }
}

///|
/// `on_hold` runs instead of `press` once the delete key has been held long enough.
fn Ui::pad_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  pad_key : PadKey,
  press : () -> Unit,
  on_hold : () -> Unit,
  on_submit : (() -> Unit)?,
  enabled : () -> Bool,
  step : (Int32) -> Unit,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  let border : Float = if pad_key.act is Insert(_) { 1.0 } else { 0.0 }
  node.bind_layout(() => {
    let h = (self.metrics.get().control_h() * 1.3).round()
    { ..pad_cell().with_h(Pt(h)), border_width: border, }
  })
  let style = () => {
    self.palette
    .get()
    .control_style(
      match pad_key.act {
        Insert(_) => Outline
        Run(_) => Soft
        _ => Ghost
      },
      disabled=!enabled(),
    )
  }
  node.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  node.bind_style_deltas(() => style().deltas(2.0))
  node.bind_control_flags(() => control_flags(enabled(), 0U))
  let face = self.add_text(
    sc,
    node,
    part_key(key, 0x4C41424CUL),
    () => pad_key.label,
    size=m => m.font_size_pt + 4.0,
    color=_ => style().foreground,
  )
  self.driver.set_ax_hidden(face, true) |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  if pad_key.word is Some(word) {
    self.bind_ax_label(sc, node, () => self.word(word, pad_key.name))
  } else {
    self.driver.set_ax_label(node, pad_key.name) |> ignore
  }
  if pad_key.act is Delete {
    let timer = self.driver.timer(sc, () => {
      // The release of a press that was held long enough has nothing left to do.
      self.driver.claim_drag() |> ignore
      on_hold()
    })
    self.driver.on_drag(node, event => {
      match event.phase {
        Down => timer.start(pad_clear_ms)
        Move => timer.set_paused(!drag_inside(event))
        Up | Cancel => {
          timer.stop()
          timer.set_paused(false)
        }
      }
    })
    |> ignore
  }
  self.driver.on_action(
    node,
    press,
    keys=() => {
      [
        (return_chord(), on_submit.unwrap_or(press)),
        (@engine.chord_key(0U, @engine.vk_up), () => step(-3)),
        (@engine.chord_key(0U, @engine.vk_down), () => step(3)),
      ]
    },
    repeat=arrow_repeats,
  )
  |> ignore
  node
}
