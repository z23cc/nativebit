///|
fn camera_watch() -> Int32 = "host" "camera_watch"

///|
fn camera_open(
  c : Int32,
  id : String,
  w : Int32,
  h : Int32,
  rate : Int32,
  hide : Int32,
) = "host" "camera_open"

///|
fn camera_changed(c : Int32) -> Int32 = "host" "camera_changed"

///|
fn camera_read(c : Int32, i : Int32) -> Int32 = "host" "camera_read"

///|
fn camera_text(c : Int32, i : Int32) -> String = "host" "camera_text"

///|
fn camera_stop(c : Int32) = "host" "camera_stop"

///|
fn camera_close(c : Int32) = "host" "camera_close"

///|
fn camera_attach(c : Int32, f : Int32) = "host" "camera_attach"

///|
pub fn web_camera() -> @signal.CameraPort {
  {
    watch: (_, _) => {
      let c = camera_watch()
      guard c != 0 else { return None }
      let live = Ref(true)
      Some({
        open: (id, w, h, rate, hide) => {
          camera_open(c, id, w, h, rate, if hide { 1 } else { 0 })
        },
        changed: () => camera_changed(c) != 0,
        read: i => camera_read(c, i),
        text: i => camera_text(c, i),
        source: (w, h) => {
          web_frames(w, h, f => if live.val { camera_attach(c, f) })
        },
        stop: () => camera_stop(c),
        close: () => {
          live.val = false
          camera_close(c)
        },
      })
    },
  }
}

///|
fn screen_watch() -> Int32 = "host" "screen_watch"

///|
fn screen_pick(id : Int32, side : Int32, rate : Int32, cursor : Int32) = "host" "screen_pick"

///|
pub fn web_screen() -> @signal.ScreenPort {
  {
    watch: (_, _) => {
      let c = screen_watch()
      guard c != 0 else { return None }
      let live = Ref(true)
      Some({
        pick: (side, rate, cursor) => {
          screen_pick(c, side, rate, if cursor { 1 } else { 0 })
        },
        changed: () => camera_changed(c) != 0,
        read: i => camera_read(c, i),
        source: (w, h) => {
          web_frames(w, h, f => if live.val { camera_attach(c, f) })
        },
        stop: () => camera_stop(c),
        close: () => {
          live.val = false
          camera_close(c)
        },
      })
    },
  }
}
