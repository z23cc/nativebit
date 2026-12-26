///|
extern "C" fn page_seeds() -> Int32 = "nb_page_seeds"

///|
extern "C" fn page_seed() -> Int32 = "nb_page_seed"

///|
#borrow(out)
extern "C" fn page_location(out : FixedArray[UInt16], cap : Int32) -> Int32 = "nb_page_location"

///|
extern "C" fn page_trace_begin(
  script : Int32,
  turns : Int32,
  command : Int32,
  part : Int32,
) -> Unit = "nb_page_trace_begin"

///|
extern "C" fn page_trace_poll(start : UInt64) -> Unit = "nb_page_trace_poll"

///|
extern "C" fn page_trace_close(passed : Bool) -> Unit = "nb_page_trace_close"

///|
priv struct Judge {
  trace : Bool
  page : @signal.WebPage
  a : String
  b : String
  asked : Array[String]
  kinds : Array[@signal.WebNavigation]
  ctx : @macos_host.AppContext
}

///|
fn Judge::pump(j : Judge, ms : Int32) -> Unit raise {
  let end = @macos_host.host_now_ns() + ms.to_uint64() * 1000000UL
  while @macos_host.host_now_ns() < end {
    let start = if j.trace { @macos_host.host_now_ns() } else { 0UL }
    let batch = j.ctx.poll_dispatch(wait_ms=4)
    if j.trace {
      page_trace_poll(start)
    }
    j.ctx.ack_barrier(batch.max_barrier_serial)
  }
}

///|
fn Judge::until(j : Judge, label : String, ready : () -> Bool) -> Unit raise {
  let end = @macos_host.host_now_ns() + 10000000000UL
  while !ready() {
    if @macos_host.host_now_ns() > end {
      fail(
        label +
        " " +
        @debug.to_string(j.page.state()) +
        @debug.to_string(j.asked),
      )
    }
    j.pump(5)
  }
}

///|
fn Judge::truth(j : Judge, label : String) -> Unit raise {
  let buf : FixedArray[UInt16] = FixedArray::make(8192, 0)
  page_location(buf, 0) |> ignore
  j.until(label, () => page_location(buf, buf.length()) >= 0)
  let n = page_location(buf, buf.length())
  let text = StringBuilder()
  for i in 0..<n {
    text.write_char(buf[i].to_int().unsafe_to_char())
  }
  let screen = text.to_string()
  let state = j.page.state()
  if screen != state.url || (screen == "" && state.error is None) {
    fail("\{label} screen=\{screen} state=\{@debug.to_string(state)}")
  }
}

///|
fn Judge::go(j : Judge, address : String) -> Unit raise {
  assert_true(j.page.load(address))
  j.until(address, () => {
    j.page.state().url == address && !j.page.state().loading
  })
  j.truth(address)
}

///|
fn judge(
  body : (Judge) -> Unit raise,
  trace~ : Bool = false,
  messages~ : Bool = true,
  scripts~ : Bool = true,
  swipe~ : Bool = false,
  on_download? : (@signal.WebDownload) -> Unit,
) -> Unit raise {
  let port = nb_page_test_port()
  if port == 0 {
    return
  }
  let a = "https://127.0.0.1:\{port}"
  let b = "https://localhost:\{port}"
  let ctx = @macos_host.AppContext::new()
  defer ctx.destroy()
  let win = @macos_host.NativeWindow::new(ctx, b"Offscreen", 220, 165)
  defer win.destroy()
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let views = win.install_host_views(ctx, driver, session=231UL).unwrap()
  let root = driver.mount_root(1UL).unwrap()
  defer root.scope().dispose()
  let sc = root.scope().child()
  let asked = []
  let kinds = []
  let page = @signal.WebPage::new(
    sc,
    win.web_port(sc),
    private_mode=true,
    messages~,
    scripts~,
    swipe~,
    on_download?,
    allow=(url, kind) => {
      asked.push(url)
      kinds.push(kind)
      (url.has_prefix(a + "/") || url.has_prefix(b + "/")) &&
      !url.contains("NO")
    },
  ).unwrap()
  views.host_view(
    sc,
    root,
    2UL,
    page.factory(),
    label="Report",
    layout=@engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(140)),
  ).1.unwrap()
  |> ignore
  let false_before = nb_page_probe(9)
  let commits = nb_page_probe(10)
  let mut passed = false
  defer (if trace { page_trace_close(passed) })
  body({ page, a, b, asked, kinds, ctx, trace, })
  assert_true(nb_page_probe(10) > commits)
  assert_eq(nb_page_probe(9), false_before)
  passed = true
}

