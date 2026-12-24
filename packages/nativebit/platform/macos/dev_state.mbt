///|
/// Opens the development store named by the folder in NB_DEV_STATE.
pub fn arm_dev_state() -> Unit {
  match @env.get_env_var("NB_DEV_STATE") {
    Some(folder) if folder != "" => {
      let store = Some(@store_desktop.open(folder)) catch { _ => None }
      @signal_persist.provide_dev_state(store, report=s => println(s))
    }
    _ => ()
  }
}
