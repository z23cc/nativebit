///|
/// Studio's bounded tree is a consumer of the same streaming service as apps.
struct Service {
  scope : @signal.Scope
  close : () -> Unit
  pump : (@filetree.Tree) -> Bool
}

///|
pub fn Service::new(root : String) -> Service {
  let bus = @desktop.Desktop::new(f => f())
  let (drain, close) = bus.attach(0L)
  let files = @native.files(bus)
  let scope = @signal.Scope::root(@signal.Graph::new())
  let mut tree : @filetree.Tree? = None
  let mut watch_error = None
  let mut dirty = false
  let pump = (model : @filetree.Tree) => {
    guard !scope.is_disposed() else { return false }
    drain()
    let changed = dirty
    dirty = false
    guard model.next_scan() is Some(scan) else { return changed }
    tree = Some(model)
    let page = scope.child()
    files.list(
      page,
      root,
      fn(reply) {
        page.dispose()
        let listing : Result[@filetree.Listing, String] = match reply {
          Ok(p) =>
            Ok({
              entries: p.entries,
              truncated: p.next is Some(_),
              watch_error,
            })
          Err(_) => Err("Cannot list folder")
        }
        dirty = model.complete(scan, listing) || dirty
      },
      below=scan.path,
      count=@filetree.MAX_ENTRIES,
      max_bytes=262144,
    )
    |> ignore
    changed
  }
  files.watch(scope, root, fn(event) {
    if event is Err(_) {
      watch_error = Some("Watch unavailable")
    }
    if tree is Some(t) {
      t.refresh_subtree("")
    }
  })
  |> ignore
  { scope, close, pump, }
}

///|
pub fn Service::dispose(self : Service) -> Unit {
  self.scope.dispose()
  (self.close)()
}

///|
pub fn Service::active(self : Service) -> Bool {
  !self.scope.is_disposed()
}

///|
pub fn Service::pump(self : Service, tree : @filetree.Tree) -> Bool {
  (self.pump)(tree)
}
