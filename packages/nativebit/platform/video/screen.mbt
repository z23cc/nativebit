///|
extern "C" fn screen_watch(app : Int64, win : UInt32) -> Int64 = "nb_screen_watch"

///|
extern "C" fn screen_pick(
  c : Int64,
  side : Int32,
  rate : Int32,
  cursor : Int32,
) = "nb_screen_pick"

///|
extern "C" fn screen_read(c : Int64, i : Int32) -> Int32 = "nb_screen_read"

///|
extern "C" fn screen_attach(c : Int64, f : Int64) = "nb_screen_attach"

///|
extern "C" fn screen_stop(c : Int64) = "nb_screen_stop"

///|
extern "C" fn screen_close(c : Int64) = "nb_screen_close"

///|
pub fn native_screen() -> @signal.ScreenPort {
  {
    watch: (app, win) => {
      let c = screen_watch(app, win)
      guard c != 0L else { return None }
      let live = Ref(true)
      Some({
        pick: (side, rate, cursor) => {
          screen_pick(c, side, rate, if cursor { 1 } else { 0 })
        },
        changed: () => screen_read(c, -1) != 0,
        read: i => screen_read(c, i),
        source: (w, h) => {
          native_frames(w, h, f => if live.val { screen_attach(c, f) })
        },
        stop: () => screen_stop(c),
        close: () => {
          live.val = false
          screen_close(c)
        },
      })
    },
  }
}