///|
/// The application is busy, and what WebKit has to say waits.
fn hold(ms : UInt64) -> Unit {
  let end = @macos_host.host_now_ns() + ms * 1000000UL
  while @macos_host.host_now_ns() < end {

  }
}

///|
/// Another page of the same site commits while the application is busy, and
/// the application's next request has not started when it hears of the commit.
/// If the commit comes too late for that, a new page tries with more room.
fn commit_next_to(
  request : (Judge) -> Bool raise,
  end : (Judge, String) -> Unit raise,
  path~ : String = "/state/evil",
  first~ : (Judge) -> Unit raise = j => {
    j.go(j.b + "/first")
    j.go(j.a + "/state/start")
  },
) -> Unit raise {
  for room in [150UL, 600, 2400] {
    let mut arranged = false
    judge(j => {
      first(j)
      let evil = "\{j.a}\{path}?hold=\{@macos_host.host_now_ns()}"
      eval_page("location.href='\{evil}'")
      j.until("held", () => nb_page_probe(12) == 1)
      assert_eq(nb_page_probe(13), 1)
      hold(room)
      let strays = nb_page_probe(11)
      assert_true(request(j))
      for _ in 0..<150 {
        // An application that checks where it is before it speaks.
        if path == "/state/evil" && j.page.state().url != evil {
          j.page.send("secret") |> ignore
        }
        j.pump(5)
        while j.page.take_message() is Some(s) {
          assert_true(s != "evil:secret")
        }
      }
      j.until("end", () => !j.page.state().loading)
      arranged = nb_page_probe(11) > strays
      if arranged {
        end(j, evil)
      }
    })
    if arranged || nb_page_test_port() == 0 {
      return
    }
    println("The commit took more than \{room} ms.")
  }
  fail("race not arranged")
}

///|
/// The page that committed is still there, and the application can use it.
fn Judge::stays(
  j : Judge,
  evil : String,
  error : @signal.WebError,
) -> Unit raise {
  j.truth("stays")
  assert_eq(j.page.state().url, evil)
  assert_eq(j.page.state().title, "Evil")
  assert_eq(j.page.state().error, Some(error))
  assert_true(j.page.send("open"))
  j.until("answer", () => j.page.take_message() == Some("evil:open"))
  // The script counts what the server heard. A closed page would not ask it.
  j.until("server", () => j.page.take_message() == Some("heard:open"))
}

///|
test "a commit next to load() keeps the page's own address" {
  commit_next_to(j => j.page.load(j.b + "/state/c/bank?wait=500"), (j, _) => {
    assert_eq(j.page.state().url, j.b + "/state/c/bank?wait=500")
  })
}

///|
test "a commit next to a load() without a page keeps the page's own address" {
  commit_next_to(j => j.page.load(j.b + "/empty"), (j, evil) => {
    j.stays(evil, NoContent)
  })
}

///|
test "a commit next to a load() that breaks keeps the page's own address" {
  commit_next_to(j => j.page.load(j.b + "/reset"), (j, evil) => {
    j.stays(evil, LoadFailed)
  })
}

///|
test "a commit next to back() keeps the page's own address" {
  commit_next_to(j => j.page.back(), (j, _) => {
    assert_eq(j.page.state().url, j.b + "/first")
  })
  // A command that goes nowhere does not end the wait for the other one.
  commit_next_to(j => j.page.back() && !j.page.forward(), (j, _) => {
    assert_eq(j.page.state().url, j.b + "/first")
  })
}

