///|
#borrow(data, secret)
extern "C" fn start(
  data : Bytes,
  n : Int32,
  secret : Bytes,
  m : Int32,
) -> Int64 = "nb_pdf_open"

///|
extern "C" fn request(doc : Int64, page : Int32, w : Int32, h : Int32) -> Int64 = "nb_pdf_request"

///|
extern "C" fn poll(h : Int64) -> Int32 = "nb_pdf_poll"

///|
#borrow(out)
extern "C" fn copy(h : Int64, out : Bytes) -> Unit = "nb_pdf_copy"

///|
#borrow(out)
extern "C" fn pixels(h : Int64, out : FixedArray[Byte]) -> Unit = "nb_pdf_copy"

///|
extern "C" fn drop(h : Int64) -> Unit = "nb_pdf_drop"

///|
priv struct Reader {
  data : Bytes
  mut at : Int32
}

///|
fn read(h : Int64, n : Int32) -> Reader {
  let data = Bytes::make(n, 0)
  copy(h, data)
  { data, at: 0, }
}

///|
fn Reader::int(self : Reader) -> Int32 {
  let i = self.at
  self.at += 4
  let b = self.data
  b[i].to_int() |
  (b[i + 1].to_int() << 8) |
  (b[i + 2].to_int() << 16) |
  (b[i + 3].to_int() << 24)
}

///|
fn Reader::pt(self : Reader) -> Float {
  Float::from_int(self.int()) / 100
}

///|
fn Reader::text(self : Reader) -> String {
  let n = self.int()
  let i = self.at
  self.at += n
  @utf8.decode_lossy(self.data[i:self.at])
}

///|
fn layer(r : Reader) -> @widgets.PdfLayer {
  let boxes = []
  let links = []
  r.at = 4
  while r.at < r.data.length() {
    let target = r.int()
    let rect = @nb.Rect::new(r.pt(), r.pt(), r.pt(), r.pt())
    let s = r.text()
    if target == 0 {
      let br = s.has_prefix("\n")
      boxes.push(
        @widgets.PositionedBox::new(
          if br {
            s[1:].to_owned()
          } else {
            s
          },
          rect,
          before=if br { "\n" } else { "" },
        ),
      )
    } else {
      let dest : @widgets.PdfTarget = if target < 0 {
        Url(s)
      } else {
        Page(target)
      }
      links.push((rect, dest))
    }
  }
  { boxes, links, }
}

///|
fn watch(
  driver : @signal.SceneDriver,
  sc : @signal.Scope,
  h : Int64,
  done : (Int32) -> Unit,
) -> Unit {
  sc.on_cleanup(() => drop(h))
  let timer_scope = sc.child()
  let mut retry = () => ()
  let run = () => {
    let n = poll(h)
    if n == 0 {
      retry()
    } else {
      timer_scope.dispose()
      done(n)
    }
  }
  let timer = driver.timer(timer_scope, run)
  retry = () => timer.start(12)
  run()
}

///|
/// The document lives until its loading scope is disposed. Rendering and
/// extraction are serial on its own worker. Disposal never waits for the parser.
pub fn desktop(driver : @signal.SceneDriver) -> @widgets.PdfPort {
  {
    open: (sc, bytes, password, done) => {
      let owner = sc.child()
      let secret = @utf8.encode(password)
      let doc = start(bytes, bytes.length(), secret, secret.length())
      watch(driver, owner, doc, n => {
        if n < 0 {
          owner.dispose()
          done(
            Err(
              match n {
                -1 => Password
                -3 => TooLarge
                -4 => Unavailable
                _ => Damaged
              },
            ),
          )
          return
        }
        let r = read(doc, n)
        let count = r.int()
        let flags = r.int()
        let sizes = Array::makei(count, _ => (r.pt(), r.pt()))
        let outline = []
        while r.at < n {
          let page = r.int()
          let level = r.int()
          outline.push((r.text(), page, level))
        }
        let page_layer = (
          scope : @signal.Scope,
          page,
          send : (@widgets.PdfLayer) -> Unit,
        ) => {
          let empty : @widgets.PdfLayer = { boxes: [], links: [], }
          guard !owner.is_disposed() else { return send(empty) }
          let work = scope.child()
          let h = request(doc, page, 0, 0)
          watch(driver, work, h, len => {
            let result = if len > 0 { layer(read(h, len)) } else { empty }
            work.dispose()
            send(result)
          })
        }
        let book = @widgets.PdfBook::new(
          sizes,
          (scope, page, w, height, send) => {
            guard !owner.is_disposed() else { return send(Err("PDF")) }
            let work = scope.child()
            let h = request(doc, page, w, height)
            watch(driver, work, h, len => {
              if len == w * height * 4 &&
                @engine.PixelBuffer::new(w, height) is Some(b) {
                pixels(h, b.pixels)
                work.dispose()
                send(Ok(b))
              } else {
                work.dispose()
                send(Err("PDF"))
              }
            })
          },
          layer?=if (flags & 4) != 0 { Some(page_layer) } else { None },
          text=(flags & 1) != 0,
          printable=(flags & 2) != 0,
          outline~,
        )
        if book is Err(_) {
          owner.dispose()
        }
        done(book)
      })
    },
  }
}
