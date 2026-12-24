///|
/// Every kind of field on one page, for `bench/web/verify_typing.mjs`.
priv struct App {
  host : @runtime_abi.RuntimeHost
}

///|
let name_key : UInt64 = 5UL

///|
/// What stands above and around the field "Name", by key, and in which order.
let order : Ref[@signal.Signal[Array[UInt64]]?] = Ref(None)

///|
let pin : Ref[String] = Ref("42")

///|
let notes : Ref[@widgets.RichEditor?] = Ref(None)

///|
let picker : Ref[Int32] = Ref(0)

///|
let picked : Ref[String] = Ref("")

///|
#export_name("pick")
pub fn pick(mode : Int32) -> Unit {
  picker.val = mode
  picked.val = ""
}

///|
#export_name("picked")
pub fn picked_result() -> String {
  picked.val
}

///|
fn choose(d : @signal.SceneDriver, sc : @signal.Scope) -> Unit {
  let mode = picker.val
  if mode == 0 {
    return
  }
  let spec = @host.FileDialogSpec::new(
    default_name="example.txt",
    allowed_extensions=["txt"],
    can_choose_directories=mode == 4,
  )
  let kind : @host.FileDialogKind = match mode {
    2 => OpenMany
    3 => Save
    _ => OpenOne
  }
  d.begin_file_dialog(sc, d.window_id(), kind, spec, result => {
    match result {
      Cancelled => picked.val += "cancel"
      Failed(e) => picked.val += e
      Selected(keys) =>
        if mode == 3 {
          d.write_web_file(keys[0], b"abc", result => {
            picked.val += if result is Done { "saved" } else { "failed" }
          })
        } else {
          for key in keys {
            let f = d.web_file(key).unwrap()
            picked.val += "\{f.name}:\{f.size}:\{f.mime}:\{key};"
          }
        }
    }
  })
  |> ignore
}

///|
fn load_app() -> App raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="typing@1", platform="web", mount_root=(
      d,
      owner,
      key,
      layout,
    ) => d.mount_layered_root_in(owner, key, layout~)),
  )
  let app = App::{ host, }
  guard host.load_static(app) == 0 else { fail("load failed") }
  app
}