///|
test "a commit next to reload() keeps the permission it came with" {
  commit_next_to(j => j.page.reload(), (j, evil) => {
    j.truth("reload")
    assert_eq(j.kinds.last(), Some(Reload))
    assert_eq(j.page.state().url, evil)
    assert_true(j.page.state().error is None)
  })
}

///|
/// The page that commits renames itself in its first script, to an address
/// without permission. It is covered, and the application's request goes on. If
/// the commit comes before the request, the page keeps the permission it had.
test "a refused commit next to a request does not end the request" {
  let path = "/state/evil/rename"
  commit_next_to(path~, j => j.page.load(j.b + "/next"), (j, _) => {
    j.truth("load")
    assert_eq(j.page.state().url, j.b + "/next")
    assert_true(j.page.state().error is None)
  })
  commit_next_to(path~, j => j.page.back(), (j, _) => {
    j.truth("back")
    assert_eq(j.page.state().url, j.b + "/first")
    assert_true(j.page.state().error is None)
  })
  // The application is asked about its own reload, by that name, and says no.
  commit_next_to(path~, j => j.page.reload(), (j, _) => {
    j.pump(100)
    j.truth("reload")
    assert_eq(j.asked.last(), Some(j.a + "/NO-PUSH"))
    assert_eq(j.kinds.last(), Some(Reload))
    assert_true(["", j.a + "/NO-PUSH"].contains(j.page.state().url))
    assert_eq(j.page.state().error, Some(Denied))
  })
  // Nothing replaces the covered page, so the end of the request does.
  commit_next_to(path~, j => j.page.load(j.b + "/reset"), (j, _) => {
    j.pump(100)
    j.truth("reset")
    assert_true(["", j.a + "/NO-PUSH"].contains(j.page.state().url))
    assert_eq(j.page.state().error, Some(LoadFailed))
  })
}

///|
/// The commit takes the entry away that forward() goes to.
test "a commit next to forward() does not end it" {
  for path in ["/state/evil", "/state/evil/rename"] {
    let first = fn(j : Judge) -> Unit raise {
      j.go(j.a + "/first")
      j.go(j.b + "/next")
      assert_true(j.page.back())
      j.until("back", () => {
        j.page.state().url == j.a + "/first" && !j.page.state().loading
      })
    }
    commit_next_to(path~, first~, j => j.page.forward(), (j, _) => {
      j.truth("forward")
      assert_eq(j.page.state().url, j.b + "/next")
      assert_true(j.page.state().error is None)
    })
  }
}

///|
test "a load() that is stopped does not start later" {
  judge(j => {
    j.go(j.a + "/base")
    for i in 0..<40 {
      assert_true(j.page.load(j.b + "/state/stop?wait=1"))
      for _ in 0..<(1 + i % 4) {
        let batch = j.ctx.poll_dispatch(wait_ms=0)
        j.ctx.ack_barrier(batch.max_barrier_serial)
      }
      j.page.stop()
      j.pump(60)
      assert_eq(j.page.state().url, j.a + "/base")
      assert_false(j.page.state().loading)
    }
    j.truth("stopped")
  })
}

