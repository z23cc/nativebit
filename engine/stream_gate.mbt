///|
/// Dual-mode background stream gate (`docs/phase2-spec.md` §4).
/// Strictly zero generics and zero closures (R1/R2/R3): tracks per-stream integer watermarks
/// and counters while `element/Runtime` hosts typed payloads and deterministic ascending-id drain.
#derive(Eq, Debug)
pub(all) enum StreamMode {
  Replace
  Append
}

///|
#derive(Eq, Debug)
pub(all) struct StreamGateStats {
  dropped_stale : UInt64
  dropped_dup : UInt64
  dropped_canceled : UInt64
  gap_count : UInt64
}

///|
pub fn StreamGateStats::zero() -> StreamGateStats {
  {
    dropped_stale: 0UL,
    dropped_dup: 0UL,
    dropped_canceled: 0UL,
    gap_count: 0UL,
  }
}

///|
#derive(Eq, Debug)
pub(all) enum StreamAdmit {
  Accept(Bool, Bool) // (reset_epoch, missing_before)
  DropStale
  DropDup
  DropCanceled
}

///|
priv struct StreamEntry {
  mode : StreamMode
  mut has_active : Bool
  mut active_epoch : UInt64
  mut has_cancel : Bool
  mut cancel_through : UInt64
  mut has_replace : Bool
  mut last_replace_seq : UInt64
  mut has_append_seq : Bool
  mut last_append_seq : UInt64
  mut dropped_stale : UInt64
  mut dropped_dup : UInt64
  mut dropped_canceled : UInt64
  mut gap_count : UInt64
}

///|
pub struct StreamGate {
  priv entries : Map[UInt32, StreamEntry]
}

///|
pub fn StreamGate::new() -> StreamGate {
  { entries: Map([]), }
}

///|
/// Open (or reset if mode changed) a logical stream id with `Replace` or `Append` semantics.
pub fn StreamGate::open(
  self : StreamGate,
  stream_id : UInt32,
  mode : StreamMode,
) -> Unit {
  match self.entries.get(stream_id) {
    Some(e) if e.mode == mode => ()
    _ =>
      self.entries[stream_id] = {
        mode,
        has_active: false,
        active_epoch: 0UL,
        has_cancel: false,
        cancel_through: 0UL,
        has_replace: false,
        last_replace_seq: 0UL,
        has_append_seq: false,
        last_append_seq: 0UL,
        dropped_stale: 0UL,
        dropped_dup: 0UL,
        dropped_canceled: 0UL,
        gap_count: 0UL,
      }
  }
}

///|
pub fn StreamGate::close(self : StreamGate, stream_id : UInt32) -> Unit {
  self.entries.remove(stream_id)
}

///|
pub fn StreamGate::mode_of(
  self : StreamGate,
  stream_id : UInt32,
) -> StreamMode? {
  match self.entries.get(stream_id) {
    Some(e) => Some(e.mode)
    None => None
  }
}

///|
/// Cancel all items with `epoch <= cancel_epoch` on `stream_id`.
/// Monotonic: never shrinks an already-higher `cancel_through`.
pub fn StreamGate::cancel(
  self : StreamGate,
  stream_id : UInt32,
  cancel_epoch : UInt64,
) -> Unit {
  match self.entries.get(stream_id) {
    Some(e) =>
      if !e.has_cancel || cancel_epoch > e.cancel_through {
        e.has_cancel = true
        e.cancel_through = cancel_epoch
      }
    None => ()
  }
}

///|
/// Phase 1 (post-time) O(1) read-only pre-filter against committed watermarks.
/// NEVER mutates `active_epoch`, `last_replace_seq`, or `next_append_seq` so a subsequent
/// `cancel()` or higher `epoch` before `drain()` drops buffered entries cleanly.
pub fn StreamGate::pre_admit(
  self : StreamGate,
  stream_id : UInt32,
  epoch : UInt64,
  seq : UInt64,
) -> StreamAdmit {
  match self.entries.get(stream_id) {
    None => DropStale
    Some(e) => {
      if e.has_cancel && epoch <= e.cancel_through {
        e.dropped_canceled = e.dropped_canceled + 1UL
        return DropCanceled
      }
      if e.has_active && epoch < e.active_epoch {
        e.dropped_stale = e.dropped_stale + 1UL
        return DropStale
      }
      match e.mode {
        Replace =>
          if e.has_active &&
            epoch == e.active_epoch &&
            e.has_replace &&
            seq <= e.last_replace_seq {
            e.dropped_stale = e.dropped_stale + 1UL
            DropStale
          } else {
            Accept(false, false)
          }
        Append =>
          if e.has_active &&
            epoch == e.active_epoch &&
            e.has_append_seq &&
            seq <= e.last_append_seq {
            e.dropped_dup = e.dropped_dup + 1UL
            DropDup
          } else {
            Accept(false, false)
          }
      }
    }
  }
}

