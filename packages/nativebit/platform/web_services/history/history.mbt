///|
fn read() -> String = "host" "history_read"

///|
fn write(path : String, replace : Bool) -> String = "host" "history_write"

///|
fn traverse(delta : Int32, parent : String) -> Unit = "host" "history_move"

///|
fn watch(f : FuncRef[(String) -> Unit]) -> Unit = "host" "history_watch"

///|
fn stop() -> Unit = "host" "history_stop"

///|
fn dirty(value : Bool) -> Unit = "host" "history_dirty"

///|
/// One app instance per document. No callback survives its root scope.
let receive : Ref[(String) -> Unit] = Ref(_ => ())

///|
pub fn history(scope : @signal.Scope, leave? : @api.Leave) -> @api.History {
  let h = @api.connect(scope, read(), write, traverse, publish => {
    receive.val = publish
    watch(fn(path) { (receive.val)(path) })
    () => {
      receive.val = _ => ()
      stop()
    }
  })
  if leave is Some(binding) {
    scope.effect(() => dirty((binding.dirty)()))
  }
  h
}

///|
fn mount_head(
  title : String,
  address : String,
  description : String,
  keywords : String,
  robots : String,
  language : String,
) -> Int32 = "host" "page_head"

///|
fn drop_head(id : Int32) -> Unit = "host" "page_drop"

///|
/// Bind to a route scope. The last live page wins for each non-empty
/// value. A cross-origin or invalid canonical URL rejects the whole change.
pub fn page_head(
  scope : @signal.Scope,
  title : String,
  canonical~ : String = "",
  description~ : String = "",
  keywords~ : String = "",
  robots~ : String = "",
  language~ : String = "",
) -> Bool {
  guard !scope.is_disposed() else { return false }
  let id = mount_head(title, canonical, description, keywords, robots, language)
  guard id != 0 else { return false }
  scope.on_cleanup(() => drop_head(id))
  true
}

///|
fn watch_update(callback : FuncRef[() -> Unit]) -> Bool = "host" "update_watch"

///|
fn stop_update() -> Unit = "host" "update_stop"

///|
let offer : Ref[(() -> Unit)?] = Ref(None)

///|
/// One listener per app. False if unsupported or already listening.
pub fn on_update(scope : @signal.Scope, waiting : () -> Unit) -> Bool {
  guard !scope.is_disposed() && offer.val is None else { return false }
  offer.val = Some(waiting)
  guard watch_update(fn() { if offer.val is Some(f) { f() } }) else {
    offer.val = None
    return false
  }
  scope.on_cleanup(() => {
    offer.val = None
    stop_update()
  })
  true
}

///|
/// Request activation of the offered version. Only this tab will reload.
pub fn take_update() -> Bool = "host" "update_take"