///|
/// Until the application's request starts, a link of the page is refused and
/// nobody is asked. After that the application is asked about it as a link, and
/// its no does not end the request.
test "a refused link does not end a request that has not started" {
  let link = "{const a=document.createElement('a');a.href='/NO';document.body.append(a);a.click()}"
  let download = "{const a=document.createElement('a');a.href='/file';a.download='f';document.body.append(a);a.click()}"
  for script_id, script in [link, download, "location.hash='z'"] {
    judge(trace=true, j => {
      for turns in 0..<3 {
        for command_id, command in ["load", "back", "reload"] {
          page_trace_begin(script_id, turns, command_id, 0)
          j.go(j.b + "/first")
          page_trace_begin(script_id, turns, command_id, 1)
          j.go(j.a + "/state/start")
          page_trace_begin(script_id, turns, command_id, 2)
          let asked = j.asked.length()
          let (sent, end) = match command {
            "load" => (j.page.load(j.b + "/next"), j.b + "/next")
            "back" => (j.page.back(), j.b + "/first")
            _ => (j.page.reload(), j.a + "/state/start")
          }
          assert_true(sent)
          for _ in 0..<turns {
            let batch = j.ctx.poll_dispatch(wait_ms=0)
            j.ctx.ack_barrier(batch.max_barrier_serial)
          }
          eval_page(script)
          let start = @macos_host.host_now_ns()
          j.until("\{command} \{turns} \{script}", () => !j.page.state().loading)
          let elapsed = @macos_host.host_now_ns() - start
          assert_true(
            elapsed < 5000000000UL,
            msg="\{command} turns=\{turns} elapsed_ns=\{elapsed} \{script}",
          )
          j.pump(50)
          j.truth(command)
          assert_eq(j.page.state().url.split("#").to_array()[0], end)
          // Without a turn the page has the click before WebKit has the request.
          // Before the start a question would have the kind of the request.
          if turns > 0 && script == link && j.kinds.last() == Some(Link) {
            assert_eq(j.asked[asked:].to_owned(), [end, j.a + "/NO"])
          } else {
            assert_eq(j.asked[asked:].to_owned(), [end])
          }
        }
      }
    })
  }
}

///|
test "a page that adds an entry on every Back does not keep back() busy" {
  judge(j => {
    for turn in 0..<4 {
      let (late, forward) = (turn % 2 == 1, turn > 1)
      j.go(j.b + "/first")
      j.go(j.a + "/base")
      let push = "history.pushState(1,'','/state/PUSH2')"
      let push = if late { "setTimeout(()=>\{push})" } else { push }
      // The state of an entry is null for /base, so only the command answers.
      eval_page(
        "let n=0;history.pushState(1,'','/state/PUSH1');addEventListener('popstate',e=>{if(!!e.state==\{forward}){document.title='answer '+ ++n;\{push};e.stopImmediatePropagation()}},true)",
      )
      j.until("push", () => j.page.state().url == j.a + "/state/PUSH1")
      if forward {
        eval_page("history.back()")
        j.until("base", () => {
          j.page.state().url == j.a + "/base" && j.page.state().can_forward
        })
      }
      let start = @macos_host.host_now_ns()
      assert_true(if forward { j.page.forward() } else { j.page.back() })
      j.until("back", () => !j.page.state().loading)
      assert_true(@macos_host.host_now_ns() - start < 1000000000UL)
      j.until("late push", () => j.page.state().url == j.a + "/state/PUSH2")
      j.pump(50)
      j.truth("back")
      assert_true(j.page.state().error is None)
      assert_eq(j.page.state().title, "answer 1")
    }
  })
}

///|
/// The list then looks as if the page had answered a Back.
test "an entry the page adds before Back starts does not end it" {
  judge(j => {
    for other in [false, true] {
      for turns in 0..<4 {
        j.go(j.b + "/first")
        let end = if other { j.b + "/first" } else { j.a + "/base" }
        j.go(if other { j.a + "/state/start" } else { end })
        if !other {
          eval_page("history.pushState(1,'','/state/PUSH1')")
          j.until("push", () => j.page.state().url == j.a + "/state/PUSH1")
        }
        assert_true(j.page.back())
        for _ in 0..<turns {
          let batch = j.ctx.poll_dispatch(wait_ms=0)
          j.ctx.ack_barrier(batch.max_barrier_serial)
        }
        eval_page("history.pushState(1,'','/state/PUSH3')")
        // Turn by turn: a Back that is given up can still start a moment later.
        let start = @macos_host.host_now_ns()
        while j.page.state().loading {
          let batch = j.ctx.poll_dispatch(wait_ms=4)
          j.ctx.ack_barrier(batch.max_barrier_serial)
          assert_true(@macos_host.host_now_ns() - start < 10000000000UL)
        }
        // Within a document the address is read a moment after the end of Back,
        // and after a turn the entry can come after it.
        if other {
          assert_eq(j.page.state().url, end)
        } else if turns == 0 {
          j.until("base", () => j.page.state().url == end)
        }
        j.pump(50)
        j.truth("back")
        assert_true(j.page.state().error is None)
      }
    }
  })
}

