///|
/// Portable 4-backend P3.5 `ax-tree` equivalence suite (`docs/phase3-spec.md` §5 row P3.5).
/// Runs the exact `base/` workbench widget stack (`virtual_list_view` 100k rows, `text_input_view`,
/// `command_palette_view` Dialog, `menu_view` Menu/MenuItem, theme button) across ALL 4 targets
/// (`wasm`, `wasm-gc`, `js`, `native`), verifying two-run byte-identical `NBAX` v1 determinism,
/// idle zero-submit activation, modal inert hiding, and double-verified `Press`/`Focus`/`SetValue`.

///|
priv struct BaseAxTreeState {
  dark : Bool
  vl : @base.VirtualListModel
  search : @base.TextInputModel
  palette : @base.CommandPaletteModel
  menu : @base.MenuModel
}

///|
priv enum BaseAxTreeMsg {
  AxToggleDark
  AxVlEv(@base.VirtualListEvent)
  AxSearchEv(@base.TextInputEvent)
  AxPaletteEv(@base.CommandPaletteEvent)
  AxMenuEv(@base.MenuEvent)
  AxOpenPal
  AxOpenMenu
}

///|
let base_ax_menu_root_id : UInt64 = @element.hash_key_str("base-ax-menu-root")

///|
fn base_ax_menu_items(id : UInt64) -> Array[@base.MenuItem] {
  if id == base_ax_menu_root_id {
    [
      @base.menu_action(1UL, "Open File", 10U),
      @base.menu_action(2UL, "Disabled Item", 11U, disabled=true),
    ]
  } else {
    []
  }
}

///|
fn base_ax_cmd_items() -> Array[@base.CommandItem] {
  [
    @base.command_item(101U, "Toggle Dark", subtitle="theme"),
    @base.command_item(102U, "Jump Mid", subtitle="list"),
  ]
}

///|
fn base_ax_tree_app() -> @element.App[BaseAxTreeState, BaseAxTreeMsg] {
  {
    update: fn(st, msg) {
      match msg {
        AxToggleDark => { ..st, dark: !st.dark, }
        AxVlEv(ev) => {
          let (nv, _) = @base.virtual_list_update(st.vl, ev, 100_000)
          { ..st, vl: nv, }
        }
        AxSearchEv(ev) => {
          let (ns, _) = @base.text_input_update(st.search, ev)
          { ..st, search: ns, }
        }
        AxPaletteEv(ev) => {
          let (np, _) = @base.command_palette_update(
            st.palette,
            ev,
            base_ax_cmd_items(),
          )
          { ..st, palette: np, }
        }
        AxMenuEv(ev) => {
          let (nm, _) = @base.menu_update(st.menu, ev, base_ax_menu_items)
          { ..st, menu: nm, }
        }
        AxOpenPal => {
          let (np, _) = @base.command_palette_update(
            st.palette,
            Open,
            base_ax_cmd_items(),
          )
          { ..st, palette: np, menu: @base.MenuModel::closed(), }
        }
        AxOpenMenu => {
          let (nm, _) = @base.menu_update(
            st.menu,
            Open(base_ax_menu_root_id),
            base_ax_menu_items,
          )
          { ..st, menu: nm, palette: @base.CommandPaletteModel::closed(), }
        }
      }
    },
    view: fn(st) {
      let th = if st.dark { @base.Theme::dark() } else { @base.Theme::light() }
      let vl = @base.virtual_list_view(
        st.vl,
        fn(ev) { AxVlEv(ev) },
        th,
        @element.hash_key_str("base-ax-vl"),
        100_000,
        200.0,
        fn(r, _, _) { @element.text("Row #\{r}", size_pt=12.0) },
        overscan=2,
        width_pt=240.0,
      )
      let search = @base.text_input_view(
        st.search,
        fn(ev) { AxSearchEv(ev) },
        th,
        @element.hash_key_str("base-ax-search"),
        label="Search",
        width_pt=240.0,
      )
      let theme_btn = @element.div()
        .key_str("base-ax-theme-btn")
        .w_pt(80.0)
        .h_pt(26.0)
        .focusable()
        .on_click(AxToggleDark)
        .child(@element.text("Theme", size_pt=12.0))
      let menu_anchor = @element.div()
        .key(@element.hash_key_str("base-ax-menu-anchor"))
        .w_pt(80.0)
        .h_pt(26.0)
        .focusable()
        .on_click(AxOpenMenu)
        .child(@element.text("Menu", size_pt=12.0))
      let main_root = @element.div()
        .key_str("base-ax-root")
        .w_pt(640.0)
        .h_pt(400.0)
        .child(theme_btn)
        .child(menu_anchor)
        .child(search)
        .child(vl)
      let layers = @base.menu_view(
        st.menu,
        fn(ev) { AxMenuEv(ev) },
        th,
        @element.hash_key_str("base-ax-menu-anchor"),
        base_ax_menu_items,
      )
      if @base.command_palette_view(
          st.palette,
          fn(ev) { AxPaletteEv(ev) },
          th,
          @element.hash_key_str("base-ax-pal"),
          base_ax_cmd_items(),
          placeholder_header="Commands",
        )
        is Some(p) {
        layers.push(p)
      }
      @element.layer_stack(main_root, layers)
    },
    on_host: fn(_) { None },
  }
}

