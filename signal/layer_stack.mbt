///|
/// The layer stack's hooks into the driver. Built only by `mount_layered_root`, so a
/// driver that never mounts a layered root links none of the layer code and every hook
/// site sees `None`.
priv struct LayerHooks {
  /// One settle stage: commit the controller, then (when `lifecycle`) consume exit
  /// completions and deferred anchor-lost work. Returns whether it ran anything that
  /// may need another settle round.
  settle_stage : (Bool) -> Bool
}
