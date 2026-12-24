// Draws SVG files for scripts/check_svg_suite.py: `svg_suite <list> <out>`. Line `i` of the list
// is a file. Its pixels go to `<out>/<i>.raw` as BGRA, and decoded pictures of it are read from
// `<out>/<i>.<k>`, which starts with the width and height. A library with
// `nb_host_text_outline` and font files may follow, for text.

///|
#borrow(path)
extern "C" fn suite_read(path : Bytes) -> Bytes = "suite_read"

///|
#borrow(path, data)
extern "C" fn suite_write(
  path : Bytes,
  data : FixedArray[Byte],
  n : Int32,
) -> Int32 = "suite_write"

///|
#borrow(library, fonts)
extern "C" fn suite_load(library : Bytes, fonts : Bytes) -> Int32 = "suite_load"

///|
#borrow(text, families, out)
extern "C" fn suite_outline(
  text : String,
  families : String,
  size : Double,
  weight : Int32,
  flags : Int32,
  out : FixedArray[Double],
) -> Int32 = "suite_outline"

///|
fn outline(q : @vector.FontQuery) -> FixedArray[Double] {
  let flags = (if q.italic { 1 } else { 0 }) |
    (if q.ligatures { 0 } else { 2 }) |
    (if q.rtl { 4 } else { 0 })
  let families = q.families.join("\n")
  @engine.read_outline(out => {
    suite_outline(q.text, families, q.size, q.weight, flags, out)
  })
}

///|
fn read(path : String) -> Bytes {
  suite_read(@utf8.encode(path + "\u{0}"))
}

///|
fn picture(b : Bytes) -> @vector.Bitmap? {
  if b.length() < 8 {
    return None
  }
  let size = (i : Int32) => b[i].to_int() | (b[i + 1].to_int() << 8)
  Some(
    @vector.Bitmap::from_bytes(
      size(0),
      size(4),
      FixedArray::makei(b.length() - 8, i => b[i + 8]),
    ),
  ) catch {
    _ => None
  }
}

///|
/// The size of the picture and what is reported as missing.
fn draw(
  i : Int32,
  path : String,
  out : String,
  glyphs : ((@vector.FontQuery) -> FixedArray[Double])?,
) -> String raise {
  let svg = @vector.parse_svg(@utf8.decode_lossy(read(path)), glyphs?)
  for k, p in svg.pictures {
    if picture(read("\{out}/\{i}.\{k}")) is Some(b) {
      p.set(b)
    }
  }
  let w = 300
  let h = (300.0 * svg.height / svg.width)
    .round()
    .to_int()
    .clamp(min=1, max=4000)
  let bitmap = @vector.Bitmap::new(w, h)
  svg.render(
    @vector.Canvas::new(bitmap),
    { x: 0, y: 0, w: w.to_double(), h: h.to_double(), },
    @nb.Color::rgb(0, 0, 0),
  )
  let path = @utf8.encode("\{out}/\{i}.raw\u{0}")
  if suite_write(path, bitmap.bytes, bitmap.bytes.length()) == 0 {
    fail("cannot write")
  }
  "\{w}\t\{h}\t\{svg.unsupported.join("|")}"
}

///|
fn main {
  guard @env.args() is [_, list, out, ..] else {
    println("usage: svg_suite <list> <out>")
    return
  }
  let glyphs = match @env.args() {
    [_, _, _, library, .. fonts] => {
      let mut loaded = false
      for font in fonts {
        loaded = suite_load(
            @utf8.encode(library + "\u{0}"),
            @utf8.encode(font + "\u{0}"),
          ) !=
          0
      }
      if loaded {
        Some(outline)
      } else {
        None
      }
    }
    _ => None
  }
  for i, path in @utf8.decode_lossy(read(list)).split("\n") {
    if path != "" {
      let line = draw(i, path.to_owned(), out, glyphs) catch {
        e => "0\t0\t\{e}"
      }
      println("\{i}\t\{line}")
    }
  }
}
