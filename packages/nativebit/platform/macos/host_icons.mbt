///|
#borrow(name_utf8, out_size_pt2, out_epoch)
extern "C" fn nb_host_register_sf_symbol(
  domain_or_app_handle : Int64,
  name_utf8 : Bytes,
  name_len : Int32,
  point_size : Float,
  weight : Int32,
  out_size_pt2 : FixedArray[Float],
  out_epoch : FixedArray[UInt32],
) -> UInt32 = "nb_host_register_sf_symbol"

///|
#borrow(alpha_bytes, out_epoch)
extern "C" fn nb_host_register_r8_icon(
  domain_or_app_handle : Int64,
  width_px : Int32,
  height_px : Int32,
  alpha_bytes : Bytes,
  alpha_len : Int32,
  out_epoch : FixedArray[UInt32],
) -> UInt32 = "nb_host_register_r8_icon"

///|
extern "C" fn nb_host_release_icon(
  domain_or_app_handle : Int64,
  icon_id : UInt32,
  expected_epoch : UInt32,
) = "nb_host_release_icon"

///|
/// Native macOS `@engine.IconPort` supporting SF Symbols (RGBA8 alpha-extracted) and `RawR8` masks,
/// bound either to `app.mainDomain` or to an isolated window/panel `NbResourceDomain`.
pub struct MacosIconPort {
  priv app : AppContext
  priv win : NativeWindow?
  priv raw_specs : Map[UInt64, (Int32, Int32, Bytes)]
  priv size_buf : FixedArray[Float]
  priv epoch_buf : FixedArray[UInt32]
}

///|
pub fn MacosIconPort::new(app : AppContext) -> MacosIconPort {
  {
    app,
    win: None,
    raw_specs: Map([]),
    size_buf: FixedArray::make(2, 0.0),
    epoch_buf: FixedArray::make(1, 0U),
  }
}

///|
pub fn MacosIconPort::for_window(
  app : AppContext,
  win : NativeWindow,
) -> MacosIconPort {
  {
    app,
    win: Some(win),
    raw_specs: Map([]),
    size_buf: FixedArray::make(2, 0.0),
    epoch_buf: FixedArray::make(1, 0U),
  }
}

///|
fn MacosIconPort::target_handle(self : MacosIconPort) -> Int64 {
  if self.app.handle == 0L {
    return 0L
  }
  match self.win {
    Some(w) => w.resource_domain_handle()
    None => self.app.handle
  }
}

///|
pub fn MacosIconPort::register_raw_r8(
  self : MacosIconPort,
  key : UInt64,
  width_px : Int32,
  height_px : Int32,
  alpha : Bytes,
) -> Bool {
  if width_px <= 0 || height_px <= 0 {
    return false
  }
  if alpha.length().to_int64() != width_px.to_int64() * height_px.to_int64() {
    return false
  }
  self.raw_specs[key] = (width_px, height_px, alpha)
  true
}

///|
pub fn MacosIconPort::bump_icon_epoch(self : MacosIconPort) -> UInt32 {
  let h = self.target_handle()
  if h == 0L {
    0U
  } else {
    nb_host_app_bump_icon_epoch(h)
  }
}

///|
pub fn MacosIconPort::icon_count(self : MacosIconPort) -> Int32 {
  let h = self.target_handle()
  if h == 0L {
    0
  } else {
    nb_host_app_icon_count(h)
  }
}

///|
pub fn MacosIconPort::shape_count(self : MacosIconPort) -> Int32 {
  let h = self.target_handle()
  if h == 0L {
    0
  } else {
    nb_host_app_shape_count(h)
  }
}

///|
pub impl @engine.IconPort for MacosIconPort with fn icon_epoch(self) {
  let h = self.target_handle()
  if h == 0L {
    0U
  } else {
    nb_host_app_icon_epoch(h)
  }
}

///|
pub impl @engine.IconPort for MacosIconPort with fn resolve_icon(self, source) {
  let h = self.target_handle()
  if h == 0L {
    return None
  }
  self.epoch_buf[0] = 0U
  match source {
    SfSymbol(name, point_size_pt, weight) => {
      let utf8 = string_to_utf8_bytes(name)
      if utf8.length() <= 0 {
        return None
      }
      let iid = nb_host_register_sf_symbol(
        h,
        utf8,
        utf8.length(),
        point_size_pt,
        weight,
        self.size_buf,
        self.epoch_buf,
      )
      if iid == 0U {
        None
      } else {
        Some({
          icon_id: iid,
          icon_epoch: self.epoch_buf[0],
          width_pt: self.size_buf[0],
          height_pt: self.size_buf[1],
        })
      }
    }
    RawR8(key) =>
      match self.raw_specs.get(key) {
        Some((w_px, h_px, alpha)) => {
          let iid = nb_host_register_r8_icon(
            h,
            w_px,
            h_px,
            alpha,
            alpha.length(),
            self.epoch_buf,
          )
          if iid == 0U {
            None
          } else {
            Some({
              icon_id: iid,
              icon_epoch: self.epoch_buf[0],
              width_pt: Float::from_int(w_px),
              height_pt: Float::from_int(h_px),
            })
          }
        }
        None => None
      }
  }
}

///|
pub impl @engine.IconPort for MacosIconPort with fn release_icon(
  self,
  icon_id,
  expected_epoch,
) {
  let h = self.target_handle()
  if h != 0L && icon_id != 0U {
    nb_host_release_icon(h, icon_id, expected_epoch)
  }
}
