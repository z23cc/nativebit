///|
extern "C" fn nb_page_test_port() -> Int32 = "nb_page_test_port"

///|
extern "C" fn nb_page_probe(op : Int32) -> Int32 = "nb_page_probe"

///|
#borrow(text)
extern "C" fn nb_page_eval(text : String, count : Int32) = "nb_page_eval"

///|
fn eval_page(text : String) -> Unit {
  nb_page_eval(text, text.length())
}

///|
test "the address, the grant and the channel belong to the displayed WK document" {
  let port = nb_page_test_port()
  if port == 0 {
    println("Run scripts/test_web_page.py --mac for the HTTPS pair")
    return
  }
  let b = "https://127.0.0.1:" + port.to_string()
  let ctx = @macos_host.AppContext::new()
  defer ctx.destroy()
  let win = @macos_host.NativeWindow::new(ctx, b"Offscreen", 220, 165)
  defer win.destroy()
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let views = win.install_host_views(ctx, driver, session=231UL).unwrap()
  let root = driver.mount_root(1UL).unwrap()
  defer root.scope().dispose()
  let sc = root.scope().child()
  let asked : Array[(String, @signal.WebNavigation)] = []
  let page = @signal.WebPage::new(
    sc,
    win.web_port(sc),
    private_mode=true,
    messages=true,
    allow=(url, kind) => {
      asked.push((url, kind))
      if url == b + "/expired" {
        nb_page_probe(6) |> ignore
      }
      url.has_prefix(b + "/") &&
      !url.has_suffix("/denied") &&
      !url.has_suffix("/closed")
    },
  ).unwrap()
  let (_, id) = views.host_view(
    sc,
    root,
    2UL,
    page.factory(),
    label="Report",
    layout=@engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(140)),
  )
  assert_true(id is Some(_))
  let wait = fn(label : String, done : () -> Bool) raise {
    let deadline = @macos_host.host_now_ns() + 30000000000UL
    while !done() {
      if @macos_host.host_now_ns() >= deadline {
        fail(
          label + " " + @debug.to_string(page.state()) + @debug.to_string(asked),
        )
      }
      let batch = ctx.poll_dispatch(wait_ms=10)
      ctx.ack_barrier(batch.max_barrier_serial)
    }
  }
  let home = b + "/start"
  assert_true(page.load(home))
  wait("home", () => page.state().title == "Home" && !page.state().loading)
  assert_eq(nb_page_probe(5), 1)
  let next = fn(expected : String) raise {
    wait(expected, () => page.take_message() == Some(expected))
  }
  next("early")
  next("late")
  assert_eq(page.state().received, 2)
  assert_true(page.load(b + "/slow"))
  assert_eq(page.state().url, home)
  assert_eq(page.state().title, "Home")
  assert_true(page.state().pending == Some(b + "/slow"))
  page.stop()
  let echo = fn() raise {
    assert_true(page.send("hello"))
    next("echo:hello")
  }
  let ended = fn(error : @signal.WebError) raise {
    wait(@debug.to_string(error), () => {
      page.state().error == Some(error) && !page.state().loading
    })
    assert_true(page.state().pending is None)
    assert_eq(page.state().url, home)
    assert_eq(page.state().title, "Home")
    echo()
  }
  ended(Cancelled)
  for
    (path, reason) in [
      ("/reset", @signal.WebError::LoadFailed),
      ("/empty", NoContent),
      ("/attachment", Download),
      ("/more", Denied),
    ] {
    assert_true(page.load(b + path))
    ended(reason)
  }
  assert_true(asked.last() is Some((_, Redirect)))
  assert_true(page.load(b + "/interrupted"))
  let start = @macos_host.host_now_ns() + 120000000UL
  wait("start slow", () => @macos_host.host_now_ns() > start)
  eval_page("window.stop()")
  let retry = @macos_host.host_now_ns() + 180000000UL
  wait("retry", () => @macos_host.host_now_ns() > retry)
  assert_eq(page.state().pending, Some(b + "/interrupted"))
  eval_page("window.stop()")
  ended(Cancelled)
  let count = asked.length()
  eval_page("document.getElementById('link').click()")
  wait("link", () => asked.length() >= count + 3)
  ended(Denied)
  assert_true(asked[count] is (_, Link))
  assert_true(asked[count + 1] is (_, Redirect))
  assert_true(asked[count + 2] is (_, Redirect))
  eval_page("document.getElementById('new').click()")
  ended(Popup)
  eval_page("document.getElementById('save').click()")
  ended(Download)
  eval_page("location.href='/expired'")
  ended(TimedOut)
  eval_page("location.href='nbprobe-x:blocked'")
  ended(External)
  let before = asked.length()
  eval_page("document.getElementById('hash').click()")
  wait("hash", () => page.state().url == home + "#here")
  assert_true(page.load(home + "#there"))
  wait("fragment", () => page.state().url == home + "#there")
  eval_page("history.pushState(null,'','/spa')")
  wait("push", () => page.state().url == b + "/spa")
  eval_page("history.replaceState(null,'','/inside')")
  wait("replace", () => page.state().url == b + "/inside")
  assert_eq(asked.length(), before)
  assert_false(page.state().loading)
  echo()
  assert_true(page.load(b + "/slow"))
  let deadline = @macos_host.host_now_ns() + 120000000UL
  wait("provisional", () => @macos_host.host_now_ns() > deadline)
  eval_page("location.href='/denied'")
  wait("competing", () => {
    page.state().url == b + "/slow" && !page.state().loading
  })
  next("early")
  next("late")
  echo()
  assert_true(page.load(b + "/reload"))
  next("early")
  next("late")
  assert_true(page.reload())
  wait("reload", () => page.state().error is Some(Denied))
  assert_true(asked.last() is Some((_, Redirect)))
  assert_eq(page.state().url, b + "/reload")
  echo()
  assert_true(page.back())
  assert_eq(page.state().url, b + "/reload")
  wait("back", () => {
    page.state().url == b + "/slow" &&
    !page.state().loading &&
    page.state().title == "Home"
  })
  assert_true(asked.last() is Some((_, History)))
  echo()
  let bad = b + "/leak"
  let report =
    $|<style>@import url('\{bad}/import');p{background:url('\{bad}/style')}</style>
    $|<meta http-equiv=refresh content="0;url=\{bad}/meta">
    $|<form action="\{bad}/form"><button>Go</button></form>
    $|<img src="\{bad}/image"><p>水位 < 2.5 m，风速 <5 kn</p>
    $|<img src="data:image/svg+xml,%3Csvg%20xmlns='http://www.w3.org/2000/svg'%3E%3Cimage%20href='\{bad}/svg'/%3E%3C/svg%3E">
  assert_true(page.inline_html(report))
  wait("inline", () => page.state().url == "" && !page.state().loading)
  assert_false(page.send("offline"))
  let settle = @macos_host.host_now_ns() + 200000000UL
  wait("inline resources", () => @macos_host.host_now_ns() > settle)
  assert_true(page.load(home))
  next("early")
  next("late")
  assert_true(nb_page_probe(2) > 0)
  eval_page(
    "setInterval(()=>{location.href='/closed'},40);setInterval(()=>{location.href='nbprobe-x:after'},45);nativebit.postMessage('armed')",
  )
  next("armed")
  let closed = @macos_host.host_now_ns()
  page.close()
  wait("process exit", () => nb_page_probe(3) == 0)
  let ms = (@macos_host.host_now_ns() - closed) / 1000000UL
  println("WKWebView private process exited after \{ms} ms")
  assert_true(ms < 5000UL)
  assert_eq(nb_page_probe(1), 0)
  assert_false(page.send("after close"))
  let crash = root.scope().child()
  let second = @signal.WebPage::new(
    crash,
    win.web_port(crash),
    private_mode=true,
    messages=true,
    allow=(_, _) => true,
  ).unwrap()
  views.host_view(
    crash,
    root,
    3UL,
    second.factory(),
    label="Crash",
    layout=@engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(140)),
  )
  |> ignore
  assert_true(second.load(home))
  wait("new web process", () => second.state().received > 0)
  nb_page_probe(4) |> ignore
  wait("terminated", () => second.state().error is Some(ProcessEnded))
  assert_true(second.take_message() is None)
  assert_false(second.send("after process death"))
  driver.set_frame_ext(None) |> ignore
}

