///|
#borrow(text)
extern "C" fn page_eval(text : String, len : Int32, op : Int32) -> Int32 = "page_eval"

///|
#borrow(text)
extern "C" fn page_rush(
  text : String,
  len : Int32,
  op : Int32,
  ms : Int32,
) -> Int32 = "page_rush"

///|
extern "C" fn page_count(kind : Int32) -> Int32 = "page_count"

///|
extern "C" fn page_private(count : Int32) -> Int32 = "page_private"

///|
extern "C" fn page_click() -> Int32 = "page_click"

///|
fn eval_page(text : String) -> Unit {
  page_eval(text, text.length(), 0) |> ignore
}

///|
extern "C" fn pixel() -> Int32 = "page_pixel"

///|
extern "C" fn page_holds() -> Int32 = "page_holds"

///|
extern "C" fn page_capture(scrolled : Int32) -> Int32 = "page_capture"

///|
extern "C" fn page_ax(start : Int32) -> Int32 = "page_ax"

///|
fn check() -> Unit raise {
  let args = @env.args()
  let base = args[1]
  let mode = args[2]
  let ctx = @win.AppContext::new_warp()
  defer ctx.destroy()
  let win = @win.NativeWindow::new(ctx, b"NativeBit WebPage", 420, 264)
  defer win.destroy()
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let views = win.install_host_views(ctx, d, session=45UL).unwrap()
  let root = d.mount_root(1UL).unwrap()
  defer root.scope().dispose()
  let sc = root.scope().child()
  let port = win.web_port(sc)
  assert_true(@signal.WebPage::new(sc, port, messages=true) is Err(Unsupported))
  let calls = Ref(0)
  let asked : Array[(String, @signal.WebNavigation)] = []
  let got : Array[@signal.WebDownload] = []
  let page = @signal.WebPage::new(
    sc,
    port,
    private_mode=mode != "file-again",
    scripts=mode != "still",
    swipe=mode == "swipe",
    // Random steps meet downloads too, with a handler and without one.
    on_download?=if mode.has_prefix("file-") {
      Some(d => got.push(d))
    } else if mode is ("6" | "13" | "25") {
      Some(d => d.cancel())
    } else {
      None
    },
    allow=(url, kind) => {
      println("ALLOW \{url} \{@debug.to_string(kind)}")
      calls.val += 1
      asked.push((url, kind))
      if mode == "timeout" || mode == "allow" || mode == "refuse" {
        if url.has_suffix("/worker") {
          guard pixel() == 0xe0e0e0 else {
            abort("worker not hidden during decision")
          }
        }
      }
      if mode == "timeout" && url.has_suffix("/worker") {
        let start = @win.host_now_ns()
        while @win.host_now_ns() - start < 10100000000UL {
          ()
        }
      }
      let yes = !url.contains("NO") &&
        !url.has_suffix("/deny") &&
        !(mode == "refuse" && url.has_suffix("/worker"))
      if !yes || (mode == "timeout" && url.has_suffix("/worker")) {
        page_eval("", 0, 5) |> ignore
      }
      yes
    },
  ).unwrap()
  // The picture has the page in a rounded box that scrolls, below a translucent menu.
  let guide = mode == "picture"
  let clip = if guide {
    let clip = @signal.NodeHandle::box(
      sc,
      d.scene(),
      3UL,
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(360)).with_h(Pt(206)),
        overflow: Clip,
        flex_shrink: 0,
      },
      paint={ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(24), },
    )
    clip.bind_control_flags(() => @engine.ctrl_clip_rounded)
    assert_true(root.append(clip))
    clip
  } else {
    root
  }
  let (_, id) = views.host_view(
    sc,
    clip,
    2UL,
    page.factory(),
    label="Guide",
    layout={
      ..@engine.LayoutStyle::default()
      .with_w(Pt(360))
      .with_h(Pt(if guide { 290 } else { 206 })),
      flex_shrink: 0,
    },
    radius=if guide { 0 } else { 24 },
  )
  if guide {
    let menu = @signal.NodeHandle::box(
      sc,
      d.scene(),
      4UL,
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(140)).with_h(Pt(84)),
        flex_shrink: 0,
        pad_l: 16,
        pad_t: 12,
        gap: 9,
      },
      paint={
        ..@engine.PaintStyle::default(),
        radius: @nb.Corners::all(10),
        bg: @nb.Color::rgba(16, 37, 58, 217),
      },
    )
    menu.bind_control_flags(() => @engine.ctrl_disabled)
    assert_true(root.append(menu))
    for i in 0..<2 {
      let line = @signal.NodeHandle::text(
        sc,
        d.scene(),
        5UL + i.to_uint64(),
        ["Copy link", "Print report"][i],
        style={
          ..@engine.TextStyle::default(),
          color: @nb.Color::rgb(255, 255, 255),
          font_size_pt: 14.0,
        },
      )
      assert_true(menu.append(line))
    }
    d.scene().set_node_zoom(menu.id(), 1.0, 206.0, -140.0) |> ignore
  }
  let (w, h, s) = win.metrics()
  let shaper = @win.WinTextShaper::for_window(ctx, win)
  let step = fn(ack : Bool) raise {
    let b = ctx.poll_dispatch(wait_ms=12)
    page_eval("", 0, 4) |> ignore
    if ack {
      ctx.ack_barrier(b.max_barrier_serial)
    }
    if !ack {
      d.scene().mark_dirty(@engine.dirty_paint)
    }
    if d.begin_frame_ext(
        Float::from_int(w) / s,
        Float::from_int(h) / s,
        s,
        @nb.Color::rgb(30, 48, 74),
        shaper,
      )
      is Staged(_) {
      let r = match d.staged_ext_packet() {
        Some({ base, sidecar: Some(extra), .. }) =>
          win.submit_packet_ext(base, extra)
        Some({ base, .. }) => win.submit_packet(base)
        None => win.submit_packet(d.staged_packet().unwrap())
      }
      d.on_submit_result_ext(r)
      assert_true(r is Accepted)
    }
  }
  let wait = fn(label : String, done : () -> Bool) raise {
    let start = @win.host_now_ns()
    while !done() {
      if label == "replace" && page.state().error is Some(_) {
        fail("cancelled request changed page state")
      }
      step(true)
      if @win.host_now_ns() - start > 30000000000UL ||
        views.state(id.unwrap()) is Some(Failed(_)) {
        let st = page.state()
        fail(
          "\{label} \{@debug.to_string(views.state(id.unwrap()))} \{st.url} \{st.title} \{@debug.to_string(st.pending)} \{@debug.to_string(st.error)}",
        )
      }
    }
    println("PASS \{label}")
    @win.host_flush_stdout()
  }
  win.show()
  let shown = fn(path : String, title : String, color : Int32) {
    let st = page.state()
    st.title == title &&
    st.url == base + path &&
    st.pending is None &&
    st.error is None &&
    pixel() == color
  }
  let html = "<style>html {background:#483c98}</style><h1>Inline</h1>"
  let other = args[3]
  let pump = fn(ms : Int32) raise {
    let end = @win.host_now_ns() + ms.to_uint64() * 1000000UL
    while @win.host_now_ns() < end {
      step(true)
    }
  }
  let truth = fn(label : String) raise {
    for _ in 0..<3 {
      page_eval("", 0, 1) |> ignore
      wait(label, () => page_eval("", 0, 2) != 0)
      let state = page.state()
      let actual = page_eval(state.url, state.url.length(), 3)
      if actual == 4 {
        continue
      }
      if actual == 1 {
        return
      }
      // Where requests overlap, one that ran on under the hidden page reports its own end.
      let overlap = mode == "commit" || mode[0] is ('0'..<='9')
      if (actual == 2 && state.error is Some(Denied)) ||
        (actual == 3 && state.error is Some(LoadFailed)) ||
        (actual == 2 && mode == "timeout" && state.error is Some(TimedOut)) ||
        ((actual == 2 || actual == 3) && overlap && state.error is Some(_)) {
        assert_eq(state.url, "")
        assert_eq(pixel(), 0xe0e0e0)
        return
      }
      fail("\{label} observation=\{actual} \{@debug.to_string(state)}")
    }
    fail("\{label} document changed during three reads")
  }
  let go = fn(address : String) raise {
    assert_true(page.load(address))
    wait(address, () => page.state().url == address && !page.state().loading)
    truth("address")
  }
  let publish_ax = fn() raise {
    let packet = d.encode_ax_publish_packet_v7(1U, baseline=true).unwrap()
    assert_true(win.publish_ax_packet(packet))
    d.ax_published()
  }
  if guide {
    // Come from another origin, so that the page's window belongs to a second renderer.
    go(other + "/first")
    go(base + "/guide")
    pump(300)
    let top = page_capture(0)
    publish_ax()
    d.scene().set_scroll_offset(clip.id(), 0, 72)
    pump(400)
    let moved = page_capture(1)
    assert_eq(page_ax(1), 0)
    wait("UIA", () => page_ax(0) != 0)
    assert_eq(top, 1)
    assert_eq(moved, 1)
    assert_eq(page_ax(0), 1)
    assert_eq(page_ax(4), 0)
    wait("UIA without the pair", () => page_ax(0) != 0)
    assert_eq(page_ax(0), 1)
  } else if mode == "close" || mode == "stop" || mode == "held" {
    // The request waits while the app does not answer. No byte may reach the server.
    go(base + "/second")
    eval_page("location='/\{mode}'")
    let start = @win.host_now_ns()
    while page_holds() == 0 && @win.host_now_ns() - start < 3000000000UL {
      step(false)
    }
    assert_eq(page_holds(), 1)
    if mode == "close" {
      sc.dispose()
    } else if mode == "stop" {
      page.stop()
    } else {
      // The deadline must hold in a window that shows no new frame.
      let finish = @win.host_now_ns() + 10500000000UL
      while @win.host_now_ns() < finish {
        ctx.poll_dispatch(wait_ms=12) |> ignore
      }
      assert_eq(page_holds(), 0)
    }
    pump(if mode == "close" { 2200 } else { 300 })
    assert_eq(page_holds(), 0)
    assert_eq(calls.val, 1)
    if mode != "close" {
      let state = page.state()
      assert_true(state.pending is None)
      assert_eq(state.url, base + "/second")
      assert_true(
        if mode == "stop" {
          state.error is Some(Cancelled)
        } else {
          state.error is Some(TimedOut)
        },
      )
      truth(mode)
    }
  } else if mode == "history" {
    go(other + "/first")
    go(base + "/second")
    assert_true(page.load(other + "/state/third?wait=850"))
    pump(130)
    assert_true(page.back())
    pump(1050)
    truth("back")
    assert_eq(page.state().url, other + "/first")
    assert_true(page.forward())
    wait("forward", () => page.state().url == base + "/second")
    truth("forward")
    assert_true(page.reload())
    pump(250)
    truth("reload")
    assert_true(page.load(other + "/state/stop?wait=400"))
    page.stop()
    pump(450)
    truth("stop")
    assert_true(page.state().error is Some(Cancelled))
    go(base + "/cached#x")
    go(base + "/next")
    go(base + "/cached")
  } else if mode == "inline" {
    // As in WebKit, an inline page covers the current entry and is no step of its own.
    let report = fn() raise {
      assert_true(page.inline_html(html))
      wait("inline", () => {
        page.state().url == "" &&
        !page.state().loading &&
        page.state().error is None &&
        pixel() == 0x483c98
      })
    }
    let walk = fn(label : String, back : Bool, path : String) raise {
      assert_true(if back { page.back() } else { page.forward() })
      wait(label, () => page.state().url == base + path && !page.state().loading)
      truth(label)
    }
    let ends = fn(label : String, back : Bool, forward : Bool) raise {
      wait(label, () => {
        page.state().can_back == back && page.state().can_forward == forward
      })
    }
    go(base + "/home")
    report()
    ends("nothing before the first page", false, false)
    go(base + "/ok")
    ends("ok", true, false)
    walk("over the inline page", true, "/home")
    ends("home", false, true)
    walk("forward over it", false, "/ok")
    report()
    ends("inline on ok", true, false)
    walk("from the inline page", true, "/home")
    walk("ok again", false, "/ok")
    // The empty document after a failure is no step either.
    assert_true(page.load(base + "/reset"))
    wait("reset", () => page.state().error is Some(LoadFailed))
    pump(350)
    go(base + "/next")
    let count = calls.val
    assert_true(page.back())
    wait("back over the empty page", () => {
      calls.val > count && !page.state().loading
    })
    println("EMPTY \{page.state().url} \{@debug.to_string(page.state().error)}")
    assert_false(page.state().error is Some(External))
    // Private pages that close at once leave no folder.
    let folders = page_private(0)
    assert_true(folders > 0)
    assert_eq(page_private(10), folders + 10)
    wait("private folders", () => page_private(0) == folders)
  } else if mode == "commit" {
    // A page of this site commits while the app's own request for another one has not started.
    for i in 0..<16 {
      go(other + "/first?\{i}")
      go(base + "/one?\{i}")
      let count = calls.val
      // Replacing leaves the other site right behind the new page.
      eval_page("location.replace('/two?\{i}')")
      wait("asked", () => calls.val > count)
      pump([4, 8][i / 8])
      let back = i % 4 == 3
      let target = other +
        ["/empty", "/reset", "/ok?\{i}", "/first?\{i}"][i % 4]
      if i % 8 < 4 {
        page_rush(target, target.length(), if back { 4 } else { 1 }, 120)
        |> ignore
      } else {
        page_rush(target, target.length(), 0, 120) |> ignore
        (if back { page.back() } else { page.load(target) }) |> ignore
      }
      pump(500)
      wait("idle", () => !page.state().loading)
      page_rush("", 0, 0, 0) |> ignore
      truth("commit \{i} \{target}")
      println(
        "GAP \{i} count=\{page_count(1)} wrong=\{page_count(0)} judged=\{page_count(2)} \{page.state().url} \{@debug.to_string(page.state().error)}",
      )
    }
    assert_true(page_count(1) >= 4)
    assert_true(page_count(2) >= 32)
    let target = base + "/empty"
    for i in 0..<4 {
      go(base + "/one?push\{i}")
      eval_page(
        "let n=0;setInterval(()=>history.pushState(0,'','/push'+n++),20)",
      )
      pump(100)
      page_rush(target, target.length(), 1, 120) |> ignore
      pump(400)
      println(
        "PUSH \{i} count=\{page_count(1)} wrong=\{page_count(0)} \{page.state().url} \{@debug.to_string(page.state().error)}",
      )
      page_rush("", 0, 0, 0) |> ignore
    }
    assert_true(page_count(1) >= 12)
    assert_eq(page_count(0), 0)
  } else if mode == "start" {
    // An app load that the page disturbs before it starts must still end.
    let stuck = []
    for i in 0..<12 {
      go(base + "/one?\{i}")
      let target = base + "/same?\{i}"
      let click = "{const a=document.createElement('a');a.href='\{target}';a.click()}"
      match i % 4 {
        0 => {
          eval_page(click)
          page.load(target) |> ignore
        }
        1 => {
          page.load(target) |> ignore
          eval_page(click)
        }
        2 => {
          eval_page(click)
          page_rush(target, target.length(), 1, 0) |> ignore
        }
        _ => {
          page_rush(target, target.length(), 1, 0) |> ignore
          eval_page(click)
        }
      }
      pump(1500)
      let st = page.state()
      println(
        "SAME \{i} \{st.url} loading=\{st.loading} \{@debug.to_string(st.error)} left=\{page_count(3)}",
      )
      if st.loading || page_count(3) != 0 || st.url != target {
        stuck.push(i)
      }
      page_rush("", 0, 0, 0) |> ignore
    }
    for i in 0..<6 {
      go(base + "/one?stop\{i}")
      eval_page(
        "setInterval(()=>{for(let i=0;i<\{[1, 200][i % 2]};i++)window.stop()},0)",
      )
      pump(60)
      let target = [base, other][i / 2 % 2] + "/state/c/stop\{i}?wait=300"
      page.load(target) |> ignore
      pump(3000)
      let st = page.state()
      println(
        "STOP \{i} \{st.url} loading=\{st.loading} \{@debug.to_string(st.error)} left=\{page_count(3)}",
      )
      if st.loading ||
        page_count(3) != 0 ||
        !(st.url == target || st.error is Some(_)) {
        stuck.push(100 + i)
      }
    }
    assert_eq(stuck, [])
  } else if mode == "body" {
    go(base + "/second")
    let next = other + "/state/body?wait=2100"
    assert_true(page.load(next))
    wait("committed before body", () => page.state().url == next)
    assert_true(page.back())
    wait("Back during body", () => page.state().url == base + "/second")
    pump(150)
    truth("Back after headers")
  } else if mode == "reset" {
    go(base + "/second")
    eval_page("location='/NO-reset'")
    wait("denied before reset", () => page.state().error is Some(Denied))
    assert_eq(page.state().url, base + "/second")
    truth("denied before reset")
    assert_true(page.load(base + "/reset"))
    wait("reset", () => page.state().error is Some(LoadFailed))
    pump(350)
    truth("failure survives blank")
    assert_eq(page.state().url, "")
    eval_page("location='" + base + "/NO-reset'")
    wait("new refusal supersedes failure", () => {
      page.state().error is Some(Denied)
    })
    truth("denial after reset")
    go(base + "/home")
    assert_true(page.state().error is None)
  } else if mode == "nothing" {
    // No content, a download and a dropped connection must not look the same to the app.
    let wrong = []
    for
      path in [
        "/empty", "/cleared", "/to-empty", "/attachment", "/file", "/reset", "/either",
      ] {
      for link in [false, true] {
        let start = base + "/one?\{path.length()}\{link}"
        go(start)
        let count = calls.val
        if path == "/either" {
          // A script of the page gets no content from the same address at the same time.
          eval_page("setInterval(()=>fetch('/either'),5)")
          pump(60)
        }
        if link {
          eval_page("location='\{path}'")
        } else {
          assert_true(page.load(base + path))
        }
        wait("\{path} \{link}", () => {
          calls.val > count &&
          !page.state().loading &&
          page.state().error is Some(_)
        })
        // The first reason counts. WebView2 names a download only later.
        let first = page.state().error
        pump(150)
        let state = page.state()
        println(
          "NOTHING \{path} link=\{link} \{@debug.to_string(first)} \{@debug.to_string(state.error)} \{state.url}",
        )
        if first != state.error {
          wrong.push("\{path} link=\{link} first")
        }
        let right = match path {
          "/attachment" | "/file" =>
            state.error is Some(Download) && state.url == start
          "/reset" | "/either" =>
            state.error is Some(LoadFailed) && state.url == ""
          _ => state.error is Some(NoContent) && state.url == start
        }
        if !right {
          wrong.push("\{path} link=\{link}")
        }
        truth(path)
      }
    }
    assert_eq(wrong, [])
    // The event of a download does not put its reason on the page that follows.
    for _ in 0..<5 {
      assert_true(page.load(base + "/attachment"))
      wait("download", () => page.state().error is Some(Download))
      go(base + "/ok")
      let end = @win.host_now_ns() + 300000000UL
      while @win.host_now_ns() < end {
        pump(5)
        assert_true(page.state().error is None)
      }
    }
    // A link that asks for a download has no navigation. Only the event tells.
    eval_page(
      "{const a=document.createElement('a');a.href='/file';a.download='f';document.body.append(a);a.click()}",
    )
    wait("download link", () => page.state().error is Some(Download))
    truth("download link")
  } else if mode == "forms" {
    for target in ["#", "", "/post-hop", "/post307"] {
      go(base + "/form" + target.length().to_string() + "#original")
      let count = calls.val
      eval_page(
        "let f=document.createElement('form');f.method='post';f.action='\{target}';let i=document.createElement('input');i.name='x';i.value='body';f.append(i);document.body.append(f);f.submit()",
      )
      let start = @win.host_now_ns()
      wait("POST " + target, () => calls.val > count && !page.state().loading)
      println(
        "FORM \{target} \{(@win.host_now_ns() - start) / 1000000UL} ms \{@debug.to_string(page.state().error)}",
      )
      pump(60)
      truth("POST " + target)
      if target == "/post-hop" {
        assert_eq(page.state().url, base + "/posted")
      } else {
        assert_eq(page.state().title, "POST")
      }
    }
  } else if mode == "frame" {
    go(base + "/frame")
    pump(400)
    assert_eq(page_click(), 1)
    pump(950)
    truth("frame")
    assert_eq(page.state().url, other + "/state/frame?wait=400")
  } else if mode == "same" {
    go(base + "/base")
    let pending = other + "/state/pending?wait=1500"
    assert_true(page.load(pending))
    let count = calls.val
    pump(520)
    assert_eq(page.state().url, base + "/base#one")
    assert_true(page.load(base + "/base#two"))
    pump(160)
    assert_eq(page.state().url, base + "/base#two")
    pump(360)
    assert_eq(page.state().url, base + "/changed")
    assert_eq(calls.val, count)
    truth("hash and push during load")
    wait("pending finishes", () => !page.state().loading)
    truth("after")
    go(base + "/slow")
    eval_page("location.hash='hash'")
    pump(160)
    truth("image fragment")
    eval_page("history.pushState({},'', '/pushed')")
    pump(160)
    truth("image push")
    eval_page(
      "let a=document.createElement('a');a.href='/twice';a.click();a.click()",
    )
    pump(600)
    truth("double click")
    assert_false(page.state().loading)
    assert_eq(page.state().url, base + "/twice")
  } else if mode[0] >= '0'.to_int().to_uint16() &&
    mode[0] <= '9'.to_int().to_uint16() {
    let mut number = 0
    for c in mode {
      number = number * 10 + c.to_int() - 48
    }
    let mut seed = number * 7919 + 13
    let rnd = (n : Int32) => {
      seed = (seed.to_int64() * 48271L % 2147483647L).to_int()
      seed % n
    }
    go(base + "/state/start")
    for step in 0..<6 {
      let actions = []
      for _ in 0..<(2 + rnd(3)) {
        let origin = if rnd(2) == 0 { base } else { other }
        let kind = if rnd(2) == 0 { "c" } else { "h" }
        let name = if rnd(5) == 0 { "NO\{step}" } else { "P\{step}\{rnd(100)}" }
        let wait = [0, 0, 80, 300][rnd(4)]
        let target = "\{origin}/state/\{kind}/\{name}?wait=\{wait}"
        let action = rnd(17)
        actions.push(action)
        match action {
          0 | 1 => page.load(target) |> ignore
          2 | 3 | 4 => eval_page("location.href='\{target}'")
          5 => eval_page("history.pushState(null,'','/state/PUSH\{rnd(1000)}')")
          6 => eval_page("location.hash='h\{rnd(1000)}'")
          7 => eval_page("history.back()")
          8 => page.back() |> ignore
          9 => page.forward() |> ignore
          10 => page.reload() |> ignore
          11 => page.stop()
          12 => eval_page("window.stop()")
          13 => eval_page("location.href='\{origin}/state-redirect'")
          14 =>
            eval_page(
              "location.href='" +
              [
                "/empty", "/attachment", "/reset", "nbprobe-x:blocked", "about:blank",
              ][rnd(5)] +
              "'",
            )
          15 => eval_page("location.replace('\{target}')")
          _ =>
            eval_page(
              "{const f=document.createElement('iframe');f.src='\{target}';document.body.append(f)}",
            )
        }
        pump([0, 3, 10, 40, 130, 350][rnd(6)])
      }
      let label = "seed \{number} step \{step} actions \{@debug.to_string(actions)}"
      pump(160)
      wait(label, () => !page.state().loading)
      pump(60)
      truth(label)
    }
  } else if mode == "pin" || mode == "wrong" {
    assert_true(page.load(base + "/setup"))
    wait("TLS", () => {
      page.state().error is Some(_) ||
      page.state().title == "controlled" ||
      page.state().title.has_prefix("error ")
    })
    if page.state().error is Some(LoadFailed) ||
      page.state().title.contains("SSL certificate error") {
      pump(350)
      truth("bad certificate")
      assert_true(page.state().error is Some(LoadFailed))
      println("TLS_REJECTED")
    } else {
      assert_eq(page.state().title, "controlled")
      println("TLS_CONTROLLED")
    }
  } else if mode.has_prefix("file-") || mode is ("evaluate" | "headers") {
    go(base + "/one")
    asked.clear()
    let folder = "\{page_file(6, "")}\\\{mode}"
    page_file(4, folder) |> ignore
    let f : Files = {
      page,
      base,
      folder,
      got,
      asked,
      wrong: [],
      pump,
      wait,
      truth,
      go,
      close: () => sc.dispose(),
    }
    if mode == "evaluate" {
      scripts(f)
    } else if mode == "headers" {
      headers(f, other)
    } else {
      files(f, mode)
    }
  } else if mode == "scripts" || mode == "still" {
    let on = mode == "scripts"
    let address = base + "/script?" + mode
    go(address)
    pump(300)
    assert_eq(page.state().title, if on { "Changed" } else { "Before" })
    // The setting holds after an inline page and after another document too.
    assert_true(page.inline_html(html))
    wait("inline", () => pixel() == 0x483c98)
    go(other + "/a")
    go(address)
    pump(300)
    assert_eq(page.state().title, if on { "Changed" } else { "Before" })
    assert_eq(page_count(4), if on { 0 } else { 1 })
    if !on {
      assert_true(page.evaluate("", _ => ()) is Err(Unsupported))
    }
  } else if mode == "swipe" {
    go(other + "/first")
    go(base + "/second")
    assert_eq(page_count(5), 1)
    let count = calls.val
    eval_page("history.back()")
    wait("back", () => {
      page.state().url == other + "/first" && !page.state().loading
    })
    truth("back")
    assert_eq(calls.val, count + 1)
    assert_true(asked.last() is Some((_, History)))
  } else if mode == "replace" {
    wait("ready", () => views.state(id.unwrap()) is Some(Ready))
    assert_eq(page_count(5), 0)
    assert_true(page.inline_html(html))
    assert_true(page.load(base + "/home"))
    wait("replace", () => shown("/home", "HOME", 0x125476))
    assert_true(page.load(base + "/a"))
    assert_true(page.load(base + "/ok"))
    wait("replace", () => shown("/ok", "OK", 0x966028))
    assert_eq(calls.val, 3)
    assert_true(page.load(base + "/home"))
    assert_false(page.load(base + "/deny"))
    wait("grant isolation", () => {
      page.state().url == base + "/home" && pixel() == 0x125476
    })
  } else if mode == "basic" {
    assert_true(page.inline_html(html))
    wait("inline committed", () => {
      page.state().url == "" &&
      page.state().pending is None &&
      page.state().error is None &&
      pixel() == 0x483c98
    })
    assert_true(page.load(base + "/home"))
    wait("home", () => shown("/home", "HOME", 0x125476))
    assert_true(page.load(base + "/jump"))
    wait("redirect denied", () => page.state().error is Some(Denied))
    assert_eq(page.state().url, base + "/home")
    assert_eq(page.state().title, "HOME")
    assert_eq(pixel(), 0x125476)
    assert_true(page.state().pending is None)
    assert_true(page.load(base + "/yes"))
    wait("redirect allowed", () => {
      page.state().url == base + "/ok" && page.state().title == "OK"
    })
    assert_true(page.back())
    wait("history", () => page.state().title == "HOME")
    assert_true(page.load(base + "/link"))
    wait("link", () => page.state().title == "OK")
  } else {
    assert_true(page.load(base + "/setup"))
    wait("controlled", () => shown("/setup", "controlled", 0x32745c))
    let start = @win.host_now_ns()
    while @win.host_now_ns() - start < 1800000000UL {
      step(false)
    }
    assert_eq(page.state().url, base + "/setup")
    assert_eq(pixel(), 0xe0e0e0)
    if mode == "unmount" {
      sc.dispose()
      let end = @win.host_now_ns() + 800000000UL
      while @win.host_now_ns() < end {
        step(true)
      }
      assert_eq(calls.val, 1)
    } else {
      if mode == "allow" {
        // The document has committed. Until the answer a screen reader must not find it either.
        publish_ax()
        assert_eq(page_ax(2), 0)
        while page_ax(0) == 0 {
          step(false)
        }
        assert_eq(calls.val, 1)
        assert_eq(page_ax(0), -1)
        wait("worker allowed", () => shown("/worker", "WORKER", 0x694481))
        assert_eq(page_ax(3), 0)
        wait("UIA after the answer", () => page_ax(0) != 0)
        assert_eq(page_ax(0), 1)
      } else {
        wait("worker refused", () => {
          (if mode == "timeout" {
            page.state().error is Some(TimedOut)
          } else {
            page.state().error is Some(Denied)
          }) &&
          page.state().url == "" &&
          pixel() == 0xe0e0e0
        })
      }
      assert_true(page.state().pending is None)
      assert_eq(calls.val, 2)
      truth("worker result")
    }
  }
  assert_eq(page_holds(), 0)
  println("WIN_WEB_PAGE_PASS \{mode}")
}

///|
fn main {
  check() catch {
    e => abort(e.to_string())
  }
}
