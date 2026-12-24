///|
#borrow(text, lang)
extern "C" fn start(
  op : Int32,
  text : String,
  n : Int32,
  lang : String,
  m : Int32,
) -> Int64 = "nb_spell_start"

///|
#borrow(out)
extern "C" fn poll(h : Int64, out : Bytes) -> Int32 = "nb_spell_poll"

///|
extern "C" fn drop(h : Int64) -> Unit = "nb_spell_drop"

///|
/// Each side owns its own reference. Closing the field can release the
/// reader even while the system is still checking the paragraph.
pub fn desktop(driver : @signal.SceneDriver) -> @widgets.SpellPort {
  let ask = (
    sc : @signal.Scope,
    op,
    text : String,
    tag : String,
    done : (Bytes, Int32) -> Unit,
  ) => {
    let job = sc.child()
    let h = start(op, text, text.length(), tag, tag.length())
    let out = Bytes::make(4096, 0)
    job.on_cleanup(() => drop(h))
    let mut retry = () => ()
    let read = () => {
      let n = poll(h, out)
      if n < 0 {
        retry()
      } else {
        job.dispose()
        done(out, n)
      }
    }
    let timer = driver.timer(job, read)
    retry = () => timer.start(16)
    read()
  }
  {
    check: (sc, text, lang, done) => {
      ask(sc, 0, text, lang, (buf, n) => {
        let unit = (i : Int32) => buf[i].to_int() + (buf[i + 1].to_int() << 8)
        done(Array::makei(n / 4, i => (unit(4 * i), unit(4 * i + 2))))
      })
    },
    suggest: (sc, text, lang, done) => {
      ask(sc, 1, text, lang, (buf, n) => {
        let words = @utf16.decode_lossy(buf[:n], endianness=Little)
        let parts = words.split("\n").map(w => w.to_owned())
        done(if n == 0 { [] } else { parts.to_array() })
      })
    },
    learn: (text, lang) => {
      drop(start(2, text, text.length(), lang, lang.length()))
    },
  }
}