///|
impl @runtime_abi.BundlePort for App with fn mount(self, _, _) {
  let driver = self.host.driver()
  guard driver.root() is Some(root) else { return -1 }
  let sc = root.scope().child()
  let ui = @widgets.Ui::new(driver, sc)
  if fingers.val {
    let port = @web_signal.page_input(driver)
    let model = sc.signal(@widgets.MenuModel::closed())
    let items = (_ : UInt64) => {
      [
        @widgets.menu_action(1UL, "Above", 1U),
        @widgets.menu_action(2UL, "Below", 2U),
      ]
    }
    ui.menu_button(sc, root, 809UL, () => "Menu", 1UL, model, items, _ => {
      picked.val += "menu"
    })
    |> ignore
    toggle_menu.val = () => {
      model.set(
        if model.peek().is_open() {
          @widgets.MenuModel::closed()
        } else {
          @widgets.menu_update(model.peek(), Open(1UL), items).0
        },
      )
    }
    let page = ui.scroll_area(sc, root, 810UL, height=200.0)
    let read = ui.link(sc, page.viewport, 813UL, () => "Help link", () => {
      picked.val += "routed"
    })
    port.link_address(read, "/help") |> ignore
    let hot = driver.watch_hover(read)
    let value = sc.signal(0.5)
    ui.slider(sc, page.viewport, 811UL, "Gain", () => value.get(), v => {
      value.set(v)
    })
    |> ignore
    let map = ui.surface(sc, page.viewport, layout={
      ..@engine.LayoutStyle::default().with_h(Pt(500.0)),
      flex_shrink: 0,
    })
    driver.on_pinch(map, e => {
      if e.phase is Changed {
        scale.val *= e.factor
      }
      true
    })
    |> ignore
    driver.on_rotate(map, e => {
      angle.val += e.degrees
      true
    })
    |> ignore
    gain_value.val = () => value.peek()
    let login = @signal.TextBuffer::new(sc)
    let name = ui.text_input(sc, root, 812UL, login, label="Login")
    port.field_purpose(name, "login", @signal_page.username_field) |> ignore
    ui.button(sc, root, 814UL, () => "Paste", () => {
      port.read_paste(sc, result => if result is Ok(v) { picked.val = v })
    })
    |> ignore
    touch_state.val = () => {
      (
        if hot() {
          1.0
        } else {
          0.0
        },
        driver.scene().scroll_offset_d(page.viewport.id()).unwrap().1,
        login.text(),
      )
    }
    return 0
  }
  let rows = sc.signal([1UL, 2UL, name_key, 3UL])
  order.val = Some(rows)
  let message = sc.signal("Row 1")
  let ctrl = @engine.mod_ctrl
  let commands = @widgets.CommandRegistry::new(
    sc,
    text => message.set(text),
    driver~,
  )
  commands.register(sc, [
    @widgets.Command::new(
      1U,
      "Sequence",
      "Sequence complete",
      shortcut=@widgets.Shortcut::primary(ctrl, 'k', 1U).unwrap(),
      second=@engine.chord_char(ctrl, 'c'),
    ),
  ])
  |> ignore
  driver.on_keys(root, () => commands.bindings()) |> ignore
  let list = ui.surface(sc, root)
  @signal.for_each_in(sc, list, () => rows.get(), (sc, key) => {
    let body = ui.new_box(sc, 0UL)
    if key == 1UL {
      driver.on_text_drag(body, ev => {
        match ev {
          Enter => picked.val = "text "
          Over(_, _) => picked.val += "over "
          Leave => picked.val += "leave "
          Drop(_, _, text) => picked.val += text
        }
      })
      |> ignore
      driver.on_file_drag(body, accept=["text/*"], ev => {
        match ev {
          Enter => picked.val += "enter "
          Over(_, _) => picked.val += "over "
          Leave => picked.val += "leave "
          Drop(_, _, files) => picked.val += "drop " + files[0]
        }
      })
      |> ignore
    }
    if key == name_key {
      let field = ui.text_input(
        sc,
        body,
        50UL,
        @signal.TextBuffer::new(sc, initial="ada"),
        label="Name",
      )
      activate.val = () => {
        @spelling.enable(ui, field) &&
        ui.spellcheck(field, @spelling.dictionary())
      }
    } else {
      ui.button(
        sc,
        body,
        50UL,
        () => if key == 1UL { message.get() } else { "Row \{key}" },
        () => choose(driver, sc),
      )
      |> ignore
    }
    body
  })
  let code = sc.signal("123")
  ui.otp_input(sc, root, 21UL, "Code", () => code.get(), v => code.set(v))
  |> ignore
  let secret = sc.signal(pin.val)
  ui.otp_input(
    sc,
    root,
    22UL,
    "PIN",
    () => secret.get(),
    v => {
      pin.val = v
      secret.set(v)
    },
    masked=true,
  )
  |> ignore
  let digits : @signal.InputFilterSpec = {
    ..@signal.InputFilterSpec::default(),
    allow: AsciiDigits,
  }
  ui.text_input(
    sc,
    root,
    23UL,
    @signal.TextBuffer::new(sc, initial="7", filter=digits),
    label="Digits",
  )
  |> ignore
  let count = sc.signal(5.0)
  ui.number_input(sc, root, 27UL, "Count", () => count.get(), v => count.set(v))
  |> ignore
  let editor = (text : String) => {
    @widgets.RichEditor::new(driver, sc, @richdoc.read_markdown(text).document)
  }
  let edited = editor(if rich_spelling.val { "teh cat" } else { "" })
  if rich_spelling.val {
    ui.spellcheck_rich(sc, edited, @spelling.dictionary()) |> ignore
  }
  notes.val = Some(edited)
  ui.rich_editor(sc, root, 24UL, edited, height=() => 60.0, label="Notes")
  |> ignore
  ui.rich_menu(sc, 28UL, edited, '/', "Blocks", query => {
    @widgets.match_entries(@widgets.rich_entries(), query)
  })
  |> ignore
  ui.rich_editor(
    sc,
    root,
    25UL,
    editor("Fixed"),
    height=() => 40.0,
    label="Terms",
    read_only=() => true,
  )
  |> ignore
  let fruit = sc.signal(1UL)
  let picker = sc.signal(@widgets.SelectModel::closed())
  ui.combo_box(
    sc,
    root,
    26UL,
    "Fruit",
    () => {
      ["Apple", "Lime", "Pear"].mapi((i, label) => {
        @widgets.SelectOption::new(i.to_uint64() + 1UL, label)
      })
    },
    () => fruit.get(),
    v => fruit.set(v),
    picker,
    search_label="Search",
  )
  |> ignore
  0
}

///|
impl @runtime_abi.BundlePort for App with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn close(_) {
  0
}

