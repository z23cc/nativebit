///|
priv struct Demo {
  editor : @editor.State
  native_toolbar : Bool
  find_open : Bool
  width : Float
  height : Float
}

///|
priv enum Msg {
  Editor(@editor.Msg)
  ToggleFind
  Resize(Float, Float)
}

///|
let sample : String =
  #|///|
  #|/// An inventory item with a quantity in stock.
  #|struct Item {
  #|  name : String
  #|  quantity : Int
  #|}
  #|
  #|///|
  #|fn describe(item : Item) -> String {
  #|  if item.quantity == 0 {
  #|    "\{item.name} is out of stock"
  #|  } else {
  #|    "\{item.quantity} × \{item.name}"
  #|  }
  #|}
  #|
  #|///|
  #|test "describe inventory" {
  #|  let item = { name: "Field notebook", quantity: 3 }
  #|  assert_eq(describe(item), "3 × Field notebook")
  #|}
  #|

///|
fn update(state : Demo, msg : Msg) -> Demo {
  match msg {
    Editor(msg) => { ..state, editor: @editor.update(state.editor, msg), }
    ToggleFind =>
      if state.editor.is_composing() {
        state
      } else {
        { ..state, find_open: !state.find_open, }
      }
    Resize(width, height) => { ..state, width, height, }
  }
}

///|
fn view(state : Demo) -> @element.Element[Msg] {
  let editor = @editor.view(
    state.editor,
    100UL,
    msg => Editor(msg),
    find_open?=if state.native_toolbar { Some(state.find_open) } else { None },
    width_pt=(state.width - 32.0).max(1.0),
    height_pt=(state.height - 64.0).max(1.0),
  )
  if state.native_toolbar {
    ignore(
      editor
      .focus_scope(autofocus=!state.find_open)
      .keymap([(@engine.chord_char(@engine.mod_meta, 'f'), 1U)], _ => ToggleFind),
    )
    if state.find_open {
      ignore(editor.on_dismiss(ToggleFind))
    }
  }
  @element.div()
  .w(Pct(100.0))
  .h(Pct(100.0))
  .col()
  .bg(@nb.Color::rgb(12, 17, 25))
  .padding(16.0)
  .gap(10.0)
  .child(
    @element.text(
      "inventory.mbt",
      size_pt=16.0,
      color=@nb.Color::rgb(232, 239, 249),
    ).h_pt(22.0),
  )
  .child(editor)
}

///|
fn on_host(signal : @engine.HostSignal) -> Msg? {
  match signal {
    ViewportChanged(w, h, scale) if scale > 0.0 =>
      Some(Resize(Float::from_int(w) / scale, Float::from_int(h) / scale))
    _ => None
  }
}

///|
fn main {
  let app : @element.App[Demo, Msg] = { update, view, on_host, }
  let toolbar : @host.Toolbar[Demo, Msg] = @host.Toolbar::grouped(
    [
      [
        {
          label: "Undo",
          symbol: "arrow.uturn.backward",
          action: s => {
            if !s.editor.is_composing() && s.editor.can_undo() {
              Some(Editor(Undo))
            } else {
              None
            }
          },
        },
        {
          label: "Redo",
          symbol: "arrow.uturn.forward",
          action: s => {
            if !s.editor.is_composing() && s.editor.can_redo() {
              Some(Editor(Redo))
            } else {
              None
            }
          },
        },
      ],
      [
        {
          label: "Toggle find and replace",
          symbol: "text.magnifyingglass",
          action: s => {
            if s.editor.is_composing() {
              None
            } else {
              Some(ToggleFind)
            }
          },
        },
      ],
    ],
    dark=true,
  )
  let initial = {
    native_toolbar: @env.args().get(1) != Some("--nb-snapshot"),
    find_open: false,
    editor: @editor.State::new(sample, language=MoonBit),
    width: 720.0,
    height: 590.0,
  }
  if @env.args().contains("--smoke") {
    @host.run_windows(
      app,
      fn(manager) raise {
        let id = manager.open(
          initial,
          title="NativeBit Editor",
          width=720,
          height=590,
        )
        assert_true(manager.post(id, Editor(SetQuery("quantity"))))
        assert_true(
          manager.state(id) is Some(state) && state.editor.match_count() == 5,
        )
        assert_true(manager.close(id))
      },
      toolbar~,
    )
  } else {
    @host.run(
      app,
      initial,
      toolbar~,
      title="NativeBit Editor",
      width=720,
      height=590,
    )
  }
}
