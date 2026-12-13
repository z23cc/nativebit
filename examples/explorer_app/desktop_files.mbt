///|
/// Paths are private to the desktop adapter. The UI only sees a stable handle
/// and a display name for each successfully opened file.
pub(all) enum DesktopRequest {
  Choose
  Reopen(UInt64)
  Forget
}

///|
priv struct Desktop {
  request : (Int32, DesktopRequest)?
  cleared : Int32
  recent : Array[(UInt64, String)]
  committed : Int32
}

///|
pub fn desktop_state(s : State, prefs : (Bool, Float, Int32)?) -> State {
  let next = {
    ..s,
    desktop: Some({ request: None, cleared: 0, recent: [], committed: 0, }),
  }
  if prefs is Some((dark, width, font)) &&
    width >= 164.0 &&
    width <= 360.0 &&
    font >= 12 &&
    font <= 18 {
    {
      ..next,
      dark,
      split: @base.SplitPaneModel::new(width),
      font: @base.SliderModel::new(font.to_double()),
    }
  } else {
    next
  }
}

///|
pub fn desktop_preferences(s : State) -> (Bool, Float, Int32) {
  (s.dark, s.split.size_pt, s.font.value.to_int())
}

///|
/// Return the next action after the adapter's cursor. A newer open can
/// supersede an earlier open, but it must never supersede a clear.
pub fn desktop_request(
  s : State,
  after~ : Int32 = 0,
) -> (Int32, DesktopRequest)? {
  guard s.desktop is Some(d) else { return None }
  if d.request is Some((serial, _)) &&
    serial > after &&
    (d.cleared <= after || serial < d.cleared) {
    return d.request
  }
  if d.cleared > after {
    Some((d.cleared, Forget))
  } else {
    None
  }
}

///|
pub fn request_files(request : DesktopRequest) -> Msg {
  RequestFiles(request)
}

///|
pub fn recent_files(s : State) -> Array[(UInt64, String)] {
  if s.desktop is Some(d) {
    d.recent.copy()
  } else {
    []
  }
}

///|
pub fn recent_names(entries : Array[(UInt64, String)]) -> Msg {
  RecentFiles(entries)
}

///|
pub fn committed_ticket(s : State) -> Int32 {
  if s.desktop is Some(d) {
    d.committed
  } else {
    0
  }
}

///|
pub fn local_begin(ticket : Int32, count : Int32) -> Msg {
  LocalBegin(ticket, count)
}

///|
pub fn local_failure(ticket : Int32, reason : String) -> Msg {
  LocalFailure(ticket, reason)
}

///|
fn recent_panel(
  s : State,
  theme : @base.Theme,
  width : Float,
) -> @element.Element[Msg] {
  let recent = recent_files(s)
  let items = [
    @base.row([
      label("This window", 15.0, theme.text_primary).w_pt(0.0).flex_grow(1.0),
      @base.button(
        "Clear recent",
        RequestFiles(Forget),
        theme,
        812UL,
        disabled=recent.is_empty(),
      ),
    ]).align_items(Center),
  ]
  if recent.is_empty() {
    items.push(
      label("Open or drop files to see them here.", 13.0, theme.text_muted),
    )
  }
  for i, (id, name) in recent {
    let text = (i + 1).to_string() + ".  " + short(name)
    items.push(
      @base.button(
        text,
        RequestFiles(Reopen(id)),
        theme,
        0x5245430000000000UL + id,
      ).w_pt(width),
    )
  }
  @base.column(items, gap=8.0).w_pt(width)
}
