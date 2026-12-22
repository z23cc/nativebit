///|
/// Phase 3 P3.6: Gate-driven instrumentation FFI (Opt-2 shaping & Opt-3 Metal GPU/present timing).
extern "C" fn nb_host_thread_cpu_ns() -> UInt64 = "nb_host_thread_cpu_ns"

///|
#borrow(out4)
extern "C" fn nb_host_domain_shape_stats(
  domain_or_app_handle : Int64,
  out4 : FixedArray[UInt64],
) -> Int32 = "nb_host_domain_shape_stats"

///|
extern "C" fn nb_host_domain_shape_wall_ns(
  domain_or_app_handle : Int64,
) -> UInt64 = "nb_host_domain_shape_wall_ns"

///|
extern "C" fn nb_host_domain_shape_stats_reset(domain_or_app_handle : Int64) = "nb_host_domain_shape_stats_reset"

///|
#borrow(out7)
extern "C" fn nb_host_domain_gpu_stats(
  domain_or_app_handle : Int64,
  out7 : FixedArray[UInt64],
) -> Int32 = "nb_host_domain_gpu_stats"

///|
extern "C" fn nb_host_domain_gpu_stats_reset(domain_or_app_handle : Int64) = "nb_host_domain_gpu_stats_reset"

///|
#borrow(out2)
extern "C" fn nb_host_offscreen_wait_timing(
  target_handle : Int64,
  out2 : FixedArray[UInt64],
) -> Int32 = "nb_host_offscreen_wait_timing"

///|
#borrow(out_ns, out_meta3)
extern "C" fn nb_host_window_present_timestamps(
  window_handle : Int64,
  out_ns : FixedArray[UInt64],
  cap : Int32,
  out_meta3 : FixedArray[UInt64],
) -> Int32 = "nb_host_window_present_timestamps"

///|
extern "C" fn nb_host_window_present_reset(window_handle : Int64) = "nb_host_window_present_reset"

///|
extern "C" fn nb_host_window_display_hz(window_handle : Int64) -> Int32 = "nb_host_window_display_hz"

///|
/// Exact thread CPU clock (`CLOCK_THREAD_CPUTIME_ID`) in nanoseconds.
pub fn host_thread_cpu_ns() -> UInt64 {
  nb_host_thread_cpu_ns()
}

///|
/// Per-window hardware presentation timeline captured strictly from `MTLDrawable.presentedTime > 0.0`.
#derive(Eq, Debug)
pub(all) struct WindowPresentTimeline {
  timestamps_ns : Array[UInt64]
  total_presented : UInt64
  skipped_count : UInt64
  first_present_ns : UInt64
}

///|
/// Domain-scoped text shaping & glyph-cache telemetry (`docs/phase3-spec.md` §4.2 Opt-2).
#derive(Eq, Debug)
pub(all) struct DomainShapeStats {
  shape_calls : UInt64
  shape_total_ns : UInt64
  glyph_cache_hits : UInt64
  glyph_cache_misses : UInt64
}

///|
/// Domain-scoped Metal GPU execution & `addPresentedHandler` telemetry (`docs/phase3-spec.md` §4.2 Opt-3 & §4.3 W0).
#derive(Eq, Debug)
pub(all) struct DomainGpuStats {
  sample_count : UInt64
  last_gpu_ns : UInt64
  total_gpu_ns : UInt64
  last_commit_complete_ns : UInt64
  total_commit_complete_ns : UInt64
  first_present_ns : UInt64
  present_count : UInt64
}

///|
fn read_domain_shape_stats(domain_or_app_handle : Int64) -> DomainShapeStats {
  if domain_or_app_handle == 0L {
    return {
      shape_calls: 0UL,
      shape_total_ns: 0UL,
      glyph_cache_hits: 0UL,
      glyph_cache_misses: 0UL,
    }
  }
  let out = FixedArray::make(4, 0UL)
  if nb_host_domain_shape_stats(domain_or_app_handle, out) == 0 {
    {
      shape_calls: 0UL,
      shape_total_ns: 0UL,
      glyph_cache_hits: 0UL,
      glyph_cache_misses: 0UL,
    }
  } else {
    {
      shape_calls: out[0],
      shape_total_ns: out[1],
      glyph_cache_hits: out[2],
      glyph_cache_misses: out[3],
    }
  }
}