///|
/// A page that may send messages, driven without a visible window.
fn with_talking_page(
  f : (@signal.WebPage, String, (String, () -> Bool) -> Unit raise) -> Unit raise,
) -> Unit raise {
  let port = nb_page_test_port()
  if port == 0 {
    return
  }
  let b = "https://127.0.0.1:" + port.to_string()
  let ctx = @macos_host.AppContext::new()
  defer ctx.destroy()
  let win = @macos_host.NativeWindow::new(ctx, b"Offscreen", 220, 165)
  defer win.destroy()
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let views = win.install_host_views(ctx, driver, session=231UL).unwrap()
  let root = driver.mount_root(1UL).unwrap()
  defer root.scope().dispose()
  let sc = root.scope().child()
  let page = @signal.WebPage::new(
    sc,
    win.web_port(sc),
    private_mode=true,
    messages=true,
    allow=(_, _) => true,
  ).unwrap()
  views.host_view(
    sc,
    root,
    2UL,
    page.factory(),
    label="Talk",
    layout=@engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(140)),
  )
  |> ignore
  let wait = fn(label : String, done : () -> Bool) raise {
    let deadline = @macos_host.host_now_ns() + 10000000000UL
    while !done() {
      if @macos_host.host_now_ns() >= deadline {
        fail(label + " " + @debug.to_string(page.state()))
      }
      let batch = ctx.poll_dispatch(wait_ms=5)
      ctx.ack_barrier(batch.max_barrier_serial)
    }
  }
  assert_true(page.load(b + "/talk"))
  f(page, b, wait)
  driver.set_frame_ext(None) |> ignore
}

