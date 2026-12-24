///|
fn pointer_lock(id : UInt32, take : Int32) -> Int32 = "host" "pointer_lock"

///|
/// Requires the pointerLock setup from nb_pointer_lock.mjs.
pub fn enable_pointer_lock(driver : @signal.SceneDriver) -> Unit {
  driver.set_pointer_lock_port((id, take) => {
    pointer_lock(id, take.to_int()) != 0
  })
}
