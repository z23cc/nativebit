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
/// Windows `@engine.IconPort` for `RawR8` alpha masks (DirectWrite atlas). SF Symbols resolve to
/// `None` (`NB_SHELLCAP_SF_SYMBOLS == 0`).
pub struct WinIconPort {
  priv app : AppContext
  priv win : NativeWindow?
  priv raw_specs : Map[UInt64, (Int32, Int32, Bytes)]
  priv epoch_buf : FixedArray[UInt32]
}

///|
pub fn WinIconPort::new(app : AppContext) -> WinIconPort {
  { app, win: None, raw_specs: Map([]), epoch_buf: FixedArray::make(1, 0U), }
}

///|
pub fn WinIconPort::for_window(
  app : AppContext,
  win : NativeWindow,
) -> WinIconPort {
  {
    app,
    win: Some(win),
    raw_specs: Map([]),
    epoch_buf: FixedArray::make(1, 0U),
  }
}

///|
fn WinIconPort::target_handle(self : WinIconPort) -> Int64 {
  if self.app.handle == 0L {
    return 0L
  }
  match self.win {
    Some(w) => w.resource_domain_handle()
    None => self.app.handle
  }
}

///|
pub fn WinIconPort::register_raw_r8(
  self : WinIconPort,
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
pub fn WinIconPort::bump_icon_epoch(self : WinIconPort) -> UInt32 {
  let h = self.target_handle()
  if h == 0L {
    0U
  } else {
    nb_host_app_bump_icon_epoch(h)
  }
}

///|
pub fn WinIconPort::icon_count(self : WinIconPort) -> Int32 {
  let h = self.target_handle()
  if h == 0L {
    0
  } else {
    nb_host_app_icon_count(h)
  }
}

///|
pub fn WinIconPort::shape_count(self : WinIconPort) -> Int32 {
  let h = self.target_handle()
  if h == 0L {
    0
  } else {
    nb_host_app_shape_count(h)
  }
}

///|
pub impl @engine.IconPort for WinIconPort with fn icon_epoch(self) {
  let h = self.target_handle()
  if h == 0L {
    0U
  } else {
    nb_host_app_icon_epoch(h)
  }
}

///|
pub impl @engine.IconPort for WinIconPort with fn resolve_icon(self, source) {
  let h = self.target_handle()
  if h == 0L {
    return None
  }
  self.epoch_buf[0] = 0U
  match source {
    // SF Symbols do not exist on Windows (NB_SHELLCAP_SF_SYMBOLS == 0): callers fall back.
    SfSymbol(_, _, _) => None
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
pub impl @engine.IconPort for WinIconPort with fn release_icon(
  self,
  icon_id,
  expected_epoch,
) {
  let h = self.target_handle()
  if h != 0L && icon_id != 0U {
    nb_host_release_icon(h, icon_id, expected_epoch)
  }
}