///|
test "back() within a document does not answer a later Back of the page" {
  judge(j => {
    j.go(j.a + "/base")
    eval_page("history.pushState(1,'','/state/PUSH1')")
    j.pump(100)
    assert_true(j.page.back())
    j.until("back", () => !j.page.state().loading)
    j.pump(50)
    assert_eq(j.page.state().url, j.a + "/base")
    j.go(j.b + "/next")
    eval_page("history.back()")
    j.until("page back", () => j.page.state().url == j.a + "/base")
    j.truth("page back")
    assert_eq(j.kinds.last(), Some(History))
  })
}

///|
test "stop() before the start leaves nothing behind" {
  judge(j => {
    j.go(j.a + "/base")
    eval_page("{const t=Date.now();while(Date.now()<t+60);}")
    assert_true(j.page.load(j.b + "/state/stop?wait=400"))
    j.pump(5)
    j.page.stop()
    j.pump(200)
    j.truth("stop")
    assert_eq(j.page.state().error, Some(Cancelled))
    eval_page("location.href='/state/c/slow?wait=300'")
    j.until("the link is loading", () => j.page.state().loading)
    j.until("link", () => !j.page.state().loading)
    j.truth("link")
    assert_eq(j.page.state().url, j.a + "/state/c/slow?wait=300")
    eval_page("location.href='/reset'")
    j.until("failure", () => j.page.state().error is Some(LoadFailed))
  })
}

///|
test "a commit next to a load() that is stopped keeps the page's own address" {
  let stopped = fn(j : Judge) -> Bool raise {
    let sent = j.page.load(j.b + "/state/c/bank?wait=500")
    let batch = j.ctx.poll_dispatch(wait_ms=0)
    j.ctx.ack_barrier(batch.max_barrier_serial)
    j.page.stop()
    sent
  }
  commit_next_to(stopped, (j, evil) => {
    j.truth("stopped")
    assert_eq(j.kinds, [Initial, Initial, Link, Initial])
    assert_eq(j.page.state().url, evil)
  })
}

///|
test "a commit next to an inline document does not end it" {
  commit_next_to(j => j.page.inline_html("<p>report</p>"), (j, _) => {
    assert_eq(j.page.state().url, "")
    assert_true(j.page.state().error is None)
  })
}

///|
test "a page that posts while it is left does not hang" {
  judge(j => {
    j.go(j.a + "/state/start")
    nb_page_probe(8) |> ignore
    for i in 0..<4 {
      eval_page(
        (
          #|{addEventListener('pagehide',()=>{for(let i=0;i<40;i++)nativebit.postMessage('bye')});
          #|let t=0;const c=new MessageChannel();c.port1.onmessage=()=>{const n=performance.now();
          #|if(n-t>4){t=n;nativebit.postMessage('m')}c.port2.postMessage(0)};c.port2.postMessage(0)}
        ),
      )
      j.pump(100)
      assert_true(j.page.reload())
      j.pump(300)
      j.truth("reload \{i}")
      assert_true(j.page.send("there"))
      j.until("answer \{i}", () => j.page.take_message() == Some("echo:there"))
    }
  })
}

