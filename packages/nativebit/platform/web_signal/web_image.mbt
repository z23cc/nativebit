///|
fn prepare_image(
  url : String,
  alt : String,
  fit : String,
  policy : String,
  lazy_load : Bool,
  token : Int32,
  notify : FuncRef[(Int32, Int32, Int32) -> Unit],
) -> String = "host" "prepare_image"

///|
let images : Map[Int32, (Int32, Int32) -> Unit] = Map([])

///|
let next_image : Ref[Int32] = Ref(0)

///|
pub fn web_image_factory(
  sc : @signal.Scope,
  url : String,
  alt : String,
  fit : String,
  policy : String,
  lazy_load : Bool,
  notify : (Int32, Int32) -> Unit,
) -> @signal.HostViewFactory {
  next_image.val += 1
  let key = next_image.val
  images[key] = notify
  sc.on_cleanup(() => images.remove(key))
  let name = prepare_image(url, alt, fit, policy, lazy_load, key, fn(
    token,
    w,
    h,
  ) {
    if images.remove_and_get(token) is Some(done) {
      done(w, h)
    }
  })
  web_view_factory(sc, name)
}
