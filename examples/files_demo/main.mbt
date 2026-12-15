///|
let initial_width = 820

///|
let initial_height = 640

///|
priv struct State {
  tree : @filetree.Tree
  root : String
  rows : Array[@filetree.Row]
  height : Double
  bucket : Int32
  notice : String
}

///|
priv enum Msg {
  Snapshot
  Resize(Double)
  Scroll(Int32)
  Pick(String)
  Toggle(String)
  MoveTo(Int32)
  Activate(Int32)
  Refresh
}

///|
fn State::with_rows(self : State) -> State {
  { ..self, rows: self.tree.rows(), }
}

///|
fn State::toggle(self : State, path : String) -> State {
  ignore(self.tree.select(path))
  if self.tree.toggle(path) {
    { ..self.with_rows(), notice: "", }
  } else {
    {
      ..self,
      notice: "Folder limit reached. Collapse another folder or choose a closer root.",
    }
  }
}

///|
fn update(state : State, msg : Msg) -> State {
  match msg {
    Snapshot => state.with_rows()
    Resize(height) => { ..state, height, }
    Scroll(bucket) => { ..state, bucket, }
    Pick(path) => {
      ignore(state.tree.select(path))
      { ..state, notice: "", }
    }
    Toggle(path) => state.toggle(path)
    MoveTo(index) =>
      match state.rows.get(index) {
        Some(row) => update(state, Pick(row.path))
        None => state
      }
    Activate(index) =>
      match state.rows.get(index) {
        Some(row) if row.kind == Directory && row.path != "" =>
          state.toggle(row.path)
        _ => state
      }
    Refresh => {
      for row in state.rows {
        if row.folder is Some(_) {
          ignore(state.tree.refresh(row.path))
        }
      }
      { ..state, notice: "", }
    }
  }
}

///|
fn run_browser(root : String, snapshot : Bool) -> Unit raise {
  let tree = @filetree.Tree::new()
  ignore(tree.select(""))
  let service = @files.Service::new(root)
  defer service.dispose()
  ignore(service.pump(tree))
  let state : State = {
    tree,
    root,
    rows: tree.rows(),
    height: initial_height.to_double(),
    bucket: 0,
    notice: "",
  }
  let source : @element.WindowSource[State, Msg] = @element.WindowSource::new(
    state => if service.pump(state.tree) { Message(Snapshot) } else { Waiting },
    active=() => service.active(),
  )
  let app : @element.App[State, Msg] = {
    update,
    view: state => view(state, snapshot),
    on_host: signal => {
      match signal {
        ViewportChanged(_, h, scale) if scale > 0.0 =>
          Some(Resize(h.to_double() / scale.to_double()))
        _ => None
      }
    },
  }
  @host.run(
    app,
    state,
    source~,
    toolbar=@host.Toolbar::new(
      [
        {
          label: "Refresh",
          symbol: "arrow.clockwise",
          action: _ => Some(Refresh),
        },
      ],
      dark=true,
    ),
    title="Files",
    width=initial_width,
    height=initial_height,
    nbax_v4=true,
  )
}

///|
fn main {
  let usage = "Usage: moon run --target native examples/files_demo -- [--nb-snapshot PATH [--nb-size WxH]] [--root DIRECTORY]"
  let args = @env.args()
  let snapshot = args.get(1) == Some("--nb-snapshot")
  // Leave snapshot argument validation to the host.
  let first_app_arg = if !snapshot {
    1
  } else if args.get(3) == Some("--nb-size") {
    5
  } else {
    3
  }
  let root = match args[first_app_arg.min(args.length()):] {
    [] => "."
    ["--help"] => {
      println(usage)
      return
    }
    ["--root", path] if path != "" => path
    _ => {
      println(usage)
      @env.exit(2)
      return
    }
  }
  run_browser(root, snapshot) catch {
    err => {
      println(@debug.to_string(err))
      @env.exit(1)
    }
  }
}