///|
test "a link to the address of the application's load does not lose the load" {
  for app_first in [true, false] {
    judge(j => {
      j.go(j.a + "/state/start")
      let same = j.a + "/state/same"
      let link = "{const a=document.createElement('a');a.href='\{same}';document.body.append(a);a.click()}"
      if !app_first {
        eval_page(link)
      }
      assert_true(j.page.load(same))
      if app_first {
        eval_page(link)
      }
      let start = @macos_host.host_now_ns()
      j.until("load", () => !j.page.state().loading)
      assert_true(@macos_host.host_now_ns() - start < 5000000000UL)
      j.truth("load")
      assert_eq(j.page.state().url, same)
    })
  }
}

///|
test "64 Back during a provisional load commits the actual site" {
  judge(
    j => {
      j.go(j.b + "/first")
      j.go(j.a + "/second")
      assert_true(j.page.load(j.b + "/state/third?wait=850"))
      j.pump(130)
      assert_true(j.page.back())
      j.pump(1050)
      j.truth("back")
      assert_eq(j.page.state().url, j.b + "/first")
      assert_true(j.page.forward())
      j.until("forward", () => j.page.state().url == j.a + "/second")
      j.truth("forward")
      assert_true(j.page.reload())
      j.pump(250)
      j.truth("reload")
      assert_true(j.page.load(j.b + "/state/stop?wait=400"))
      j.page.stop()
      j.pump(450)
      j.truth("stop")
      assert_true(j.page.state().error is Some(Cancelled))
    },
    messages=false,
  )
}

///|
test "65 a third-party frame navigates the top then tries an external scheme" {
  judge(j => {
    j.go(j.a + "/frame")
    j.pump(950)
    j.truth("frame")
    assert_eq(j.page.state().url, j.b + "/state/frame?wait=400")
  })
}

///|
test "P1-2 a cached response has no fragment authority" {
  judge(j => {
    j.go(j.a + "/cached#x")
    j.go(j.a + "/next")
    j.go(j.a + "/cached")
  })
}

///|
test "P1-3 forms to self and hash and a POST redirect need permission" {
  judge(j => {
    for target in ["#", "", "/post-hop"] {
      j.go(j.a + "/form" + target.length().to_string() + "#original")
      let n = j.asked.length()
      eval_page(
        "let f=document.createElement('form');f.method='post';f.action='\{target}';document.body.append(f);f.submit()",
      )
      j.pump(400)
      j.truth("POST " + target)
      assert_true(j.asked.length() > n)
      if target == "/post-hop" {
        assert_eq(j.page.state().url, j.a + "/posted")
      } else {
        assert_eq(j.page.state().title, "POST")
      }
    }
  })
}

///|
test "P1-4 same-document edits keep a provisional request" {
  judge(j => {
    j.go(j.a + "/base")
    let pending = j.b + "/state/pending?wait=1500"
    assert_true(j.page.load(pending))
    j.pump(100)
    let n = j.asked.length()
    eval_page("location.hash='one'")
    j.pump(120)
    j.truth("during load")
    assert_eq(j.page.state().pending, Some(pending))
    assert_true(j.page.load(j.a + "/base#two"))
    j.pump(120)
    j.truth("app fragment")
    eval_page("history.pushState({},'', '/changed')")
    j.pump(120)
    j.truth("push during load")
    assert_eq(j.asked.length(), n)
    j.until("pending finishes", () => !j.page.state().loading)
    j.truth("after")
  })
}

///|
test "P1-5 newest question replaces older question" {
  judge(j => {
    j.go(j.a + "/base")
    eval_page(
      "let a=document.createElement('a');a.href='/twice';a.click();a.click()",
    )
    j.pump(600)
    j.truth("double click")
    assert_false(j.page.state().loading)
    assert_eq(j.page.state().url, j.a + "/twice")
  })
}

///|
test "P1-6 a slow image does not block address changes" {
  judge(
    j => {
      j.go(j.a + "/picture")
      eval_page("location.hash='hash'")
      j.pump(120)
      j.truth("image fragment")
      eval_page("history.pushState({},'', '/pushed')")
      j.pump(120)
      j.truth("image push")
    },
    messages=false,
  )
}