///|
/// Account for a buffered `Replace` payload superseded before drain (or rejected as older than pending).
pub fn StreamGate::record_replace_drop(
  self : StreamGate,
  stream_id : UInt32,
) -> Unit {
  match self.entries.get(stream_id) {
    Some(e) => e.dropped_stale = e.dropped_stale + 1UL
    None => ()
  }
}

///|
/// Account for buffered payloads purged immediately by `cancel()`.
pub fn StreamGate::record_canceled_drops(
  self : StreamGate,
  stream_id : UInt32,
  count : UInt64,
) -> Unit {
  match self.entries.get(stream_id) {
    Some(e) => e.dropped_canceled = e.dropped_canceled + count
    None => ()
  }
}

///|
/// Account for buffered older-epoch Append chunks discarded when a higher epoch supersedes them.
pub fn StreamGate::record_stale_drops(
  self : StreamGate,
  stream_id : UInt32,
  count : UInt64,
) -> Unit {
  match self.entries.get(stream_id) {
    Some(e) => e.dropped_stale = e.dropped_stale + count
    None => ()
  }
}

///|
/// Phase 2 (drain-time) authoritative admission and watermark commit.
/// Called in strict arrival order for `Append` (never sorted by `seq`) so duplicates and late
/// out-of-order chunks drop deterministically and gaps are explicitly signaled via `missing_before`.
pub fn StreamGate::admit_drain(
  self : StreamGate,
  stream_id : UInt32,
  epoch : UInt64,
  seq : UInt64,
) -> StreamAdmit {
  match self.entries.get(stream_id) {
    None => DropStale
    Some(e) => {
      if e.has_cancel && epoch <= e.cancel_through {
        e.dropped_canceled = e.dropped_canceled + 1UL
        return DropCanceled
      }
      if e.has_active && epoch < e.active_epoch {
        e.dropped_stale = e.dropped_stale + 1UL
        return DropStale
      }
      match e.mode {
        Replace => {
          if e.has_active &&
            epoch == e.active_epoch &&
            e.has_replace &&
            seq <= e.last_replace_seq {
            e.dropped_stale = e.dropped_stale + 1UL
            return DropStale
          }
          let reset = e.has_active && epoch > e.active_epoch
          e.active_epoch = epoch
          e.has_active = true
          e.last_replace_seq = seq
          e.has_replace = true
          Accept(reset, false)
        }
        Append =>
          if !e.has_active || epoch > e.active_epoch {
            let reset = e.has_active && epoch > e.active_epoch
            e.active_epoch = epoch
            e.has_active = true
            let missing = seq > 0UL
            if missing {
              e.gap_count = e.gap_count + 1UL
            }
            e.has_append_seq = true
            e.last_append_seq = seq
            Accept(reset, missing)
          } else if e.has_append_seq && seq <= e.last_append_seq {
            e.dropped_dup = e.dropped_dup + 1UL
            DropDup
          } else {
            let missing = if e.has_append_seq {
              seq - e.last_append_seq > 1UL
            } else {
              seq > 0UL
            }
            if missing {
              e.gap_count = e.gap_count + 1UL
            }
            e.has_append_seq = true
            e.last_append_seq = seq
            Accept(false, missing)
          }
      }
    }
  }
}

///|
pub fn StreamGate::stats(
  self : StreamGate,
  stream_id : UInt32,
) -> StreamGateStats? {
  match self.entries.get(stream_id) {
    Some(e) =>
      Some({
        dropped_stale: e.dropped_stale,
        dropped_dup: e.dropped_dup,
        dropped_canceled: e.dropped_canceled,
        gap_count: e.gap_count,
      })
    None => None
  }
}

///|
pub fn StreamGate::total_stats(self : StreamGate) -> StreamGateStats {
  let mut stale = 0UL
  let mut dup = 0UL
  let mut canceled = 0UL
  let mut gaps = 0UL
  for _id, e in self.entries {
    stale = stale + e.dropped_stale
    dup = dup + e.dropped_dup
    canceled = canceled + e.dropped_canceled
    gaps = gaps + e.gap_count
  }
  {
    dropped_stale: stale,
    dropped_dup: dup,
    dropped_canceled: canceled,
    gap_count: gaps,
  }
}

///|
/// Return all registered `stream_id`s in deterministic ascending order (never relies on Map order).
pub fn StreamGate::sorted_stream_ids(self : StreamGate) -> Array[UInt32] {
  let ids : Array[UInt32] = []
  for id, _e in self.entries {
    ids.push(id)
  }
  // Simple insertion sort (stream count is small and deterministic across all 4 targets)
  for i = 1; i < ids.length(); i = i + 1 {
    let key = ids[i]
    let mut j = i - 1
    while j >= 0 && ids[j] > key {
      ids[j + 1] = ids[j]
      j = j - 1
    }
    ids[j + 1] = key
  }
  ids
}
