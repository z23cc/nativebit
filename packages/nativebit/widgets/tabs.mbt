///|
let tab_indicator_pt : Float = 2.0

///|
let tab_gap_pt : Float = 2.0

///|
/// Controlled tabs above a panel or to its left (vertical, Up/Down). A tab is selected when its key equals `selected()`;
/// when none matches, none is. Returns the panel node: the caller fills it with the selected
/// page, usually through `show_in`. The tab strip is a roving group: Tab enters on the selected
/// tab if it is enabled, otherwise on the first enabled one; Left/Right, Home and End move focus
/// and select, skipping disabled tabs. `label` names the strip for AX; the panel takes the
/// selected tab's label and points at that tab. Without `focusable` the tabs answer clicks
/// only, for a panel that never takes keyboard focus.
pub fn Ui::tabs(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  items : Array[Choice],
  selected : () -> UInt64,
  on_select : (UInt64) -> Unit,
  enabled~ : () -> Bool = always,
  vertical~ : Bool = false,
  gap~ : Float = 12.0,
  focusable~ : Bool = true,
) -> @signal.NodeHandle {
  let outer = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: if vertical {
      Row
    } else {
      Column
    },
    gap,
  })
  let head = self.add_box(sc, outer, part_key(key, 0x48454144UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  })
  let strip = self.add_box(sc, head, part_key(key, 0x5441424CUL))
  strip.bind_layout(() => {
    ..(if vertical {
      @engine.LayoutStyle::default()
    } else {
      @engine.LayoutStyle::default().with_h(Pt(self.metrics.get().control_h()))
    }),
    direction: if vertical {
      Column
    } else {
      Row
    },
    gap: tab_gap_pt,
    flex_shrink: 0.0,
  })
  if vertical {
    roving_vertical(strip) |> ignore
  } else {
    roving_horizontal(strip) |> ignore
  }
  strip.bind_control_flags(() => {
    if enabled() {
      0U
    } else {
      @engine.ctrl_disabled
    }
  })
  self.driver.set_ax_role(strip, Some(TabList)) |> ignore
  self.driver.set_ax_label(strip, label) |> ignore
  if !vertical {
    self.hairline(sc, head) |> ignore
  }
  let panel = self.add_box(sc, outer, part_key(key, 0x50414E4CUL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_grow: 1.0,
  })
  let tabs : Array[@signal.NodeHandle] = []
  for ax_index, item in items {
    let item_on = () => enabled() && !item.disabled
    let is_selected = () => selected() == item.key
    let tab = self.add_box(sc, strip, item.key)
    tab.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_h(
        Pt(self.metrics.get().control_h()),
      ),
      direction: if vertical {
        Row
      } else {
        Column
      },
      flex_shrink: 0.0,
    })
    let style = () => {
      self.palette.get().control_style(Ghost, disabled=!item_on())
    }
    tab.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
    tab.bind_style_deltas(() => style().deltas(0.0))
    let face = self.add_box(sc, tab, part_key(item.key, 0x46414345UL))
    face.bind_layout(() => {
      let m = self.metrics.get()
      {
        ..@engine.LayoutStyle::default(),
        direction: Row,
        flex_grow: 1.0,
        align_items: Center,
        justify_content: if vertical {
          Start
        } else {
          Center
        },
        pad_l: m.space(Md),
        pad_r: m.space(Md),
      }
    })
    self.add_text(
      sc,
      face,
      part_key(item.key, 0x54455854UL),
      () => item.label,
      size=m => m.font_size_pt,
      color=p => {
        if !item_on() {
          p.text_disabled
        } else if is_selected() {
          p.text_primary
        } else {
          p.text_muted
        }
      },
      layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
    )
    |> ignore
    let bar = self.add_box(
      sc,
      tab,
      part_key(item.key, 0x42415220UL),
      layout=if vertical {
        @engine.LayoutStyle::default().with_w(Pt(tab_indicator_pt))
      } else {
        @engine.LayoutStyle::default().with_h(Pt(tab_indicator_pt))
      },
    )
    bar.bind_paint(() => {
      let p = self.palette.get()
      Some({
        ..@engine.PaintStyle::default(),
        bg: if !is_selected() {
          @nb.Color::transparent()
        } else if item_on() {
          p.accent
        } else {
          p.text_disabled
        },
      })
    })
    tab.bind_control_flags(() => {
      let flags = control_flags(
        item_on(),
        if is_selected() {
          @engine.ctrl_roving_choice | @engine.ctrl_roving_selected
        } else {
          @engine.ctrl_roving_choice
        },
      )
      if focusable {
        flags
      } else {
        flags & (@engine.ctrl_focusable ^ 0xFFFF_FFFFU)
      }
    })
    self.driver.on_action(tab, () => on_select(item.key)) |> ignore
    self.driver.set_ax_label(tab, item.label) |> ignore
    self.driver.set_ax_hidden(face, true) |> ignore
    self.driver.set_ax_hidden(bar, true) |> ignore
    sc.effect(() => {
      self.driver.set_ax_role(
        tab,
        Some(
          TabItem(
            is_selected(),
            @signal.AxPosition::new(ax_index + 1, items.length()).unwrap(),
          ),
        ),
      )
      |> ignore
    })
    tabs.push(tab)
  }
  self.driver.set_ax_role(panel, Some(TabPanel)) |> ignore
  sc.effect(() => {
    let current = selected()
    let mut owner : @signal.NodeHandle? = None
    let mut panel_label = ""
    for i, item in items {
      if item.key == current {
        owner = Some(tabs[i])
        panel_label = item.label
        break
      }
    }
    self.driver.set_ax_owner(panel, owner) |> ignore
    self.driver.set_ax_label(panel, panel_label) |> ignore
  })
  panel
}
