///|
fn page_field(
  lo : Int32,
  hi : UInt32,
  name : String,
  purpose : String,
  keyboard : String,
) -> Unit = "host" "page_field"

///|
fn page_link(lo : Int32, hi : UInt32, url : String) -> Int32 = "host" "page_link"

///|
fn page_hover(lo : Int32, hi : UInt32, active : Bool) -> Unit = "host" "page_hover"

///|
/// Install once per driver and pass the port to the view.
pub fn page_input(driver : @signal.SceneDriver) -> @signal_page.Port {
  let watching : Map[Int32, UInt32] = Map([])
  @signal_page.Port::new(
    field=(node, name, token, keyboard) => {
      guard driver.owns_scope(node.scope()) else { return false }
      let id = node.id()
      page_field(id.idx, id.gen, name, token, keyboard)
      node.scope().on_cleanup(() => page_field(id.idx, id.gen, "", "", ""))
      true
    },
    link=(node, url) => {
      let sc = node.scope()
      guard driver.owns_scope(sc) else { return false }
      let id = node.id()
      if watching.get(id.idx) != Some(id.gen) {
        watching[id.idx] = id.gen
        let hover = driver.watch_hover(node)
        sc.effect(() => page_hover(id.idx, id.gen, hover()))
        sc.on_cleanup(() => {
          watching.remove(id.idx)
          page_hover(id.idx, id.gen, false)
          page_link(id.idx, id.gen, "") |> ignore
        })
      }
      page_link(id.idx, id.gen, url) != 0
    },
    read=read_paste,
  )
}

///|
fn page_paste(
  id : Int32,
  send : FuncRef[(Int32, Int32, String) -> Unit],
) -> Unit = "host" "page_paste"

///|
let paste_jobs : Map[Int32, (Int32, String) -> Unit] = Map([])

///|
let paste_serial : Ref[Int32] = Ref(0)

///|
/// Read only from a user action. Disposing the scope suppresses its result.
fn read_paste(
  scope : @signal.Scope,
  done : (@signal.ClipboardResult, String) -> Unit,
) -> Unit {
  guard !scope.is_disposed() else { return }
  let job = scope.child()
  paste_serial.val += 1
  let id = paste_serial.val
  paste_jobs[id] = (code, text) => {
    job.dispose()
    done(
      match code {
        0 | 1 => Done
        2 => Denied
        _ => Unavailable
      },
      text,
    )
  }
  job.on_cleanup(() => paste_jobs.remove(id))
  page_paste(id, fn(id, code, text) {
    if paste_jobs.get(id) is Some(send) {
      send(code, text)
    }
  })
}

///|
/// Export as nb_wb_touch_axes so the browser can decide before any pointer
/// event changes the value of a slider or the focus of an editor.
pub fn[A] SignalWebEntry::touch_axes(
  self : SignalWebEntry[A],
  x : Float,
  y : Float,
) -> Int32 {
  guard self.web is Some(web) else { return 0 }
  web.driver().touch_axes(x, y)
}