///|
/// With surfaces, or the rich editors have no rows.
let driver : @web_signal.SignalWebEntry[App] = @web_signal.SignalWebEntry::with_surfaces(
  (app : App) => app.host,
  fonts=@web_signal.web_fonts,
).with_files()

///|
#export_name("nb_wb_finish_copy")
pub fn nb_wb_finish_copy(
  lo : Int32,
  hi : Int32,
  code : Int32,
  generation : Int32,
) -> Unit {
  driver.finish_copy(lo, hi, code, generation)
}

///|
#export_name("nb_wb_file_drag")
pub fn nb_wb_file_drag(
  x : Float,
  y : Float,
  types : String,
  keys : String,
) -> Bool {
  driver.file_drag(x, y, types, keys)
}

///|
#export_name("nb_wb_file_result")
pub fn nb_wb_file_result(
  session : Int32,
  id : Int32,
  status : Int32,
  data : String,
) -> Bool {
  driver.file_result(session, id, status, data)
}

///|
/// 0 as at the start, 1 without the rows above the field, 2 with more of them, 3 the other way
/// round, 4 without the field.
#export_name("arrange")
pub fn arrange(kind : Int32) -> Unit {
  guard order.val is Some(rows) else { return }
  rows.set(
    match kind {
      1 => [name_key, 3UL]
      2 => [4UL, 1UL, 6UL, name_key, 3UL]
      3 => [3UL, name_key, 2UL, 1UL]
      4 => [1UL, 2UL, 3UL]
      _ => [1UL, 2UL, name_key, 3UL]
    },
  )
}

///|
#export_name("pin")
pub fn read_pin() -> String {
  pin.val
}

///|
#export_name("notes")
pub fn read_notes() -> String {
  match notes.val {
    Some(editor) => @richdoc.write_json(editor.document())
    None => ""
  }
}

///|
#export_name("nb_wb_protocol_version")
pub fn nb_wb_protocol_version(index : Int32) -> Int32 {
  driver.protocol_version(index)
}

///|
#export_name("nb_wb_init")
pub fn nb_wb_init(
  vw : Float,
  vh : Float,
  dpr : Float,
  primary_mod : Int32,
  shell_caps : Int32,
  rich : Bool,
  touch : Bool,
) -> Int32 {
  fingers.val = touch
  rich_spelling.val = rich
  driver.init(vw, vh, dpr, primary_mod, shell_caps, load_app)
}

///|
#export_name("nb_wb_input_settled")
pub fn nb_wb_input_settled() -> Int32 {
  driver.input_settled()
}

///|
#export_name("nb_wb_sync_input")
pub fn nb_wb_sync_input(now_ms : Double) -> Int32 {
  driver.sync_input(now_ms)
}

///|
#export_name("nb_wb_step")
pub fn nb_wb_step(
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  driver.step(now_ms, vw, vh, dpr)
}

///|
#export_name("nb_wb_needs_frame")
pub fn nb_wb_needs_frame() -> Int32 {
  driver.needs_frame()
}

///|
#export_name("nb_wb_dispose")
pub fn nb_wb_dispose() -> Int32 {
  driver.dispose()
}

///|
#export_name("nb_wb_push_window_focus")
pub fn nb_wb_push_window_focus(focused : Int32) -> Unit {
  driver.push_window_focus(focused != 0)
}

///|
#export_name("nb_wb_push_pointer")
pub fn nb_wb_push_pointer(
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  mods : Int32,
  seq : Int32,
) -> Unit {
  driver.push_pointer(x, y, phase, button, mods, seq)
}

///|
#export_name("nb_wb_push_scroll")
pub fn nb_wb_push_scroll(
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  mods : Int32,
) -> Unit {
  driver.push_scroll(x, y, dx, dy, precise, phase, momentum, mods)
}

///|
#export_name("nb_wb_push_key")
pub fn nb_wb_push_key(
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
  id_lo : Int32,
  id_hi : Int32,
) -> Int32 {
  driver.push_key(
    vk, mods, phase, composing, unmod_text, insert_text, id_lo, id_hi,
  )
}

///|
#export_name("nb_wb_push_ime_marked")
pub fn nb_wb_push_ime_marked(
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  clause_start : Int32,
  clause_len : Int32,
  clause_style : Int32,
) -> Unit {
  driver.push_ime_marked(
    text, sel_start, sel_len, clause_start, clause_len, clause_style,
  )
}

///|
#export_name("nb_wb_push_ime_commit")
pub fn nb_wb_push_ime_commit(text : String) -> Unit {
  driver.push_ime_commit(text)
}

