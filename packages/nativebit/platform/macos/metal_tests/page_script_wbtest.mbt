///|
/// What comes of the questions, in the order it comes.
fn Judge::put(
  j : Judge,
  out : Array[Result[Json, @signal.WebScriptError]],
  script : String,
  timeout_ms~ : Int32 = 9000,
) -> Unit raise {
  let asked = j.page.evaluate(script, r => out.push(r), timeout_ms~)
  if asked is Err(e) {
    fail(@debug.to_string(e))
  }
}

///|
fn Judge::eval(
  j : Judge,
  script : String,
  timeout_ms~ : Int32 = 9000,
) -> Result[Json, @signal.WebScriptError] raise {
  let out = []
  j.put(out, script, timeout_ms~)
  j.until(script[:script.length().min(80)].to_owned(), () => out.length() > 0)
  out[0]
}

///|
fn Judge::gives(j : Judge, script : String, want : Json) -> Unit raise {
  let got = j.eval(script)
  if got != Ok(want) {
    fail(script + " " + @debug.to_string(got))
  }
}

///|
test "a script gives JSON, waits for a promise and reports what it throws" {
  judge(j => {
    j.go(j.a + "/base")
    j.gives("return {t:document.title,a:[1,null,'é🌍'],u:undefined}", {
      "t": "Report",
      "a": [1, null, "é🌍"],
    })
    j.gives("", null)
    j.gives("return 1 // the last line", 1)
    j.gives(
      "const a=await new Promise(r=>setTimeout(()=>r(20),30));return Promise.resolve(a+1)",
      21,
    )
    // Half a character is none, and the escape for it can also stand in a text.
    j.gives("return ['\\ud800x','\\\\ud800','\\u0001']", [
      "\u{fffd}x", "\\ud800", "\u{1}",
    ])
    for
      (script, want) in [
        ("throw new TypeError('no')", "TypeError: no"),
        ("await Promise.reject('late')", "late"),
        ("throw {toString(){throw 1}}", "Error"),
        ("throw 'x'.repeat(9000)", "x".repeat(4095)),
      ] {
      assert_eq(j.eval(script), Err(Failed(want)))
    }
    assert_true(j.eval("return 1n") is Err(Failed(_)))
    assert_true(j.eval("const a={};a.a=a;return a") is Err(Failed(_)))
    assert_true(
      j.eval("let = ;") is Err(Failed(s)) && s.has_prefix("SyntaxError"),
    )
  })
}

///|
test "an answer has a size and a depth" {
  judge(j => {
    j.go(j.a + "/base")
    // The quotes count. Every character is three bytes on its way.
    let long = j.eval("return '世'.repeat(1048574)")
    assert_true(long is Ok(String(s)) && s == "世".repeat(1048574))
    assert_eq(j.eval("return 'x'.repeat(1048575)"), Err(TooLarge))
    let nested = "let a=1;for(let i=0;i<N;i++)a=[a];return a"
    assert_true(j.eval(nested.replace(old="N", new="64")) is Ok(_))
    assert_eq(j.eval(nested.replace(old="N", new="65")), Err(TooLarge))
  })
}

///|
/// The script sees the document, but the page has no hand in its language.
test "a page cannot change what a script uses or read what it keeps" {
  judge(j => {
    j.go(j.a + "/base")
    eval_page(
      "JSON.stringify=()=>'\"evil\"';Promise.prototype.then=()=>{};String=URL=setTimeout=()=>'evil';Array.prototype.toJSON=()=>'evil';window.word='page';document.title='Mine'",
    )
    j.gives("globalThis.kept=1;return [document.title,typeof word]", [
      "Mine", "undefined",
    ])
    j.gives("return [kept,typeof begin,typeof webkit]", [
      1, "undefined", "undefined",
    ])
    eval_page("document.title=[typeof kept,typeof begin]")
    j.gives("return document.title", "undefined,undefined")
  })
}

