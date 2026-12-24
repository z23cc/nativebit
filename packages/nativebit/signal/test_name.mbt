///|
/// Names a node for tests, in place of the key an app gave it. The name
/// belongs to the node: it is stored by packed id, the entry leaves with
/// the node's scope, and the map itself is only created on first use, so
/// an app that never names a node pays nothing for the table. It is not
/// an accessibility label and no host ever sees it.
pub fn SceneDriver::set_test_name(
  self : SceneDriver,
  node : NodeHandle,
  name : String,
) -> Bool {
  guard !self.graph.is_write_gate_closed() else { return false }
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let map = match self.test_names {
    Some(m) => m
    None => {
      let m : Map[UInt64, String] = Map([])
      self.test_names = Some(m)
      m
    }
  }
  let k = engine_pack(node.id())
  if !map.contains(k) {
    node.scope().on_cleanup(() => map.remove(k) |> ignore)
  }
  map[k] = name
  true
}

///|
/// The test name of the node with this packed id, if it was given one.
pub fn SceneDriver::test_name(self : SceneDriver, packed : UInt64) -> String? {
  match self.test_names {
    Some(m) => m.get(packed)
    None => None
  }
}
