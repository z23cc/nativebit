///|
#borrow(image, tip, title, rows)
extern "C" fn put(
  app : Int64,
  old : Int64,
  image : FixedArray[Byte],
  size : Int32,
  stride : Int32,
  mask : Bool,
  tip : String,
  n : Int32,
  title : String,
  len : Int32,
  rows : FixedArray[Byte],
  count : Int32,
) -> Int64 = "nb_tray_put"

///|
extern "C" fn drop_item(h : Int64) -> Unit = "nb_tray_drop"

///|
#borrow(out)
extern "C" fn take(h : Int64, out : FixedArray[Double]) -> Int32 = "nb_tray_take"

///|
pub extern "C" fn accessory(app : Int64) -> Bool = "nb_tray_accessory"

///|
pub fn attach(source : @api.Source, app : Int64) -> (() -> Unit, () -> Unit) {
  let mut h = 0L
  source.connect(
    (i, menu) => {
      let p = i.image
      let next = put(
        app,
        h,
        p.pixels,
        p.width_px,
        p.stride,
        i.template,
        i.tooltip,
        i.tooltip.length(),
        i.title,
        i.title.length(),
        menu,
        menu.length(),
      )
      if next == 0L {
        return false
      }
      h = next
      true
    },
    () => {
      drop_item(h)
      h = 0L
    },
  )
  let v = FixedArray::make(4, 0.0)
  let drain = () => {
    while h != 0L {
      let kind = take(h, v)
      if kind == 0 {
        break
      }
      if kind == 3 {
        source.send(Pick(v[0].to_uint()))
      } else {
        let r = @nb.Rect::new(
          Float::from_double(v[0]),
          Float::from_double(v[1]),
          Float::from_double(v[2]),
          Float::from_double(v[3]),
        )
        source.send(if kind == 1 { Click(r) } else { Secondary(r) })
      }
    }
  }
  (drain, () => source.close())
}
