///|
priv struct Icons {
  win : @native.NativeWindow
  raw : @native.WinIconPort
}

///|
#borrow(name, epoch)
extern "C" fn themed(
  app : Int64,
  name : Bytes,
  px : Float,
  epoch : FixedArray[UInt32],
) -> UInt32 = "nb_linux_icon"

///|
impl @engine.IconPort for Icons with fn icon_epoch(self) {
  @engine.IconPort::icon_epoch(self.raw)
}

///|
impl @engine.IconPort for Icons with fn release_icon(self, id, epoch) {
  @engine.IconPort::release_icon(self.raw, id, epoch)
}

///|
impl @engine.IconPort for Icons with fn resolve_icon(self, source) {
  guard source is SfSymbol(name, pt, _) else {
    return @engine.IconPort::resolve_icon(self.raw, source)
  }
  let epoch = FixedArray::make(1, 0U)
  let (_, _, scale) = self.win.metrics()
  let id = themed(
    self.win.resource_domain_handle(),
    @utf8.encode(name) + b"\x00",
    pt * scale,
    epoch,
  )
  guard id != 0U else { return None }
  Some({ icon_id: id, icon_epoch: epoch[0], width_pt: pt, height_pt: pt, })
}