///|
#export_name("nb_wb_push_ime_unmark")
pub fn nb_wb_push_ime_unmark() -> Unit {
  driver.push_ime_unmark()
}

///|
#export_name("nb_wb_push_paste")
pub fn nb_wb_push_paste(text : String) -> Unit {
  driver.push_paste(text)
}

///|
#export_name("nb_wb_push_clip")
pub fn nb_wb_push_clip(text : String, html : String, bare : Int32) -> Unit {
  driver.push_paste(text, html~, bare=bare != 0)
}

///|
#export_name("nb_wb_takes_html")
pub fn nb_wb_takes_html() -> Int32 {
  driver.takes_html().to_int()
}

///|
#export_name("nb_wb_push_ax_action")
pub fn nb_wb_push_ax_action(
  action_kind : Int32,
  ax_rev : Int32,
  id_lo : Int32,
  id_hi : Int32,
  value : String,
) -> Unit {
  driver.push_ax_action(action_kind, ax_rev, id_lo, id_hi, value)
}

///|
#export_name("nb_wb_font_ready")
pub fn nb_wb_font_ready() -> Unit {
  driver.font_ready()
}

///|
#export_name("nb_wb_debug_stat")
pub fn nb_wb_debug_stat(kind : Int32) -> Int32 {
  driver.stat(kind)
}

///|
let font_status : Ref[String] = Ref("")

///|
#export_name("font_status")
pub fn status() -> String {
  font_status.val
}

///|
#export_name("register")
pub fn register(regular : String, bold : String, high : Int32) -> Unit {
  let unpack = text => {
    let text : String = text
    Bytes::from_array(
      FixedArray::makei(text.length(), i => text.code_unit_at(i).to_byte())[:],
    )
  }
  font_status.val = "pending"
  driver.app().unwrap().host
  .driver()
  .register_font(
    [
      @engine.FontFace::new(unpack(regular)),
      @engine.FontFace::new(unpack(bold), weight=700, max_weight=high),
    ],
    done=r => {
      font_status.val = match r {
        Ok(f) => f.outline_name()
        Err(InvalidFont) => "invalid"
        Err(UnsupportedFormat) => "unsupported"
        _ => "error"
      }
    },
  )
}

///|
#export_name("variant")
pub fn variant(data : String, index : Int32) -> Unit {
  let face = @engine.FontFace::new(
    Bytes::from_array(
      FixedArray::makei(data.length(), i => data.code_unit_at(i).to_byte())[:],
    ),
  )
  let settings = match index {
    0 => Some(face)
    1 => face.with_settings(axes=[("wdth", 25)])
    2 =>
      face.with_settings(axes=[("wdth", 151), ("GRAD", 150)], features=[
        ("liga", 0U),
      ])
    3 => face.with_settings(axes=[("wdth", -500)])
    _ => face.with_settings(features=[("pnum", 1U)])
  }
  font_status.val = "pending"
  driver.app().unwrap().host
  .driver()
  .register_font([settings.unwrap()], done=r => {
    font_status.val = if r is Ok(f) { f.outline_name() } else { "invalid" }
  })
}

///|
let activate : Ref[() -> Bool] = Ref(() => false)

///|
#export_name("spell")
pub fn spell() -> Bool {
  (activate.val)()
}

///|
#export_name("nb_wb_wait_ms")
pub fn nb_wb_wait_ms(now : Double) -> Int32 {
  driver.wait_ms(now.to_uint64())
}

///|
let rich_spelling : Ref[Bool] = Ref(false)

///|
let fingers : Ref[Bool] = Ref(false)

///|
let scale : Ref[Double] = Ref(1.0)

///|
let angle : Ref[Float] = Ref(0.0)

///|
let touch_state : Ref[() -> (Double, Double, String)] = Ref(() => (0.0, 0.0, ""))

///|
#export_name("page_status")
pub fn page_status() -> String {
  let (gain, offset, text) = (touch_state.val)()
  "\{gain},\{offset},\{scale.val},\{angle.val},\{text}"
}

///|
let toggle_menu : Ref[() -> Unit] = Ref(() => ())

///|
#export_name("toggle_menu")
pub fn toggle() -> Unit {
  (toggle_menu.val)()
}

///|
#export_name("nb_wb_touch_axes")
pub fn nb_wb_touch_axes(x : Float, y : Float) -> Int32 {
  driver.touch_axes(x, y)
}

///|
let gain_value : Ref[() -> Double] = Ref(() => 0.0)

///|
#export_name("gain")
pub fn gain() -> Double {
  (gain_value.val)()
}