///|
fn read_domain_gpu_stats(domain_or_app_handle : Int64) -> DomainGpuStats {
  if domain_or_app_handle == 0L {
    return {
      sample_count: 0UL,
      last_gpu_ns: 0UL,
      total_gpu_ns: 0UL,
      last_commit_complete_ns: 0UL,
      total_commit_complete_ns: 0UL,
      first_present_ns: 0UL,
      present_count: 0UL,
    }
  }
  let out = FixedArray::make(7, 0UL)
  if nb_host_domain_gpu_stats(domain_or_app_handle, out) == 0 {
    {
      sample_count: 0UL,
      last_gpu_ns: 0UL,
      total_gpu_ns: 0UL,
      last_commit_complete_ns: 0UL,
      total_commit_complete_ns: 0UL,
      first_present_ns: 0UL,
      present_count: 0UL,
    }
  } else {
    {
      sample_count: out[0],
      last_gpu_ns: out[1],
      total_gpu_ns: out[2],
      last_commit_complete_ns: out[3],
      total_commit_complete_ns: out[4],
      first_present_ns: out[5],
      present_count: out[6],
    }
  }
}

///|
pub fn AppContext::shape_stats(self : AppContext) -> DomainShapeStats {
  read_domain_shape_stats(self.handle)
}

///|
pub fn AppContext::shape_wall_ns(self : AppContext) -> UInt64 {
  if self.handle == 0L {
    0UL
  } else {
    nb_host_domain_shape_wall_ns(self.handle)
  }
}

///|
pub fn AppContext::reset_shape_stats(self : AppContext) -> Unit {
  if self.handle != 0L {
    nb_host_domain_shape_stats_reset(self.handle)
  }
}

///|
pub fn AppContext::gpu_stats(self : AppContext) -> DomainGpuStats {
  read_domain_gpu_stats(self.handle)
}

///|
pub fn AppContext::reset_gpu_stats(self : AppContext) -> Unit {
  if self.handle != 0L {
    nb_host_domain_gpu_stats_reset(self.handle)
  }
}

///|
pub fn NativeWindow::shape_stats(self : NativeWindow) -> DomainShapeStats {
  if self.handle == 0L {
    read_domain_shape_stats(0L)
  } else {
    read_domain_shape_stats(nb_host_window_resource_domain(self.handle))
  }
}

///|
pub fn NativeWindow::reset_shape_stats(self : NativeWindow) -> Unit {
  if self.handle != 0L {
    nb_host_domain_shape_stats_reset(
      nb_host_window_resource_domain(self.handle),
    )
  }
}

///|
pub fn NativeWindow::gpu_stats(self : NativeWindow) -> DomainGpuStats {
  if self.handle == 0L {
    read_domain_gpu_stats(0L)
  } else {
    read_domain_gpu_stats(nb_host_window_resource_domain(self.handle))
  }
}

///|
pub fn NativeWindow::reset_gpu_stats(self : NativeWindow) -> Unit {
  if self.handle != 0L {
    nb_host_domain_gpu_stats_reset(nb_host_window_resource_domain(self.handle))
  }
}

///|
pub fn NativeWindow::display_hz(self : NativeWindow) -> Int32 {
  if self.handle == 0L {
    0
  } else {
    nb_host_window_display_hz(self.handle)
  }
}

///|
pub fn NativeWindow::reset_present_timestamps(self : NativeWindow) -> Unit {
  if self.handle != 0L {
    nb_host_window_present_reset(self.handle)
  }
}

///|
pub fn NativeWindow::present_timestamps(
  self : NativeWindow,
) -> WindowPresentTimeline {
  if self.handle == 0L {
    return {
      timestamps_ns: [],
      total_presented: 0UL,
      skipped_count: 0UL,
      first_present_ns: 0UL,
    }
  }
  let buf = FixedArray::make(512, 0UL)
  let meta = FixedArray::make(3, 0UL)
  let n = nb_host_window_present_timestamps(self.handle, buf, 512, meta)
  let out : Array[UInt64] = []
  for i = 0; i < n; i = i + 1 {
    out.push(buf[i])
  }
  {
    timestamps_ns: out,
    total_presented: meta[0],
    skipped_count: meta[1],
    first_present_ns: meta[2],
  }
}

///|
extern "C" fn nb_host_flush_stdout() = "nb_host_flush_stdout"

///|
pub fn host_flush_stdout() -> Unit {
  nb_host_flush_stdout()
}

///|
/// Wait for the last submitted GPU command buffer on this offscreen target without CPU readback,
/// returning `Some((gpu_ns, commit_to_complete_ns))` when completed successfully.
pub fn OffscreenTarget::wait_timing(
  self : OffscreenTarget,
) -> (UInt64, UInt64)? {
  if self.handle == 0L {
    return None
  }
  let out = FixedArray::make(2, 0UL)
  if nb_host_offscreen_wait_timing(self.handle, out) == 1 {
    Some((out[0], out[1]))
  } else {
    None
  }
}
