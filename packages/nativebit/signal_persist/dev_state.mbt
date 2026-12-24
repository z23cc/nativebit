///|
/// The store `nativebit dev` opened for this process (packaged: none).
let dev_store : Ref[@store.Store?] = Ref(None)

///|
/// How the too-large line is printed (desktop passes `println`).
let dev_report : Ref[(String) -> Unit] = Ref(_ => ())

///|
let dev_reported : Ref[Bool] = Ref(false)

///|
/// Hands the development store to this process's apps (entry, once).
pub fn provide_dev_state(
  store : @store.Store?,
  report? : (String) -> Unit,
) -> Unit {
  dev_store.val = store
  if report is Some(f) {
    dev_report.val = f
  }
}

///|
/// Keeps the app's state across restarts under `nativebit dev`: `load`
/// applies the saved text once, `save` is compared at most once every
/// 500 ms and written when changed, on a driver timer whose deadline
/// wakes an idle page or window per interval. Without a store nothing
/// is called and no deadline stays pending after the first tick. A
/// state the store refuses (too large is one cause) is not kept; one
/// printed line says so.
pub fn keep_dev_state(
  driver : @signal.SceneDriver,
  save : () -> String,
  load : (String) -> Unit,
) -> Unit {
  let loaded = Ref(false)
  let last = Ref("")
  let tick = () => {
    match dev_store.val {
      Some(store) => {
        if !loaded.val {
          loaded.val = true
          let saved = store.get("dev-state") catch { _ => None }
          if saved is Some(text) {
            last.val = text
            load(text)
          }
        }
        let text = save()
        if text != last.val {
          last.val = text
          store.set("dev-state", text) catch {
            _ =>
              if !dev_reported.val {
                dev_reported.val = true
                (dev_report.val)(
                  "nativebit dev: could not save the app state (it may be too large)",
                )
              }
          }
        }
      }
      None => ()
    }
  }
  let slot : Ref[@signal.Timer?] = Ref(None)
  let timer = driver.timer(driver.root_scope(), () => {
    tick()
    if slot.val is Some(t) && dev_store.val is Some(_) {
      t.start(500)
    }
  })
  slot.val = Some(timer)
  timer.start(0)
}
