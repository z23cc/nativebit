///|
extern "C" fn choose_font(app : Int64, slot : UInt32) = "nb_default_font"

///|
extern "C" fn missing_font(
  app : Int64,
  window : UInt32,
  shape : UInt32,
) -> Bool = "nb_missing_font"

///|
pub fn outlines(
  handle : () -> Int64,
  app_outline : (
    Int64,
    String,
    Int32,
    String,
    Int32,
    FixedArray[Double],
    Int32,
    Bool,
    FixedArray[Double],
    Int32,
  ) -> Int32,
) -> @signal.Outlines {
  (text, names, spans, rtl) => {
    let app = handle()
    if app == 0L {
      return []
    }
    @outline.read_outlines((out, cap) => {
      app_outline(
        app,
        text,
        text.length(),
        names,
        names.length(),
        spans,
        spans.length(),
        rtl,
        out,
        cap,
      )
    })
  }
}

///|
pub fn font_host(
  handle : () -> Int64,
  book : @engine.FontBook,
) -> @signal.FontHost {
  @signal.FontHost::new(
    book,
    choose=slot => {
      let app = handle()
      if app != 0L {
        choose_font(app, slot)
      }
    },
    missing=(win, id) => {
      let app = handle()
      app != 0L && missing_font(app, win, id)
    },
  )
}
