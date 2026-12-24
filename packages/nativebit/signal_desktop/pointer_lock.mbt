///|
pub fn install_pointer_lock(
  driver : @signal.SceneDriver,
  id : UInt32,
  port : WindowPort,
) -> Unit {
  driver.set_pointer_lock_port((generation, take) => {
    let v = FixedArray::make(14, 0.0)
    v[0] = generation.to_double()
    v[1] = if take { 1.0 } else { 0.0 }
    port(id, 23, v, "")
  })
}
