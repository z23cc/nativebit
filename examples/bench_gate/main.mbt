///|
fn run_bench(
  workload : Workload,
  name : String,
  implementation : String,
) -> Json raise {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let (width, height) = workload.viewport()
  let target = @macos_host.OffscreenTarget::new(
    app,
    (width * scale).to_int(),
    (height * scale).to_int(),
  )
  defer target.destroy()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let mut last_packet : FixedArray[Byte] = []
  let submit = (packet, sidecar) => {
    last_packet = packet
    target.submit_packet_ext(packet, sidecar)
  }
  let mut tsx_counts : TsxCounts? = None
  let fixture = match implementation {
    "elm" => elm_fixture(workload, shaper, icons, app.caps(), submit)
    "signal" => signal_fixture(workload, shaper, submit)
    "tsx" => {
      let (fixture, counts) = tsx_fixture(workload, name, shaper, submit)
      tsx_counts = Some(counts)
      fixture
    }
    _ => abort("benchmark implementation was not validated")
  }
  defer (fixture.dispose)()
  let report = measure(workload, name, implementation, app, target, fixture, () =>
    last_packet)
  if (tsx_counts, report) is (Some(counts), Object(fields)) {
    for key, value in tsx_report(counts, workload.frames()) {
      fields[key] = value
    }
  }
  report
}

///|
fn main {
  let args = @env.args()
  guard args is [_, "--workload", name, "--impl", implementation] else {
    println("Usage: bench_gate --workload W2|W8|W3|W5|W6 --impl elm|signal|tsx")
    @env.exit(2)
  }
  let workload = match name {
    "W2" => W2
    "W8" => W8
    "W3" => W3
    "W5" => W5
    "W6" => W6
    _ => {
      println("Unknown benchmark workload: \{name}")
      @env.exit(2)
    }
  }
  let report : Json = match implementation {
    "elm" | "signal" | "tsx" =>
      run_bench(workload, name, implementation) catch {
        error => {
          println("Benchmark failed: \{error}")
          @env.exit(1)
        }
      }
    _ => {
      println("Unknown benchmark implementation: \{implementation}")
      @env.exit(2)
    }
  }
  println("BENCH_JSON:\{report.stringify()}")
  @macos_host.host_flush_stdout()
}
