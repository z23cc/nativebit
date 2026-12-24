///|
/// First 17 values are standard Gamepad buttons, then LX, LY, RX, RY.
/// Then up to 64 signed one-based edges. Slot 85 optionally holds the pressed mask.
pub(all) struct Port {
  active : (Bool) -> Unit
  ready : () -> Bool
  poll : () -> Unit
  read : (Int32, FixedArray[Float]) -> (String, Int32)
  motors : (Int32, Float, Float) -> Bool
}

///|
pub(all) enum Event {
  Connected(Int32, String)
  Disconnected(Int32)
  Button(Int32, Int32, Bool)
  State(Int32, Array[Float], Array[Float])
}

///|
fn level(x : Float) -> Float {
  if x > 1 {
    1
  } else if x > 0 {
    x
  } else {
    0
  }
}

///|
pub fn Port::rumble(
  self : Port,
  slot : Int32,
  low : Float,
  high : Float,
) -> Bool {
  slot >= 0 && slot < 4 && (self.motors)(slot, level(low), level(high))
}

///|
/// Bind one port to the foreground window. Stick axes have a linear dead zone.
/// Navigation uses the application's normal forward/backward focus order.
pub fn listen(
  driver : @signal.SceneDriver,
  work : @signal_work.FrameWork,
  owner : @signal.Scope,
  port : Port,
  notify : (Event) -> Unit,
  navigation~ : Bool = false,
  dead_zone~ : Float = 0.15,
) -> Bool {
  let names = FixedArray::make(4, "")
  let buttons = FixedArray::make(68, false)
  let data : FixedArray[Float] = FixedArray::make(86, 0)
  let zone = level(dead_zone)
  let mut active = false
  let mut polling = false
  fn edge(slot : Int32, i : Int32, down : Bool) {
    let k = slot * 17 + i
    if !active || i < 0 || i >= 17 || buttons[k] == down {
      return
    }
    buttons[k] = down
    notify(Button(slot, i, down))
    if active && navigation && down {
      if i == 0 {
        driver.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
      } else if i >= 12 && i <= 15 {
        let mods = if i == 12 || i == 14 { @engine.mod_shift } else { 0U }
        driver.push_key(@signal.KeyInput::key(@engine.vk_tab, mods~)) |> ignore
      }
    }
  }
  guard work.on_frame(owner, () => active && (polling || (port.ready)()), () => {
    polling = false
    (port.poll)()
    for s in 0..<4 {
      if !active {
        break
      }
      data[85] = -1
      let (name, n) = (port.read)(s, data)
      if name != names[s] {
        if names[s] != "" {
          notify(Disconnected(s))
        }
        names[s] = name
        for i in 0..<17 {
          buttons[s * 17 + i] = false
        }
        if active && name != "" {
          notify(Connected(s, name))
        }
      }
      if name == "" || !active {
        continue
      }
      polling = true
      for i in 0..<n.clamp(min=0, max=64) {
        let e = data[21 + i].to_int()
        edge(s, e.abs() - 1, e > 0)
      }
      let values = Array::makei(17, i => level(data[i]))
      for i in 0..<17 {
        edge(
          s,
          i,
          if data[85] < 0 {
            values[i] >= 0.5
          } else {
            (data[85].to_int() & (1 << i)) != 0
          },
        )
      }
      let axes = Array::makei(4, i => {
        let v = data[17 + i]
        if v.abs() <= zone || zone == 1 {
          0.0F
        } else {
          let x = level((v.abs() - zone) / (1 - zone))
          if v < 0 {
            -x
          } else {
            x
          }
        }
      })
      if active {
        notify(State(s, values, axes))
      }
    }
  }) else {
    return false
  }
  owner.on_cleanup(() => {
    if active {
      active = false
      (port.active)(false)
    }
  })
  owner.effect(() => {
    let on = driver.window_active()
    if on != active {
      active = on
      polling = on
      (port.active)(on)
      if !on {
        for s in 0..<4 {
          if names[s] != "" && !owner.is_disposed() {
            notify(Disconnected(s))
          }
          names[s] = ""
        }
      }
    }
  })
  true
}
