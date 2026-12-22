///|
priv struct Form {
  driver : @signal.SceneDriver
  check : Bool
}

///|
impl @runtime_abi.BundlePort for Form with fn mount(self, _, _) {
  let driver = self.driver
  guard driver.root() is Some(root) else { return -1 }
  let sc = root.scope()
  let ui = @widgets.Ui::new(driver, sc, palette=@widgets.Palette::light())
  let page = ui.surface(
    sc,
    root,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      direction: Column,
      gap: 16.0,
      pad_t: 24.0,
      pad_l: 24.0,
      pad_r: 24.0,
      pad_b: 24.0,
    },
    paint=p => { ..@engine.PaintStyle::default(), bg: p.bg_surface, },
  )
  let messages = sc.signal(false)
  let fallback = sc.signal(false)
  ui.text(sc, page, () => "输入框错误提示", size=22.0, color=p => {
    p.text_primary
  })
  |> ignore
  let field = (key, label, initial, multiline, error) => {
    let buffer = @signal.TextBuffer::new(sc, initial~, multiline~)
    if self.check {
      buffer.select_all() |> ignore
    }
    ui.text_input(
      sc,
      page,
      key,
      buffer,
      label~,
      layout=l => l.with_w(Pct(100.0)),
      input_h=if multiline { 100.0 } else { 38.0 },
      error=() => if messages.get() { error } else { "" },
    )
  }
  let name = field(1UL, "姓名", "小林", false, "请填写完整姓名")
  let notes = field(
    2UL, "备注", "第一行\n第二行", true, "请补充联系方式",
  )
  let actions = ui.row(sc, page, gap=10.0)
  ui.button(
    sc,
    actions,
    3UL,
    () => "显示错误",
    () => {
      fallback.set(false)
      messages.set(true)
    },
    primary=true,
  )
  |> ignore
  ui.button(sc, actions, 4UL, () => "清除", () => {
    messages.set(false)
    fallback.set(false)
  })
  |> ignore
  // While messages are visible, text_input owns the invalid bit and its error link.
  ui.button(
    sc,
    actions,
    5UL,
    () => "仅标记无效",
    () => if !messages.peek() { fallback.set(true) },
    enabled=() => !messages.get(),
  )
  |> ignore
  sc.effect(() => {
    if !messages.get() {
      let invalid = fallback.get()
      driver.set_ax_invalid(name, invalid) |> ignore
      driver.set_ax_invalid(notes, invalid) |> ignore
    }
  })
  ui.text(
    sc,
    page,
    () => {
      if messages.get() {
        "已显示两条错误。清除后可单独测试无效标记。"
      } else if fallback.get() {
        "已标记无效。请检查 VoiceOver 的默认提示。"
      } else {
        "可编辑两个字段。切换错误状态会保留输入内容。"
      }
    },
    size=14.0,
    color=p => p.text_muted,
    wrap=true,
  )
  |> ignore
  0
}

///|
impl @runtime_abi.BundlePort for Form with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Form with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Form with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for Form with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Form with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Form with fn close(_) {
  0
}

///|
fn run(check : Bool) -> Unit raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(
      contract_version="ax-validation@1",
      platform="macos",
    ),
  )
  guard host.load_static(Form::{ driver, check, }) == 0 else {
    fail("Could not load form")
  }
  if check {
    check_window(host)
  } else {
    @mac.run_signal(host, title="NativeBit AX", width=500, height=450)
  }
}

///|
fn main {
  let args = @env.args()
  let check = args.length() == 2 && args[1] == "--check"
  if args.length() > 1 && !check {
    println("Usage: ax_validation_mac [--check]")
    @env.exit(2)
    return
  }
  run(check) catch {
    e => {
      println("MAC_AX_VALIDATION_FAIL \{e}")
      @env.exit(1)
      return
    }
  }
  if check {
    println("MAC_AX_VALIDATION_PASS")
  }
}
