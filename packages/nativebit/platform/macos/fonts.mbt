///|
extern "C" fn choose_font(app : Int64, slot : UInt32) = "nb_default_font"

///|
extern "C" fn missing_font(
  app : Int64,
  window : UInt32,
  shape : UInt32,
) -> Bool = "nb_missing_font"

///|
#borrow(bytes, name, settings)
extern "C" fn stage_font(
  handle : Int64,
  slot : UInt32,
  bytes : Bytes,
  count : Int32,
  weight : Int32,
  high : Int32,
  italic : Bool,
  name : String,
  len : Int32,
  settings : FixedArray[UInt32],
  words : Int32,
) -> Int32 = "nb_mac_stage_font"

///|
extern "C" fn publish_fonts(handle : Int64) = "nb_mac_publish_fonts"

///|
#borrow(text, names, spans, out)
extern "C" fn app_outline(
  handle : Int64,
  text : String,
  len : Int32,
  names : String,
  length : Int32,
  spans : FixedArray[Double],
  count : Int32,
  rtl : Bool,
  out : FixedArray[Double],
  capacity : Int32,
) -> Int32 = "nb_app_outline"

///|
pub fn AppContext::outlines(self : AppContext) -> @signal.Outlines {
  (text, names, spans, rtl) => {
    if !self.is_alive() {
      return []
    }
    @outline.read_outlines((out, cap) => {
      app_outline(
        self.handle,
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
pub fn AppContext::fonts(self : AppContext) -> @signal.FontHost {
  if self.fonts is Some(f) {
    return f
  }
  let book = @engine.FontBook::new(
    prepare=(slot, faces, finish) => {
      if !self.is_alive() {
        return finish(Err(Unavailable))
      }
      for f in faces {
        let name = f.installed.unwrap_or("")
        let settings = f.setting_words()
        if stage_font(
            self.handle,
            slot,
            f.bytes,
            f.bytes.length(),
            f.weight,
            f.max_weight,
            f.italic,
            name,
            name.length(),
            settings,
            settings.length(),
          ) ==
          0 {
          return finish(
            Err(if name.is_empty() { InvalidFont } else { Unavailable }),
          )
        }
      }
      finish(Ok(()))
    },
    publish=() => publish_fonts(self.handle),
  )
  let host = @signal.FontHost::new(
    book,
    choose=slot => if self.is_alive() { choose_font(self.handle, slot) },
    missing=(win, id) => self.is_alive() && missing_font(self.handle, win, id),
  )
  self.fonts = Some(host)
  host
}
