///|
/// The update dialog of one window. The app keeps the client and the skipped version.
struct Prompt {
  client : @updates.Client
  graph : @signal.Graph
  open : @signal.Signal[Bool]
  /// A check that nobody asked for and that has not found anything to show yet.
  quiet : @signal.Signal[Bool]
  /// The version the user pressed Install for. Its download goes on after a retry finds it again.
  wanted : @signal.Signal[String]
  /// The user chose to install at quit.
  scheduled : @signal.Signal[Bool]
  /// The last request to install was refused.
  refused : @signal.Signal[Bool]
  scope : @signal.Scope
  /// `install` has not answered yet.
  mut starting : Bool
}

///|
#derive(Eq)
priv enum Step {
  Checking
  Newest
  Offered
  Loading
  Finished
  Waiting
  Broken
}

///|
fn Step::key(self : Step) -> UInt64 {
  match self {
    Checking => 1UL
    Newest => 2UL
    Offered => 3UL
    Loading => 4UL
    Finished => 5UL
    Waiting => 6UL
    Broken => 7UL
  }
}

///|
fn Prompt::step(self : Prompt) -> Step {
  match self.client.state() {
    Nothing => Newest
    Checking => Checking
    Available(_) => Offered
    Downloading(_, _) => Loading
    Ready(_) => if self.scheduled.get() { Waiting } else { Finished }
    Failed(_) => Broken
  }
}

///|
/// Mount the dialog of `client` on a window with layers. It stays closed until `check`, or until
/// `check_quietly` finds a version that `skipped()` does not name.
///
/// `install` gets true to restart now and false to install at the normal end of the app, and
/// answers once whether that was started. A desktop app passes `client.installer(manager)`.
/// `notes` gives the release notes of a version in Markdown and may
/// read a signal that a request fills later. Without `on_skip` there is no button to skip.
///
/// Escape answers Later, and during a download Cancel. A press outside does nothing.
pub fn prompt(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  key : UInt64,
  client : @updates.Client,
  app~ : String,
  version~ : String,
  install~ : (Bool, (Bool) -> Unit) -> Unit,
  notes~ : (String) -> String = _ => "",
  on_link~ : (@markdown.Link) -> Unit = _ => (),
  skipped~ : () -> String = () => "",
  on_skip? : (String) -> Unit,
  motion? : @signal.WorkbenchExt,
) -> Prompt {
  let self : Prompt = {
    client,
    graph: sc.graph(),
    open: sc.signal(false),
    quiet: sc.signal(false),
    wanted: sc.signal(""),
    scheduled: sc.signal(false),
    refused: sc.signal(false),
    scope: sc,
    starting: false,
  }
  sc.effect(() => {
    let state = client.state()
    let quiet = self.quiet.get()
    self.graph.untrack(() => {
      if !(state is Ready(_)) {
        self.scheduled.set_if_changed(false) |> ignore
        self.refused.set_if_changed(false) |> ignore
      }
      match state {
        Checking | Downloading(_, _) => ()
        Available(offer) => {
          self.quiet.set_if_changed(false) |> ignore
          if quiet && skipped() != offer.version {
            self.open.set(true)
          }
          if self.wanted.peek() == offer.version {
            client.download()
          } else {
            self.wanted.set("")
          }
        }
        Failed(_) => self.quiet.set_if_changed(false) |> ignore
        Nothing | Ready(_) => {
          self.quiet.set_if_changed(false) |> ignore
          self.wanted.set("")
        }
      }
    })
  })
  // What the dialog shows last stays readable while it closes.
  let offer = sc.signal((None : @updates.Offer?))
  sc.effect(() => {
    if client.state() is (Available(o) | Ready(o)) {
      offer.set(Some(o))
    }
  })
  let found = () => offer.get().map_or("", o => o.version)
  let view : View = {
    ui,
    key,
    app,
    version,
    prompt: self,
    install,
    notes,
    on_link,
    on_skip,
    motion,
    offer: () => offer.get(),
    found,
  }
  let window = match ui.driver.root() {
    Some(root) => ui.driver.watch_node_size(root)
    None => () => (0.0, 0.0)
  }
  ui.live_dialog(
    sc,
    key,
    () => self.open.get(),
    () => {
      match self.step() {
        Checking => ui.update_word("Checking for updates")
        Newest => ui.update_word("{name} is up to date", name=app)
        Offered =>
          ui.update_word("{name} {value} is available", name=app, value=found())
        Loading => ui.update_word("Downloading version {name}", name=found())
        Finished | Waiting =>
          ui.update_word("Version {name} is ready to install", name=found())
        Broken => ui.update_word("The update failed")
      }
    },
    (s, panel) => view.body(s, panel),
    _ => view.leave(),
    // The panel measures its height at this width, so it has to be the one it gets.
    width=() => {
      let w = window().0
      let w = if w > 0.0 { w } else { ui.driver.viewport().0 }
      (w - 24.0).min(420.0)
    },
    dismiss_on_outside=false,
  )
  |> ignore
  self
}

///|
/// The user asked: open the dialog and say what comes of it. A check, a download or a release
/// ready to install is shown as it is. A version that was only offered is looked up again.
pub fn Prompt::check(self : Prompt) -> Unit {
  self.graph.batch(() => {
    self.quiet.set(false)
    if self.stale() {
      self.client.check()
    }
    self.open.set(true)
  })
}

///|
/// Nothing is under way or on the screen, so the answer of the server may have changed.
fn Prompt::stale(self : Prompt) -> Bool {
  match self.graph.untrack(() => self.client.state()) {
    Nothing | Failed(_) => true
    Available(_) => !self.open.peek()
    _ => false
  }
}

///|
/// The check at the start of an app. Only a new version that was not skipped opens the dialog.
/// No connection, no new version and a skipped one stay silent. Call `check` for an answer.
pub fn Prompt::check_quietly(self : Prompt) -> Unit {
  self.graph.batch(() => {
    guard !self.open.peek() && self.stale() else { return }
    self.client.check()
    self.quiet.set(true)
  })
}

///|
/// Whether the dialog is open. Tracked.
pub fn Prompt::is_open(self : Prompt) -> Bool {
  self.open.get()
}
