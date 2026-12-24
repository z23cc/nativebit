///|
extern "C" fn apply(
  app : Int64,
  window : UInt32,
  op : Int32,
  n : Int32,
) -> Int32 = "nb_indicate"

///|
/// Bind in the services hook and close before releasing the app context.
pub fn indicators(app : Int64, window~ : UInt32 = 0U) -> @api.Indicators {
  @api.connect(app != 0L, app != 0L, (op, n, done) => {
    let code = apply(app, window, op, n)
    done(if code == 0 { Ok(Applied) } else { Err(Os(code)) })
  })
}
