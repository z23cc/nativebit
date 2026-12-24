///|
fn choose_font(slot : UInt32) -> Unit = "host" "font_default"

///|
fn font_bytes(data : String, len : Int32, at : Int32, total : Int32) -> Unit = "host" "font_bytes"

///|
fn font_stage(
  slot : UInt32,
  name : String,
  weight : Int32,
  high : Int32,
  italic : Bool,
  last : Bool,
  settings : String,
) -> Unit = "host" "font_stage"

///|
fn font_state(slot : UInt32) -> Int32 = "host" "font_state"

///|
fn font_publish() -> Unit = "host" "font_publish"

///|
fn font_clear() -> Unit = "host" "font_clear"

///|
priv struct WebLoad {
  slot : UInt32
  faces : Array[@engine.FontFace]
  finish : (Result[Unit, @engine.FontError]) -> Unit
  mut face : Int32
  mut offset : Int32
}

///|
struct WebFonts {
  host : @signal.FontHost
  step : () -> Unit
  clear : () -> Unit
}

///|
/// Pass as fonts=@web_signal.web_fonts to with_surfaces. The page supplies connectFonts.
pub fn web_fonts(shaper : @web.WebTextShaper) -> WebFonts {
  let staged : Array[WebLoad] = []
  let book = @engine.FontBook::new(
    prepare=(slot, faces, finish) => {
      staged.push({ slot, faces, finish, face: 0, offset: 0, })
      @web.wake_after(0)
    },
    publish=() => {
      font_publish()
      shaper.font_ready()
    },
  )
  let host = @signal.FontHost::new(book, choose=slot => {
    choose_font(slot)
    shaper.font_ready()
  })
  let step = () => {
    // Bound the wasm-gc string bridge cost even when the family contains several large faces.
    let mut budget = 262144
    for load in staged {
      while load.face < load.faces.length() && budget > 0 {
        let f = load.faces[load.face]
        let total = f.bytes.length()
        let end = (load.offset + budget).min(total)
        if end > load.offset {
          font_bytes(
            @web.pack_bytes_view_u16(f.bytes[load.offset:end]),
            end - load.offset,
            load.offset,
            total,
          )
          budget -= end - load.offset
          load.offset = end
        }
        if end == total {
          load.face += 1
          load.offset = 0
          let words = f.setting_words()
          font_stage(
            load.slot,
            f.installed.unwrap_or(""),
            f.weight,
            f.max_weight,
            f.italic,
            load.face == load.faces.length(),
            words.iter().to_array().map(w => w.to_string()).join(","),
          )
        }
      }
    }
    staged.retain(load => {
      if load.face < load.faces.length() {
        return true
      }
      match font_state(load.slot) {
        0 => return true
        1 => (load.finish)(Ok(()))
        -2 => (load.finish)(Err(Unavailable))
        _ => (load.finish)(Err(InvalidFont))
      }
      false
    })
    if staged.any(l => l.face < l.faces.length()) {
      @web.wake_after(0)
    }
  }
  { host, step, clear: font_clear, }
}

///|
fn query_fonts() -> Int32 = "host" "font_query"

///|
fn query_result(id : Int32, cancel : Bool) -> String = "host" "font_result"

///|
/// Call only under a user gesture. The browser may prompt for local fonts.
pub fn installed_families(
  ext : @signal.WorkbenchExt,
  sc : @signal.Scope,
  done : (@signal.FontNames) -> Unit,
) -> Unit {
  guard !sc.is_disposed() else { return }
  let id = query_fonts()
  let owner = sc.child()
  owner.on_cleanup(() => query_result(id, true) |> ignore)
  ext.attach(
    @signal.ExtPart::new(before_layout=_ => {
      let data = query_result(id, false)
      if data != "?" {
        owner.dispose()
        ext.driver().invoke_app(() => done(@signal.decode_font_names(data)))
      }
    }),
    owner~,
  )
}
