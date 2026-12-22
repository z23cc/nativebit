///|
/// Paths are private to the desktop adapter. The UI only sees a stable handle
/// and a display name for each successfully opened file.
#derive(Eq, Debug)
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
    width >= min_sidebar &&
    width <= max_sidebar &&
    font >= 12 &&
    font <= 18 {
    { ..next, dark, sidebar: width, font: font.to_double(), }
  } else {
    next
  }
}

///|
pub fn desktop_preferences(s : State) -> (Bool, Float, Int32) {
  (s.dark, s.sidebar, s.font.to_int())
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