///|
fn run_portable_ax_tree_once() -> (FixedArray[Byte], FixedArray[Byte], Int32) raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let init : BaseAxTreeState = {
    dark: true,
    vl: @base.VirtualListModel::new(active=0, bucket=0, selected=-1),
    search: @base.TextInputModel::new(text="init"),
    palette: @base.CommandPaletteModel::closed(),
    menu: @base.MenuModel::closed(),
  }
  let rt = @element.Runtime::new(base_ax_tree_app(), init, 640.0, 400.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)
  assert_eq(
    rt.frame_with_host_ext([], 1_000UL, shaper, icons, host, clip, fn(_, _) {
      Accepted
    }),
    Some(Accepted),
  )
  let (_, _, enc0) = rt.stats()

  // Zero-submit idle activation
  rt.set_ax_capture(true)
  let snap1 = rt.capture_ax_snapshot().unwrap()
  let (_, _, enc1) = rt.stats()
  assert_eq(enc1, enc0)
  let pkt1 = rt.encode_next_ax_packet(snap1)
  let dec1 = @element.decode_nbax_v1(pkt1.bytes).unwrap()
  rt.commit_ax_publish_success(pkt1.next_published_values)

  let mut theme_pk = 0UL
  let mut search_pk = 0UL
  let mut saw_list = false
  let mut saw_row = false
  for nd in dec1.nodes {
    if nd.role is Button && nd.label == "Theme" {
      theme_pk = nd.packed_id
    }
    if nd.role is TextField {
      assert_eq(nd.label, "Search")
      search_pk = nd.packed_id
    }
    if nd.role is List && nd.row_count == 100_000 {
      saw_list = true
    }
    if nd.role is Row && nd.row_count == 100_000 {
      saw_row = true
    }
  }
  assert_true(theme_pk != 0UL && search_pk != 0UL && saw_list && saw_row)

  // Press + Focus + SetValue
  assert_true(rt.apply_ax_action(Press(theme_pk)))
  assert_true(!rt.state().dark)
  assert_true(rt.apply_ax_action(Focus(search_pk)))
  assert_true(rt.apply_ax_action(SetValue(search_pk, "hello-ax")))
  assert_eq(rt.state().search.edit.edit.text, "hello-ax")

  // Menu exposes Menu + MenuItem (including disabled item)
  rt.dispatch_msg(AxOpenMenu)
  assert_eq(
    rt.frame_with_host_ext([], 2_000UL, shaper, icons, host, clip, fn(_, _) {
      Accepted
    }),
    Some(Accepted),
  )
  let snap_menu = rt.capture_ax_snapshot().unwrap()
  let mut saw_menu = false
  let mut saw_enabled_mi = false
  let mut saw_disabled_mi = false
  for nd in snap_menu.nodes {
    if nd.role is Menu {
      saw_menu = true
    }
    if nd.role is MenuItem && nd.label == "Open File" && nd.enabled {
      saw_enabled_mi = true
    }
    if nd.role is MenuItem && nd.label == "Disabled Item" && !nd.enabled {
      saw_disabled_mi = true
    }
  }
  assert_true(saw_menu && saw_enabled_mi && saw_disabled_mi)

  // Modal CommandPalette exposes Dialog & hides inert background Theme button
  rt.dispatch_msg(AxOpenPal)
  assert_eq(
    rt.frame_with_host_ext([], 3_000UL, shaper, icons, host, clip, fn(_, _) {
      Accepted
    }),
    Some(Accepted),
  )
  let snap2 = rt.capture_ax_snapshot().unwrap()
  let pkt2 = rt.encode_next_ax_packet(snap2)
  let dec2 = @element.decode_nbax_v1(pkt2.bytes).unwrap()
  let mut saw_dialog = false
  let mut saw_bg_theme = false
  for nd in dec2.nodes {
    if nd.role is Dialog && nd.label == "Commands" {
      saw_dialog = true
    }
    if nd.packed_id == theme_pk {
      saw_bg_theme = true
    }
  }
  assert_true(saw_dialog && !saw_bg_theme)
  assert_true(!rt.apply_ax_action(Press(theme_pk)))
  assert_eq(rt.audit_last_accepted().hard_count(), 0)
  (pkt1.bytes, pkt2.bytes, dec2.nodes.length())
}

///|
test "p35_portable_four_target_ax_tree_determinism" {
  let (b1a, b2a, na) = run_portable_ax_tree_once()
  let (b1b, b2b, nb) = run_portable_ax_tree_once()
  assert_eq(na, nb)
  assert_eq(b1a, b1b)
  assert_eq(b2a, b2b)
}