///|
test "page messages keep their order and content, and the page cannot reach their queue" {
  with_talking_page((page, b, wait) => {
    let got : Array[String] = []
    let take = fn(n : Int32) raise {
      got.clear()
      wait("message " + n.to_string(), () => {
        while page.take_message() is Some(s) {
          got.push(s)
        }
        got.length() >= n
      })
    }
    let head = Array::makei(20, i => "head \{i} \u{1f30d}")
    head.push("body")
    take(21)
    assert_eq(got, head)
    // Everything the page can replace in its own world, before a full burst.
    eval_page(
      (
        #|seen=[];const send=dispatchEvent.bind(window),log=x=>{seen[seen.length]=x};
        #|for(const [o,k] of [[Array.prototype,'push'],[Array.prototype,'shift'],[Promise.prototype,'then'],[Promise,'resolve']]){
        #|  const f=o[k];o[k]=function(...a){log(k);return f.apply(this,a)}}
        #|dispatchEvent=EventTarget.prototype.dispatchEvent=e=>{log(e.type+typeof e.detail);return send(e)};
        #|Promise=class{constructor(){log('Promise')}};
        #|for(let i=0;i<32;i++)nativebit.postMessage(i===7?'x'.repeat(16384):'burst '+i)
      ),
    )
    take(32)
    assert_eq(
      got,
      Array::makei(32, i => {
        if i == 7 {
          "x".repeat(16384)
        } else {
          "burst \{i}"
        }
      }),
    )
    assert_true(page.send("hi"))
    eval_page(
      "nativebit.postMessage(String(seen.length)+seen.every(x=>x==='nbmessagestring'))",
    )
    take(2)
    // The page saw its own 32 or 33 events and no call of the isolated script.
    got.sort()
    assert_true(got[0] is ("32true" | "33true"))
    assert_eq(got[1], "echo:hi")
    // Leave with messages on the way, and come back to the same document.
    eval_page(
      "addEventListener('pagehide',()=>{for(let i=0;i<40;i++)nativebit.postMessage('bye')});addEventListener('pageshow',()=>nativebit.postMessage('back'))",
    )
    assert_true(page.load(b + "/start"))
    wait("next page", () => page.state().title == "Home")
    assert_true(page.back())
    wait("back", () => page.state().title == "Talk" && !page.state().loading)
    // Its old messages stay behind, its new one arrives.
    take(1)
    assert_eq(got, ["back"])
    eval_page("nativebit.postMessage('kept '+window.kept)")
    wait("kept", () => page.take_message() == Some("kept true"))
    assert_true(page.send("again"))
    wait("echo", () => page.take_message() == Some("echo:again"))
  })
}

///|
test "a page that floods its channel neither grows the application nor dies" {
  with_talking_page((page, b, wait) => {
    wait("page", () => page.take_message() == Some("body"))
    nb_page_probe(8) |> ignore
    let pause = fn(ms : UInt64) raise {
      let end = @macos_host.host_now_ns() + ms * 1000000UL
      wait("pause", () => {
        while page.take_message() is Some(_) {

        }
        @macos_host.host_now_ns() > end
      })
    }
    for size in [16384, 1] {
      let before = nb_page_probe(7)
      let count = page.state().received
      eval_page(
        (
          $|{go=1;const s='x'.repeat(\{size}),c=new MessageChannel();
          $|c.port1.onmessage=()=>{for(let i=0;i<400;i++)nativebit.postMessage(s);if(go)c.port2.postMessage(0)};c.port2.postMessage(0)}
        ),
      )
      let mut peak = before
      for _ in 0..<20 {
        pause(100UL)
        let now = nb_page_probe(7)
        if now > peak {
          peak = now
        }
      }
      println(
        "\{size} characters: \{page.state().received - count} messages, \{peak - before} MB more",
      )
      assert_true(peak - before < 50)
      eval_page("go=0")
      pause(300UL)
      assert_true(page.send("calm"))
      wait("echo", () => page.take_message() == Some("echo:calm"))
    }
    assert_true(page.load(b + "/start"))
    wait("load", () => page.state().title == "Home" && !page.state().loading)
  })
}
