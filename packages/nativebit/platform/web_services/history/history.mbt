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