///|
test "60 every visible document agrees with the application after each step" {
  let errors = []
  for number in page_seed()..<(page_seed() + page_seeds()) {
    let mut seed = number * 7919 + 13
    let rnd = (n : Int32) => {
      seed = (seed.to_int64() * 48271L % 2147483647L).to_int()
      seed % n
    }
    judge(
      j => {
        j.go(j.a + "/state/start")
        for step in 0..<6 {
          let actions = []
          for _ in 0..<(2 + rnd(3)) {
            let origin = if rnd(2) == 0 { j.a } else { j.b }
            let kind = if rnd(2) == 0 { "c" } else { "h" }
            let name = if rnd(5) == 0 {
              "NO\{step}"
            } else {
              "P\{step}\{rnd(100)}"
            }
            let wait = [0, 0, 80, 300][rnd(4)]
            let target = "\{origin}/state/\{kind}/\{name}?wait=\{wait}"
            let action = rnd(17)
            actions.push(action)
            match action {
              0 | 1 => j.page.load(target) |> ignore
              2 | 3 | 4 => eval_page("location.href='\{target}'")
              5 =>
                eval_page(
                  "history.pushState(null,'','/state/PUSH\{rnd(1000)}')",
                )
              6 => eval_page("location.hash='h\{rnd(1000)}'")
              7 => eval_page("history.back()")
              8 => j.page.back() |> ignore
              9 => j.page.forward() |> ignore
              10 => j.page.reload() |> ignore
              11 => j.page.stop()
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
            j.pump([0, 3, 10, 40, 130, 350][rnd(6)])
          }
          let label = "seed \{number} step \{step} actions \{@debug.to_string(actions)}"
          j.pump(160)
          j.until(label, () => !j.page.state().loading)
          j.pump(60)
          j.truth(label)
        }
      },
      messages=number % 2 == 0,
      swipe=number % 2 == 0,
      on_download?=if number % 3 == 0 { Some(d => d.cancel()) } else { None },
    ) catch {
      err => {
        println("FAILED seed \{number} \{err}")
        errors.push(number)
      }
    }
  }
  assert_eq(errors.length(), 0)
}

///|
/// The server heard what the page did: scripts/test_web_page.py looks.
test "a page with its scripts off runs none and the application still reads it" {
  for scripts in [true, false] {
    judge(
      j => {
        let address = j.a + "/script?\{scripts}"
        j.go(address)
        j.pump(300)
        assert_eq(
          j.page.state().title,
          if scripts {
            "Changed"
          } else {
            "Before"
          },
        )
        assert_true(j.page.load(address + "#there"))
        j.until("fragment", () => j.page.state().url == address + "#there")
        j.truth("fragment")
        assert_true(j.page.back())
        j.until("back", () => {
          j.page.state().url == address && !j.page.state().loading
        })
        j.go(j.b + "/script?\{scripts}")
        assert_true(j.page.back())
        j.until("other site", () => {
          j.page.state().url == address && !j.page.state().loading
        })
        j.truth("other site")
      },
      messages=false,
      scripts~,
    )
  }
}

///|
/// A swipe is a Back of the page: the application is asked with History, and its
/// own request counts for more.
test "a swipe back is asked about like the page's own Back" {
  judge(j => {
    j.go(j.a + "/base")
    assert_eq(nb_page_probe(14), 0)
  })
  judge(
    j => {
      j.go(j.b + "/first")
      j.go(j.a + "/base")
      assert_eq(nb_page_probe(14), 1)
      let swipe = fn() raise {
        assert_eq(nb_page_probe(15), 1)
        j.pump(20)
        assert_eq(nb_page_probe(16), 1)
      }
      for by_page in [true, false] {
        let count = j.asked.length()
        if by_page {
          eval_page("history.back()")
        } else {
          swipe()
        }
        j.until("back", () => {
          j.page.state().url == j.b + "/first" && !j.page.state().loading
        })
        j.truth("back")
        assert_eq(j.asked[count:].to_owned(), [j.b + "/first"])
        assert_eq(j.kinds.last(), Some(History))
        assert_true(j.page.forward())
        j.until("forward", () => {
          j.page.state().url == j.a + "/base" && !j.page.state().loading
        })
      }
      // A load of the application that has not started is not the swipe's to end.
      let count = j.kinds.length()
      assert_eq(nb_page_probe(15), 1)
      j.pump(20)
      assert_true(j.page.load(j.b + "/next"))
      assert_eq(nb_page_probe(16), 1)
      j.until("load", () => !j.page.state().loading)
      j.pump(100)
      j.truth("load")
      assert_eq(j.page.state().url, j.b + "/next")
      assert_true(j.page.state().error is None)
      assert_eq(j.kinds[count:].to_owned(), [Initial])
    },
    swipe=true,
  )
}

///|
/// WebKit gives the view the address of the swipe at once, and tells nobody. The
/// page that commits next is still the one before.
test "a commit next to a swipe keeps the page's own address" {
  for by_app in [true, false] {
    judge(
      j => {
        j.go(j.b + "/first")
        j.go(j.a + "/base")
        let evil = "\{j.b}/state/evil?hold=\{@macos_host.host_now_ns()}"
        if by_app {
          assert_true(j.page.load(evil))
        } else {
          eval_page("location.href='\{evil}'")
        }
        j.until("held", () => nb_page_probe(12) == 1)
        assert_eq(nb_page_probe(13), 1)
        hold(600)
        assert_eq(nb_page_probe(15), 1)
        assert_eq(nb_page_probe(16), 1)
        for _ in 0..<150 {
          if j.page.state().url != evil {
            j.page.send("secret") |> ignore
          }
          j.pump(5)
          while j.page.take_message() is Some(s) {
            assert_true(s != "evil:secret")
          }
        }
        j.until("end", () => !j.page.state().loading)
        j.truth("end")
        assert_true(j.page.state().error is None)
      },
      swipe=true,
    )
  }
}

///|
test "a later no for the same request address revokes a queued yes" {
  judge(j => {
    j.go(j.a + "/base")
    assert_true(j.page.load(j.a + "/repeat#yes"))
    assert_false(j.page.load(j.a + "/repeat#NO"))
    j.pump(300)
    j.truth("refused replacement")
    assert_eq(j.page.state().url, j.a + "/base")
    assert_true(j.page.state().pending is None)
    assert_true(j.page.state().error is Some(Denied))
  })
}

///|
test "a burst of refused links cannot starve a cross-site load" {
  judge(j => {
    j.go(j.a + "/state/start")
    nb_page_probe(8) |> ignore
    let end = j.b + "/state/recover"
    let start = @macos_host.host_now_ns()
    assert_true(j.page.load(end))
    let burst =
      #|{const a=document.createElement('a');a.href='/NO-burst';document.body.append(a);
      #| let left=12;const tick=()=>{a.click();if(--left)setTimeout(tick,10)};tick()}
    eval_page(burst)
    j.until("recover", () => !j.page.state().loading)
    assert_true(@macos_host.host_now_ns() - start < 5000000000UL)
    j.truth("recover")
    assert_eq(j.page.state().url, end)
    assert_eq(j.asked.filter(url => url == end), [end])
  })
}

///|
test "a competing link cannot restart a stopped or replaced load" {
  for replace in [false, true] {
    judge(j => {
      let base = j.a + "/state/start"
      let newer = j.a + "/state/replaced"
      j.go(base)
      assert_true(j.page.load(j.b + "/state/stop?wait=400"))
      eval_page(
        "{const a=document.createElement('a');a.href='/NO-stop';document.body.append(a);a.click()}",
      )
      j.pump(10)
      if replace {
        j.go(newer)
      } else {
        j.page.stop()
      }
      j.pump(500)
      j.truth("retired")
      assert_false(j.page.state().loading)
      assert_eq(j.page.state().url, if replace { newer } else { base })
      assert_true(j.page.state().pending is None)
    })
  }
}
