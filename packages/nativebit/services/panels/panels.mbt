///|
pub type Wire = ((String, (Result[Int32, @services.Failure]) -> Unit) -> () -> Unit)?

///|
pub(all) enum Share {
  Text(String)
  Url(String)
  Files(Array[String])
}

///|
pub(all) enum Preview {
  Show(Array[String], Int32)
  Close
}

///|
pub(all) enum Style {
  Info
  Warning
  Error
}

///|
pub(all) struct Message {
  title : String
  text : String
  buttons : Array[String]
  primary : Int32
  cancel : Int32
  style : Style
}

///|
pub type Receipt = @links.Receipt

///|
pub fn decode(code : Int32) -> Result[Int32, @services.Failure] {
  match code {
    -1 => Err(Cancelled)
    -2 => Err(Absent(Unsupported))
    -3 => Err(Busy)
    -4 => Err(Blocked)
    -5 => Err(Invalid)
    n if n < 0 => Err(Os(n))
    n => Ok(n)
  }
}

///|
pub fn fake(reply : (String) -> Int32) -> Wire {
  Some((s, done) => {
    done(decode(reply(s)))
    () => ()
  })
}

///|
pub fn picker(port : Wire) -> (((@nb.Color?) -> Unit) -> Unit)? {
  guard port is Some(call) else { return None }
  Some(done => {
    call("", r => {
      done(
        r.to_option().map(n => @nb.Color::rgb(n >> 16, (n >> 8) & 255, n & 255)),
      )
    })
    |> ignore
  })
}

///|
fn[Q, R] checked(
  port : Wire,
  encode : (Q) -> String?,
  result : (Int32) -> R,
) -> @services.Op[Q, R] {
  guard port is Some(call) else { return @services.Op::absent() }
  {
    status: () => Available,
    call: (q, done) => {
      guard encode(q) is Some(s) && s.length() <= 131072 else {
        done(Err(Invalid))
        return () => ()
      }
      call(s, r => done(r.map(result)))
    },
  }
}

///|
fn files(paths : Array[String]) -> Bool {
  paths.length() > 0 &&
  paths.length() <= 64 &&
  paths.iter().all(@links.valid_target)
}

///|
pub fn share(port : Wire) -> @services.Op[(Share, @nb.Rect), Receipt] {
  checked(
    port,
    pair => {
      let r = pair.1.sanitize()
      let data = match pair.0 {
        Text(t) if @links.valid_target(t) => ["t", t]
        Url(u) if @links.Url::new(u).valid() => ["u", u]
        Files(ps) if files(ps) => ["f", ..ps]
        _ => return None
      }
      Some(["\{r.x}", "\{r.y}", "\{r.w}", "\{r.h}", ..data].join("\u0000"))
    },
    _ => Submitted,
  )
}

///|
pub fn preview(port : Wire) -> @services.Op[Preview, Receipt] {
  checked(
    port,
    q => {
      match q {
        Show(ps, i) if files(ps) && i >= 0 && i < ps.length() =>
          Some([i.to_string(), ..ps].join("\u0000"))
        Close => Some("")
        _ => None
      }
    },
    _ => Submitted,
  )
}

///|
pub fn message(port : Wire) -> @services.Op[Message, Int32] {
  checked(
    port,
    m => {
      let n = m.buttons.length()
      let required = [m.title, ..m.buttons]
      let valid = i => i >= 0 && i < n
      guard n <= 3 && valid(m.primary) && valid(m.cancel) else { return None }
      guard m.text.is_empty() || @links.valid_target(m.text) else {
        return None
      }
      guard required.iter().all(@links.valid_target) else { return None }
      let kind = match m.style {
        Info => "0"
        Warning => "1"
        Error => "2"
      }
      let prefix = [kind, m.primary.to_string(), m.cancel.to_string()]
      Some([..prefix, m.title, m.text, ..m.buttons].join("\u0000"))
    },
    i => i,
  )
}

///|
pub type Printer = @services.Op[@pdf.PreparedPdf, Receipt]

///|
pub fn fake_printer(reply : (@pdf.PreparedPdf) -> Int32) -> Printer {
  {
    status: () => Available,
    call: (doc, done) => {
      done(decode(reply(doc)).map(_ => Submitted))
      () => ()
    },
  }
}
