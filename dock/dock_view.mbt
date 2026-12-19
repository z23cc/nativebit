///|
let tab_bar_height : Float = 34.0

///|
fn tab_rects(bounds : @nb.Rect) -> (@nb.Rect, @nb.Rect, @nb.Rect) {
  let { x, y, w, h, } = bounds
  let strip = h.min(tab_bar_height)
  let toolbar = (h - strip).min(28.0)
  let body = h - strip - toolbar
  (
    @nb.Rect::new(x, y, w, strip),
    @nb.Rect::new(x, y + strip, w, body),
    @nb.Rect::new(x, y + strip + body, w, toolbar),
  )
}

///|
fn DockNode::content_bounds(
  self : DockNode,
  tab : String,
  bounds : @nb.Rect,
) -> @nb.Rect? {
  match self {
    Tabs(_, _, Some(active)) if active == tab => {
      let (_, body, _) = tab_rects(bounds)
      Some(body)
    }
    Tabs(_, _, _) => None
    Split(_, axis, ratio, first, second) => {
      let (a, _, b) = split_rects(bounds, axis, ratio)
      if first.content_bounds(tab, a) is Some(body) {
        Some(body)
      } else {
        second.content_bounds(tab, b)
      }
    }
  }
}

///|
/// Return the active tab's content rectangle in window points.
pub fn DockState::content_bounds(
  self : DockState,
  tab : String,
  bounds : @nb.Rect,
) -> @nb.Rect? {
  self.layout.root().content_bounds(tab, bounds.sanitize())
}

///|
fn tab_width(width : Float, count : Int32) -> Float {
  (width / Float::from_int(count.max(1))).min(176.0)
}

///|
fn DockNode::drop_at(
  self : DockNode,
  bounds : @nb.Rect,
  x : Float,
  y : Float,
) -> DropTarget? {
  guard x >= bounds.x &&
    x < bounds.x + bounds.w &&
    y >= bounds.y &&
    y < bounds.y + bounds.h else {
    return None
  }
  match self {
    Split(_, axis, ratio, first, second) => {
      let (a, _, b) = split_rects(bounds, axis, ratio)
      if first.drop_at(a, x, y) is Some(target) {
        Some(target)
      } else {
        second.drop_at(b, x, y)
      }
    }
    Tabs(group, tabs, _) => {
      let slot = if y < bounds.y + tab_bar_height && !tabs.is_empty() {
        ((x - bounds.x) / tab_width(bounds.w, tabs.length()) + 0.5)
        .to_int()
        .min(tabs.length())
      } else {
        tabs.length()
      }
      Some({ group, slot, })
    }
  }
}

///|
fn DockNode::collect_groups(
  self : DockNode,
  groups : Array[(String, Int32)],
) -> Unit {
  match self {
    Tabs(id, tabs, _) => groups.push((id, tabs.length()))
    Split(_, _, _, first, second) => {
      first.collect_groups(groups)
      second.collect_groups(groups)
    }
  }
}

///|
priv struct DockView[Msg] {
  state : DockState
  lift : (DockEvent) -> Msg
  bounds : @nb.Rect
  theme : @base.Theme
  key : UInt64
  tab_label : (String) -> String
  content : (String) -> @element.Element[Msg]
  pill_tabs : Bool
  group_label : (String) -> String
  groups : Array[(String, Int32)]
}

///|
fn[Msg] DockView::toolbar(
  self : DockView[Msg],
  group : String,
  tabs : Array[String],
  selected : String,
  bounds : @nb.Rect,
) -> @element.Element[Msg] {
  let group_index = self.groups.search_by(entry => entry.0 == group).unwrap()
  let tab_index = tabs.search(selected).unwrap()
  let tab_label = (self.tab_label)(selected)
  let actions = [
    (
      "←",
      "Move \{tab_label} one position left",
      Some((group, tab_index - 1)).filter(_ => tab_index > 0),
    ),
    (
      "→",
      "Move \{tab_label} one position right",
      Some((group, tab_index + 1)).filter(_ => tab_index + 1 < tabs.length()),
    ),
    ("⇤", "previous group", self.groups.get(group_index - 1)),
    ("⇥", "next group", self.groups.get(group_index + 1)),
  ]
  let width = (bounds.w / 4.0).min(34.0)
  @element.div()
  .row()
  .h_pt(bounds.h)
  .flex_shrink(0.0)
  .bg(self.theme.bg_surface)
  .children(
    actions.mapi((index, action) => {
      let (glyph, label, destination) = action
      let (destination_id, position) = destination.unwrap_or((group, tab_index))
      let label = if index < 2 {
        label
      } else {
        match destination {
          Some((id, _)) => "Move \{tab_label} to \{(self.group_label)(id)}"
          None => "Move \{tab_label} to \{label}"
        }
      }
      dock_button(
        glyph,
        label,
        (self.lift)(MoveTab(selected, destination_id, position)),
        self.theme,
        part_key(self.key, "move-\{index}", group),
        destination is None,
      ).w_pt(width)
    }),
  )
}