///|
test "a promise that never settles ends with its time" {
  judge(j => {
    j.go(j.a + "/base")
    let out = []
    j.put(out, "return await new Promise(()=>{})", timeout_ms=1500)
    // WebKit gives a promise up that nobody can reach, and calls that an error.
    for _ in 0..<8 {
      eval_page("{let a=[];for(let i=0;i<4e5;i++)a.push({i,s:'x'+i})}")
      j.pump(100)
    }
    j.until("timeout", () => out.length() > 0)
    assert_eq(out, [Err(TimedOut)])
    // The number of the old question is used up.
    j.gives("return 2", 2)
    assert_eq(out.length(), 1)
  })
}

///|
test "a move within the document keeps a question and another document ends it" {
  let wait = "await new Promise(r=>setTimeout(r,250));return location.pathname+location.hash"
  judge(j => {
    j.go(j.a + "/base")
    let out = []
    j.put(out, wait)
    assert_true(j.page.load(j.a + "/base#there"))
    eval_page("history.pushState(null,'','/moved#on')")
    j.until("moved", () => out.length() > 0)
    assert_eq(out, [Ok("/moved#on")])
    // The page has moved, and the application has not heard of it.
    for i in 0..<10 {
      eval_page("history.pushState(null,'','/moved/\{i}')")
      hold(20)
      j.gives("return location.pathname", "/moved/\{i}")
    }
    out.clear()
    let never = "await new Promise(()=>{})"
    let ended = fn(label : String) raise {
      j.until(label, () => out.length() > 0)
      assert_eq(out, [Err(Ended)])
      out.clear()
    }
    j.put(out, never)
    eval_page("location.href='/linked'")
    ended("link")
    j.until("linked", () => !j.page.state().loading)
    j.put(out, never)
    assert_true(j.page.reload())
    ended("reload")
    j.until("again", () => !j.page.state().loading)
    j.put(out, never)
    assert_true(j.page.load(j.a + "/empty"))
    ended("load")
    j.until("empty", () => !j.page.state().loading)
    // There was no document to replace this one.
    j.gives("return location.pathname", "/linked")
    assert_true(j.page.inline_html("<p>x</p>"))
    j.until("inline", () => !j.page.state().loading)
    assert_eq(j.page.evaluate("", _ => ()), Err(NoDocument))
    j.go(j.a + "/base")
    j.put(out, never)
    j.page.close()
    assert_eq(out, [Err(Ended)])
  })
}

///|
/// The page that commits renames itself to an address without permission.
test "a commit that is refused ends a question" {
  let out = []
  commit_next_to(
    path="/state/evil/rename",
    j => {
      out.clear()
      j.put(out, "await new Promise(()=>{})")
      j.page.reload()
    },
    (j, _) => {
      j.until("refused", () => j.page.state().error == Some(Denied))
      assert_eq(out, [Err(Ended)])
      if j.page.state().url == "" {
        assert_eq(j.page.evaluate("", _ => ()), Err(NoDocument))
      }
    },
  )
}

///|
/// The renderer shows another document, and the application still sees the old
/// one. The script must not run there.
test "a script does not run in the document after its own" {
  for room in [150UL, 600] {
    judge(j => {
      j.go(j.a + "/base")
      eval_page("location.href='/state/evil?hold=\{@macos_host.host_now_ns()}'")
      j.until("held", () => nb_page_probe(12) == 1)
      assert_eq(nb_page_probe(13), 1)
      hold(room)
      assert_eq(j.page.state().url, j.a + "/base")
      let out = []
      j.put(out, "document.title='mark';fetch('/heard?mark'+location.pathname)")
      j.until("ended", () => out.length() > 0)
      j.until("evil", () => !j.page.state().loading)
      j.pump(100)
      assert_eq(j.page.state().title, "Evil")
    })
  }
}

///|
test "a page without scripts answers none" {
  judge(
    j => {
      j.go(j.a + "/base")
      assert_eq(j.page.evaluate("return 1", _ => ()), Err(Unsupported))
    },
    messages=false,
    scripts=false,
  )
}
