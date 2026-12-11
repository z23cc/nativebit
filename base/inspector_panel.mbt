///|
/// Pure read-only UI Inspector panel primitive (`docs/phase2-p211-inspector-spec.md` §5.2).
/// - Zero `InspectorSnapshot` stored in `Model`: strictly serializable `#derive(Eq, Debug, ToJson, FromJson)`.
/// - Pure mouse-only interaction (no `text_input`, no focusable controls) so the non-activating
///   `NSPanel` never requests keyboard focus or disturbs the main window's IME/caret.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct InspectorPanelModel {
  selected_idx : Int32
  active_tab : Int32
  scroll_bucket : Int32
}

///|
pub fn InspectorPanelModel::new(
  selected_idx~ : Int32 = 0,
  active_tab~ : Int32 = 0,
  scroll_bucket~ : Int32 = 0,
) -> InspectorPanelModel {
  {
    selected_idx: if selected_idx > 0 {
      selected_idx
    } else {
      0
    },
    active_tab: active_tab.clamp(min=0, max=2),
    scroll_bucket: if scroll_bucket > 0 {
      scroll_bucket
    } else {
      0
    },
  }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum InspectorPanelEvent {
  SelectNode(Int32)
  SelectTab(Int32)
  ScrollBucketChanged(Int32)
}

///|
pub fn inspector_panel_update(
  model : InspectorPanelModel,
  ev : InspectorPanelEvent,
  snapshot : @engine.InspectorSnapshot?,
) -> InspectorPanelModel {
  match ev {
    SelectNode(idx) => {
      let clamped = match snapshot {
        Some(snap) =>
          if snap.nodes.length() <= 0 {
            0
          } else {
            idx.clamp(min=0, max=snap.nodes.length() - 1)
          }
        None => if idx > 0 { idx } else { 0 }
      }
      { ..model, selected_idx: clamped, }
    }
    SelectTab(tab) => { ..model, active_tab: tab.clamp(min=0, max=2), }
    ScrollBucketChanged(bucket) =>
      { ..model, scroll_bucket: if bucket > 0 { bucket } else { 0 }, }
  }
}

///|
fn format_caps_label(caps : UInt32) -> String {
  let has_rc = (caps & @engine.host_cap_rounded_clip) != 0U
  let has_ic = (caps & @engine.host_cap_r8_icon_atlas) != 0U
  if has_rc && has_ic {
    "RCLIP+ICON"
  } else if has_rc {
    "RCLIP"
  } else if has_ic {
    "ICON"
  } else {
    "BASE"
  }
}

///|
fn format_rect_compact(r : @nb.Rect) -> String {
  let x = r.x.to_int()
  let y = r.y.to_int()
  let w = r.w.to_int()
  let h = r.h.to_int()
  "(\{x}, \{y}, \{w}x\{h})"
}

///|
fn format_node_kind(n : @engine.InspectorNode) -> String {
  if n.has_icon {
    "Icon"
  } else if n.has_surface {
    "Surface"
  } else {
    match n.kind {
      Box => "Box"
      Text => "Text"
    }
  }
}

///|
fn format_tree_row_label(n : @engine.InspectorNode) -> String {
  let indent_depth = n.depth.clamp(min=0, max=12)
  let buf = StringBuilder()
  for _i = 0; _i < indent_depth; _i = _i + 1 {
    buf.write_string("  ")
  }
  buf.write_string(format_node_kind(n))
  buf.write_string(" #")
  buf.write_string(n.id.idx.to_string())
  if n.key != 0UL {
    buf.write_string(" k=")
    buf.write_string(n.key.to_string())
  }
  if n.rounded_clip {
    buf.write_string(" [rclip]")
  }
  if n.exiting {
    buf.write_string(" [exit]")
  }
  if n.inert {
    buf.write_string(" [inert]")
  }
  if n.active_springs > 0 {
    buf.write_string(" [sp:")
    buf.write_string(n.active_springs.to_string())
    buf.write_string("]")
  }
  if n.text_preview.length() > 0 {
    buf.write_string(" \"")
    buf.write_string(n.text_preview)
    buf.write_string("\"")
  }
  buf.to_string()
}

///|
fn[Msg] inspector_kv_row(
  label : String,
  value : String,
  theme : Theme,
  row_key : UInt64,
) -> @element.Element[Msg] {
  @element.div()
  .key(row_key)
  .row()
  .justify_content(SpaceBetween)
  .align_items(Center)
  .w(Pct(1.0))
  .h_pt(22.0)
  .padding(2.0)
  .child(
    @element.text(
      label,
      size_pt=theme.label_size_pt,
      color=theme.text_muted,
      wrap=false,
    ),
  )
  .child(
    @element.text(
      value,
      size_pt=theme.label_size_pt,
      color=theme.text_primary,
      wrap=false,
    ),
  )
}

///|
fn[Msg] inspector_tab_button(
  title : String,
  tab_idx : Int32,
  active_tab : Int32,
  lift : (InspectorPanelEvent) -> Msg,
  theme : Theme,
) -> @element.Element[Msg] {
  let is_active = tab_idx == active_tab
  let bg = if is_active { theme.accent } else { theme.bg_elevated }
  let fg = if is_active {
    @nb.Color::rgb(255, 255, 255)
  } else {
    theme.text_primary
  }
  @element.div()
  .key(0x494E535054414200UL + tab_idx.to_uint64())
  .row()
  .justify_content(Center)
  .align_items(Center)
  .flex_grow(1.0)
  .h_pt(26.0)
  .bg(bg)
  .radius(6.0)
  .border(1.0, if is_active { theme.accent } else { theme.border })
  .state(
    @engine.state_hover,
    @engine.patch().bg(if is_active { theme.accent } else { theme.bg_hover }),
  )
  .on_click(lift(SelectTab(tab_idx)))
  .child(
    @element.text(title, size_pt=theme.label_size_pt, color=fg, wrap=false),
  )
}

///|
/// Render the pure mouse-only read-only Inspector panel consuming an immutable `InspectorSnapshot?`.
pub fn[Msg] inspector_panel_view(
  model : InspectorPanelModel,
  snapshot : @engine.InspectorSnapshot?,
  lift : (InspectorPanelEvent) -> Msg,
  theme : Theme,
  width_pt~ : Float = 420.0,
  height_pt~ : Float = 620.0,
) -> @element.Element[Msg] {
  let safe_w = if width_pt > 160.0 { width_pt } else { 160.0 }
  let safe_h = if height_pt > 200.0 { height_pt } else { 200.0 }
  let pad = theme.padding_pt
  let inner_w = safe_w - pad * (2.0 : Float)
  let header_h : Float = 66.0
  let tabs_h : Float = 28.0
  let gap_pt : Float = 8.0
  let body_h = safe_h -
    pad * (2.0 : Float) -
    header_h -
    tabs_h -
    gap_pt * (2.0 : Float)
  let safe_body_h = if body_h > 80.0 { body_h } else { 80.0 }
  let active_tab = model.active_tab.clamp(min=0, max=2)

  let (status_line, metrics_line) = match snapshot {
    None =>
      (
        "Waiting for next Accepted frame…", "No accepted snapshot captured yet",
      )
    Some(snap) => {
      let freshness = if snap.stale { "STALE" } else { "FRESH" }
      let caps_str = format_caps_label(snap.negotiated_caps)
      let s1 = "Frame #\{snap.accepted_frame_id} [\{freshness}] · caps=\{caps_str}"
      let s2 = "nodes=\{snap.node_count} hits=\{snap.hit_count} layers=\{snap.layer_count} springs=\{snap.active_spring_count} audit=\{snap.audit_hard_count}/\{snap.audit_warn_count}"
      (s1, s2)
    }
  }

  let header = @element.div()
    .key(0x494E535048445201UL)
    .col()
    .w_pt(inner_w)
    .h_pt(header_h)
    .padding(6.0)
    .gap(2.0)
    .bg(theme.bg_elevated)
    .border(1.0, theme.border)
    .radius(theme.radius_pt)
    .clip_rounded()
    .child(
      @element.text(
        "NativeBit Inspector (Read-Only)",
        size_pt=theme.font_size_pt,
        color=theme.text_primary,
        wrap=false,
      ),
    )
    .child(
      @element.text(
        status_line,
        size_pt=theme.label_size_pt,
        color=theme.accent,
        wrap=false,
      ),
    )
    .child(
      @element.text(
        metrics_line,
        size_pt=11.0,
        color=theme.text_muted,
        wrap=false,
      ),
    )

  let tab_bar = @element.div()
    .key(0x494E535054414252UL)
    .row()
    .align_items(Center)
    .w_pt(inner_w)
    .h_pt(tabs_h)
    .gap(6.0)
    .child(inspector_tab_button("Tree", 0, active_tab, lift, theme))
    .child(inspector_tab_button("Box & Props", 1, active_tab, lift, theme))
    .child(inspector_tab_button("Perf & Audit", 2, active_tab, lift, theme))

  let body_content : @element.Element[Msg] = match snapshot {
    None =>
      @element.div()
      .key(0x494E535057414954UL)
      .col()
      .justify_content(Center)
      .align_items(Center)
      .w(Pct(1.0))
      .h(Pct(1.0))
      .padding(12.0)
      .child(
        @element.text(
          "Waiting for next Accepted frame…",
          size_pt=theme.font_size_pt,
          color=theme.text_muted,
          wrap=true,
        ),
      )
    Some(snap) => {
      let node_len = snap.nodes.length()
      let eff_sel = if node_len <= 0 {
        -1
      } else {
        model.selected_idx.clamp(min=0, max=node_len - 1)
      }
      if active_tab == 0 {
        let list_w = if inner_w > 12.0 { inner_w - 12.0 } else { inner_w }
        let footer_h : Float = 26.0
        let list_h = if safe_body_h > footer_h + 40.0 {
          safe_body_h - footer_h - 14.0
        } else {
          40.0
        }
        let row_h_pt : Double = 24.0
        let list_el = @element.virtual_list(
          0x494E535054524545UL,
          node_len,
          row_h_pt,
          list_h.to_double(),
          model.scroll_bucket,
          fn(b) { lift(ScrollBucketChanged(b)) },
          fn(row_idx) {
            let n = snap.nodes[row_idx]
            let is_sel = row_idx == eff_sel
            let row_bg = if is_sel {
              theme.bg_selected
            } else if row_idx % 2 == 1 {
              theme.bg_input
            } else {
              theme.bg_elevated
            }
            let row_fg = if is_sel {
              @nb.Color::rgb(255, 255, 255)
            } else if n.inert || n.exiting {
              theme.text_disabled
            } else {
              theme.text_primary
            }
            @element.div()
            .key(0x494E5350524F5700UL + row_idx.to_uint64())
            .row()
            .align_items(Center)
            .w(Pct(1.0))
            .h_pt(24.0)
            .padding(4.0)
            .bg(row_bg)
            .state(
              @engine.state_hover,
              @engine.patch().bg(
                if is_sel {
                  theme.bg_selected
                } else {
                  theme.bg_hover
                },
              ),
            )
            .on_click(lift(SelectNode(row_idx)))
            .child(
              @element.text(
                format_tree_row_label(n),
                size_pt=11.0,
                color=row_fg,
                wrap=false,
              ),
            )
          },
          overscan=6,
          stride=4,
        ).w_pt(list_w)
        let sel_summary = if eff_sel >= 0 && eff_sel < node_len {
          let sn = snap.nodes[eff_sel]
          "Selected #\{sn.id.idx} (\{format_node_kind(sn)}) pres=\{format_rect_compact(sn.presented_rect)}"
        } else {
          "No nodes in snapshot"
        }
        @element.div()
        .key(0x494E535054524530UL)
        .col()
        .w(Pct(1.0))
        .h(Pct(1.0))
        .padding(4.0)
        .gap(4.0)
        .child(list_el)
        .child(
          @element.div()
          .key(0x494E535053454C01UL)
          .row()
          .align_items(Center)
          .w(Pct(1.0))
          .h_pt(footer_h)
          .padding(4.0)
          .bg(theme.bg_input)
          .radius(4.0)
          .child(
            @element.text(
              sel_summary,
              size_pt=11.0,
              color=theme.text_muted,
              wrap=false,
            ),
          ),
        )
      } else if active_tab == 1 {
        let mut col = @element.div()
          .key(0x494E5350424F5831UL)
          .col()
          .w(Pct(1.0))
          .h(Pct(1.0))
          .padding(8.0)
          .gap(2.0)
        if eff_sel >= 0 && eff_sel < node_len {
          let sn = snap.nodes[eff_sel]
          col = col
            .child(
              inspector_kv_row(
                "StableId",
                "idx=\{sn.id.idx} gen=\{sn.id.gen}",
                theme,
                0x494E53504B560001UL,
              ),
            )
            .child(
              inspector_kv_row(
                "Key / Kind",
                "\{sn.key} / \{format_node_kind(sn)}",
                theme,
                0x494E53504B560002UL,
              ),
            )
            .child(
              inspector_kv_row(
                "Depth / Layer",
                "d=\{sn.depth} layer=\{sn.layer_idx} exit=\{sn.exiting} inert=\{sn.inert}",
                theme,
                0x494E53504B560003UL,
              ),
            )
            .child(
              inspector_kv_row(
                "Layout Rect",
                format_rect_compact(sn.layout_rect),
                theme,
                0x494E53504B560004UL,
              ),
            )
            .child(
              inspector_kv_row(
                "Presented Rect",
                format_rect_compact(sn.presented_rect),
                theme,
                0x494E53504B560005UL,
              ),
            )
            .child(
              inspector_kv_row(
                "Clip Rect",
                format_rect_compact(sn.clip_rect),
                theme,
                0x494E53504B560006UL,
              ),
            )
            .child(
              inspector_kv_row(
                "Rounded Clip",
                "own=\{sn.rounded_clip} chain_len=\{sn.rclip_len}",
                theme,
                0x494E53504B560007UL,
              ),
            )
            .child(
              inspector_kv_row(
                "Flags / State",
                "state=\{sn.state_mask} ctrl=\{sn.control_flags} springs=\{sn.active_springs}",
                theme,
                0x494E53504B560008UL,
              ),
            )
            .child(
              inspector_kv_row(
                "Text Preview",
                if sn.text_preview.length() > 0 {
                  sn.text_preview
                } else {
                  "(none)"
                },
                theme,
                0x494E53504B560009UL,
              ),
            )
        } else {
          col = col.child(
            @element.text(
              "No node selected",
              size_pt=theme.font_size_pt,
              color=theme.text_muted,
              wrap=false,
            ),
          )
        }
        col
      } else {
        @element.div()
        .key(0x494E535050524632UL)
        .col()
        .w(Pct(1.0))
        .h(Pct(1.0))
        .padding(8.0)
        .gap(2.0)
        .child(
          inspector_kv_row(
            "Accepted Frame",
            "#\{snap.accepted_frame_id}",
            theme,
            0x494E535050460001UL,
          ),
        )
        .child(
          inspector_kv_row(
            "Snapshot State",
            if snap.stale {
              "STALE (mutated/rejected)"
            } else {
              "FRESH (in sync)"
            },
            theme,
            0x494E535050460002UL,
          ),
        )
        .child(
          inspector_kv_row(
            "Negotiated Caps",
            "\{format_caps_label(snap.negotiated_caps)} (\{snap.negotiated_caps})",
            theme,
            0x494E535050460003UL,
          ),
        )
        .child(
          inspector_kv_row(
            "Scene Nodes / Hits",
            "\{snap.node_count} nodes / \{snap.hit_count} hits",
            theme,
            0x494E535050460004UL,
          ),
        )
        .child(
          inspector_kv_row(
            "Layers / Springs",
            "\{snap.layer_count} layers / \{snap.active_spring_count} active springs",
            theme,
            0x494E535050460005UL,
          ),
        )
        .child(
          inspector_kv_row(
            "Audit (Hard / Warn)",
            "\{snap.audit_hard_count} hard / \{snap.audit_warn_count} warn",
            theme,
            0x494E535050460006UL,
          ),
        )
        .child(
          inspector_kv_row(
            "Frozen RClip Floats",
            "\{snap.rclip_floats.length()}",
            theme,
            0x494E535050460007UL,
          ),
        )
      }
    }
  }

  let body = @element.div()
    .key(0x494E5350424F4459UL)
    .col()
    .w_pt(inner_w)
    .h_pt(safe_body_h)
    .bg(theme.bg_elevated)
    .border(1.0, theme.border)
    .radius(theme.radius_pt)
    .clip_rounded()
    .child(body_content)

  @element.div()
  .key(0x494E5350524F4F54UL)
  .col()
  .w_pt(safe_w)
  .h_pt(safe_h)
  .padding(pad)
  .gap(gap_pt)
  .bg(theme.bg_surface)
  .child(header)
  .child(tab_bar)
  .child(body)
}