///|
fn[Msg] DockView::tab_skin(
  self : DockView[Msg],
  tab : String,
  control : @headless.ControlState,
  width : Float,
  height : Float,
  leading : Bool,
  trailing : Bool,
) -> @element.Element[Msg] {
  let dragging = self.state.drag is Some(drag) && drag.tab == tab
  let theme = self.theme
  let text_color = if control.selected {
    theme.text_primary
  } else {
    theme.text_muted
  }
  let label = @element.div()
    .align_items(Center)
    .justify_content(Center)
    .flex_grow(1.0)
    .overflow(Clip)
    .child(
      @element.text(control.label, size_pt=13.0, color=text_color, wrap=false).ax_hidden(),
    )
  let face = @element.div().col().flex_grow(1.0).overflow(Clip)
  if self.pill_tabs {
    if control.selected {
      ignore(label.bg(theme.bg_hover).radius(height / 2))
    }
    ignore(face.padding_xy(5, 3).child(label))
  } else {
    let bar = @element.div().h_pt(height.min(2.0)).flex_shrink(0.0).ax_hidden()
    ignore(
      face
      .child(label)
      .child(if control.selected { bar.bg(theme.accent) } else { bar }),
    )
  }
  let edge = fn(show : Bool) {
    let marker = @element.div()
      .w_pt(width.min(2.0) / 2.0)
      .flex_shrink(0.0)
      .ax_hidden()
    if show {
      marker.bg(theme.accent)
    } else {
      marker
    }
  }
  let skin = @element.div()
    .row()
    .w_pt(width)
    .h_pt(height)
    .flex_shrink(0.0)
    .overflow(Clip)
    .focus_outline(2.0, theme.focus_ring, offset_pt=0.0)
    .active_bg(theme.bg_active)
    .hover_bg(theme.bg_hover)
    .on_drag(ev => {
      let target = self.state.layout
        .root()
        .drop_at(self.bounds, ev.x_pt, ev.y_pt)
      (self.lift)(DragTab(tab, ev, target))
    })
    .children([edge(leading), face, edge(trailing)])
  if self.pill_tabs {
    ignore(skin.radius(height / 2))
  }
  if dragging {
    skin.bg(theme.bg_active)
  } else {
    skin
  }
}

///|
fn[Msg] DockView::tab_group(
  self : DockView[Msg],
  group : String,
  tabs : Array[String],
  active : String?,
  bounds : @nb.Rect,
) -> @element.Element[Msg] {
  let theme = self.theme
  let group_name = (self.group_label)(group)
  let (strip_rect, body_rect, actions_rect) = tab_rects(bounds)
  let height = strip_rect.h
  let width = tab_width(bounds.w, tabs.length())
  let drop_slot = match self.state.drag {
    Some({ target: Some(target), .. }) if target.group == group =>
      Some(target.slot)
    _ => None
  }
  let root = @element.div()
    .key(part_key(self.key, "group", group))
    .w_pt(bounds.w)
    .h_pt(bounds.h)
    .col()
    .overflow(Clip)
  let root = if drop_slot is Some(_) {
    root.bg(theme.bg_hover)
  } else {
    root.bg(theme.bg_surface)
  }
  guard active is Some(selected) else {
    return root
      .align_items(Center)
      .justify_content(Center)
      .child(
        @element.text(
          "\{group_name} · No tabs",
          size_pt=13.0,
          color=theme.text_muted,
        ),
      )
  }

  let by_key = Map([])
  let choices = tabs.mapi((i, tab) => {
    let key = part_key(self.key, "tab", tab)
    by_key.set(key, (i, tab))
    @headless.Choice::new(key, (self.tab_label)(tab), (self.lift)(Select(tab)))
  })
  let (strip, panel) = @headless.tab_parts(
    group_name,
    choices,
    part_key(self.key, "tab", selected),
    (self.content)(selected),
    part_key(self.key, "parts", group),
    control => {
      let (index, tab) = by_key[control.key]
      self.tab_skin(
        tab,
        control,
        width,
        height,
        drop_slot == Some(index),
        index == tabs.length() - 1 && drop_slot == Some(tabs.length()),
      )
    },
  )
  root.children([
    strip.row().h_pt(height).flex_shrink(0.0).overflow(Clip),
    panel
    .col()
    .w_pt(body_rect.w)
    .h_pt(body_rect.h)
    .flex_shrink(0.0)
    .overflow(Clip),
    self.toolbar(group, tabs, selected, actions_rect),
  ])
}

///|
fn[Msg] DockView::node(
  self : DockView[Msg],
  node : DockNode,
  bounds : @nb.Rect,
) -> @element.Element[Msg] {
  match node {
    Tabs(group, tabs, active) => self.tab_group(group, tabs, active, bounds)
    Split(id, axis, ratio, first, second) => {
      let (a, _, b) = split_rects(bounds, axis, ratio)
      split_view(
        axis,
        ratio,
        self.node(first, a),
        self.node(second, b),
        bounds,
        self.theme,
        part_key(self.key, "split", id),
        ratio => (self.lift)(Resize(id, ratio)),
        label="\{id} pane divider",
      )
    }
  }
}

///|
/// Render the dock inside an untransformed rectangle in window points.
pub fn[Msg] dock_view(
  state : DockState,
  lift : (DockEvent) -> Msg,
  bounds : @nb.Rect,
  theme : @base.Theme,
  key : UInt64,
  tab_label : (String) -> String,
  content : (String) -> @element.Element[Msg],
  group_label~ : (String) -> String = id => id,
  pill_tabs~ : Bool = false,
) -> @element.Element[Msg] {
  let bounds = bounds.sanitize()
  let tree = state.layout.root()
  let groups = []
  tree.collect_groups(groups)
  let view : DockView[Msg] = {
    state,
    lift,
    bounds,
    theme,
    key,
    tab_label,
    content,
    group_label,
    pill_tabs,
    groups,
  }
  @element.div()
  .key(key)
  .w_pt(bounds.w)
  .h_pt(bounds.h)
  .child(view.node(tree, bounds))
}
