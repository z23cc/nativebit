///|
fn elapsed_ns(start : UInt64, end : UInt64) -> UInt64 {
  if end >= start {
    end - start
  } else {
    0UL
  }
}

///|
fn ms(ns : UInt64) -> Double {
  ns.to_double() / 1_000_000.0
}

///|
fn percentile_ms(sorted_ns : Array[UInt64], pct : Int32) -> Double {
  if sorted_ns.is_empty() {
    return -1.0
  }
  let rank = (sorted_ns.length() * pct + 99) / 100
  ms(sorted_ns[rank - 1])
}

///|
fn measure(
  workload : Workload,
  name : String,
  implementation : String,
  app : @macos_host.AppContext,
  target : @macos_host.OffscreenTarget,
  fixture : BenchFixture,
  last_packet : () -> FixedArray[Byte],
) -> Json raise {
  let warmup = workload.warmup()
  let frames = workload.frames()
  let (width, height) = workload.viewport()
  let interval = workload.interval()
  let mut now_ns = 1_000_000_000UL
  for i in 0..<warmup {
    ignore((fixture.step)(workload.input(i), now_ns))
    ignore(target.wait_timing())
    now_ns += interval
  }
  app.reset_shape_stats()
  app.reset_gpu_stats()

  let cpu = Array(capacity=frames)
  let wall = Array(capacity=frames)
  let gpu = Array(capacity=frames)
  let commit = Array(capacity=frames)
  let shape = Array(capacity=frames)
  let summaries = Array(capacity=frames)
  let packet_digests = Array(capacity=frames)
  let normalized_nbfp_digests = Array(capacity=frames)
  let editor = workload is (W3 | W5 | W6)
  let overlay_digests = Array(capacity=if editor { frames } else { 0 })
  let mut shape_prev = 0UL
  let mut cpu_total = 0UL
  for i in 0..<frames {
    let input = workload.input(warmup + i)
    let wall_start = @macos_host.host_now_ns()
    let cpu_start = @macos_host.host_thread_cpu_ns()
    let result = (fixture.step)(input, now_ns)
    let cpu_end = @macos_host.host_thread_cpu_ns()
    let wall_end = @macos_host.host_now_ns()

    let cpu_delta = elapsed_ns(cpu_start, cpu_end)
    cpu.push(cpu_delta)
    cpu_total += cpu_delta
    wall.push(elapsed_ns(wall_start, wall_end))
    let shape_now = app.shape_stats().shape_total_ns
    shape.push(elapsed_ns(shape_prev, shape_now))
    shape_prev = shape_now
    if target.wait_timing() is Some((gpu_ns, commit_ns)) &&
      gpu_ns > 0UL &&
      commit_ns > 0UL {
      gpu.push(gpu_ns)
      commit.push(commit_ns)
    }
    if result is Some(Accepted) {
      summaries.push(summarize_frame(fixture.scene, width~, height~))
      let packet = last_packet()
      packet_digests.push(packet_digest(packet))
      let (normalized, overlay) = packet_parity_digests(packet, editor~)
      normalized_nbfp_digests.push(normalized)
      if overlay is Some(digest) {
        overlay_digests.push(digest)
      }
    }
    now_ns += interval
  }
  cpu.sort()
  wall.sort()
  gpu.sort()
  commit.sort()
  shape.sort()
  let stats = app.shape_stats()
  let shape_cpu_pct = if cpu_total > 0UL {
    stats.shape_total_ns.to_double() * 100.0 / cpu_total.to_double()
  } else {
    0.0
  }
  let accepted = summaries.length()
  let expected_visible = match workload {
    W2 => (viewport_h.to_double() / list_row_h).to_int()
    W8 => grid_rows * grid_columns
    W3 => @workloads.W3AppendCount + 2
    W5 => 1
    W6 => (@workloads.W6ListHeight.to_double() / list_row_h).to_int() + 1
  }
  let visible = summaries.map(frame => frame.visible_texts)
  let ime = (fixture.ime)()
  let report : Json = {
    "workload": name,
    "impl": implementation,
    "valid": accepted == frames &&
    gpu.length() == frames &&
    visible.all(count => count == expected_visible),
    "frames": frames,
    "accepted": accepted,
    "cpu_p50_ms": percentile_ms(cpu, 50),
    "cpu_p95_ms": percentile_ms(cpu, 95),
    "cpu_p99_ms": percentile_ms(cpu, 99),
    "elapsed_p50_ms": percentile_ms(wall, 50),
    "elapsed_p95_ms": percentile_ms(wall, 95),
    "elapsed_p99_ms": percentile_ms(wall, 99),
    "gpu_p50_ms": percentile_ms(gpu, 50),
    "gpu_p95_ms": percentile_ms(gpu, 95),
    "commit_complete_p95_ms": percentile_ms(commit, 95),
    "shape_calls": stats.shape_calls.to_double(),
    "shape_cpu_total_ms": ms(stats.shape_total_ns),
    "shape_wall_total_ms": ms(app.shape_wall_ns()),
    "shape_cpu_p95_ms": percentile_ms(shape, 95),
    "shape_cpu_pct": shape_cpu_pct,
    "glyph_hits": stats.glyph_cache_hits.to_double(),
    "glyph_misses": stats.glyph_cache_misses.to_double(),
    "visible_text_counts": Json::array(
      visible.map(count => Json::number(count.to_double())),
    ),
    "node_counts": Json::array(
      summaries.map(frame => Json::number(frame.nodes.to_double())),
    ),
    "nbfp_digests": Json::array(
      packet_digests.map(digest => Json::string(digest)),
    ),
    "normalized_nbfp_digests": Json::array(
      normalized_nbfp_digests.map(Json::string),
    ),
    "text_digests": Json::array(
      summaries.map(frame => Json::string(frame.text_digest)),
    ),
  }
  if editor && report is Object(fields) {
    fields["overlay_digests"] = Json::array(overlay_digests.map(Json::string))
  }
  if ime is Some(stats) && report is Object(fields) {
    fields["discard_ime"] = Json::number(stats.discard.to_double())
    fields["marked_preserved"] = Json::boolean(stats.preserved)
    if stats.dispatches is Some(count) {
      fields["ime_l1a_l4_dispatches"] = Json::number(count.to_double())
      fields["ime_l1a_l4_dispatches_basis"] = Json::string(
        "W6 scroll only after setup; routed keys are tested by cmd-palette-ime",
      )
    }
  }
  report
}
