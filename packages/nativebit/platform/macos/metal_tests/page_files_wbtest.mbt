///|
#borrow(text, out)
extern "C" fn nb_page_file(
  op : Int32,
  text : String,
  count : Int32,
  out : FixedArray[UInt16],
  cap : Int32,
) -> Int32 = "nb_page_file"

///|
fn page_file(op : Int32, text : String) -> String {
  let buf : FixedArray[UInt16] = FixedArray::make(400000, 0)
  let n = nb_page_file(op, text, text.length(), buf, buf.length())
  let out = StringBuilder()
  for i in 0..<n {
    out.write_char(buf[i].to_int().unsafe_to_char())
  }
  out.to_string()
}

///|
/// A page that takes downloads, an empty folder and what the page has offered.
fn with_files(
  name : String,
  body : (Judge, String, Array[@signal.WebDownload]) -> Unit raise,
) -> Unit raise {
  let root = page_file(6, "")
  if root == "" {
    return
  }
  let folder = "\{root}/\{name}"
  page_file(4, folder) |> ignore
  let got = []
  judge(
    j => {
      j.go(j.a + "/base")
      body(j, folder, got)
    },
    on_download=d => got.push(d),
  )
  // Whatever happened, no part of a file is left behind.
  assert_false(page_file(0, folder).contains("nbpart"))
}

///|
/// The page asks for the address, and the document on the screen stays.
fn Judge::fetch(
  j : Judge,
  got : Array[@signal.WebDownload],
  path : String,
) -> @signal.WebDownload raise {
  let count = got.length()
  assert_true(j.page.load(j.a + path))
  j.until(path, () => got.length() > count && !j.page.state().loading)
  let state = j.page.state()
  assert_eq(state.url, j.a + "/base")
  assert_eq(state.error, Some(Download))
  assert_true(state.pending is None)
  j.truth(path)
  let file = got[count]
  assert_eq(file.state.peek(), Asking)
  file
}

///|
fn Judge::link(address : String, name~ : String = "") -> Unit {
  eval_page(
    "{const a=document.createElement('a');a.href='\{address}';a.download='\{name}';document.body.append(a);a.click()}",
  )
}

///|
fn Judge::ends(
  j : Judge,
  file : @signal.WebDownload,
  state : @signal.WebDownloadState,
) -> Unit raise {
  j.until("\{file.url} \{@debug.to_string(file.state.peek())}", () => {
    !(file.state.peek() is (Asking | Running(_)))
  })
  assert_eq(file.state.peek(), state)
}

///|
test "a hostile name stays in its folder and the file carries the mark of the web" {
  with_files("names", (j, folder, got) => {
    let names = []
    for i in 0..<6 {
      let file = j.fetch(got, "/d/name?\{i}")
      assert_eq(page_file(0, folder), names.join("\n"))
      println("NAME \{i} \{file.name}")
      assert_false(file.name.contains("/") || file.name.contains(":"))
      assert_false(file.name.has_prefix(".") || file.name.has_suffix(" "))
      assert_true(file.name.length() is (1..<=200))
      assert_eq(file.total, Some(3L))
      let path = "\{folder}/\{i}\{file.name}"
      assert_true(file.save(path))
      j.ends(file, Done)
      names.push("\{i}\{file.name}")
      assert_eq(page_file(0, folder), names.join("\n"))
      assert_eq(page_file(1, path), "new")
      assert_eq(page_file(2, path), "marked")
    }
    assert_eq(got[1].name, "_CON.txt")
    // A type that the view cannot show.
    let file = j.fetch(got, "/d/type?")
    assert_true(file.save(folder + "/type"))
    j.ends(file, Done)
  })
}

///|
test "a file grows beside its place and takes it when it is complete" {
  with_files("pieces", (j, folder, got) => {
    let key = "pieces\{@macos_host.host_now_ns()}"
    let file = j.fetch(got, "/d/pieces?\{key}")
    assert_eq(file.total, Some(300000L))
    let path = folder + "/a b.bin"
    assert_true(file.save(path))
    let seen = []
    for piece in 1..<3 {
      j.until("piece \{piece}", () => {
        file.state.peek() is Running(n) && n >= 100000L * piece.to_int64()
      })
      seen.push(file.state.peek())
      assert_eq(page_file(0, folder), "a b.bin.nbpart")
      page_file(5, key) |> ignore
    }
    j.ends(file, Done)
    assert_true(seen is [Running(a), Running(b)] && a < b && b < 300000L)
    assert_eq(page_file(0, folder), "a b.bin")
    assert_eq(page_file(1, path).length(), 300000)
    assert_false(file.save(folder + "/again"))
  })
}

///|
test "a broken or cancelled download leaves nothing behind" {
  with_files("ends", (j, folder, got) => {
    page_file(3, folder + "/old") |> ignore
    for mode in ["broken", "broken-tag"] {
      let key = "\{mode}\{@macos_host.host_now_ns()}"
      let file = j.fetch(got, "/d/\{mode}?\{key}")
      assert_true(file.save(folder + "/a"))
      j.until("half", () => file.state.peek() is Running(n) && n > 0L)
      page_file(5, key) |> ignore
      j.ends(file, Failed(LoadFailed))
      assert_eq(page_file(0, folder), "old")
    }
    let file = j.fetch(got, "/d/pieces?asking")
    file.cancel()
    assert_eq(file.state.peek(), Failed(Cancelled))
    assert_false(file.save(folder + "/a"))
    j.pump(200)
    assert_eq(page_file(0, folder), "old")
    for wait in [false, true] {
      let file = j.fetch(got, "/d/pieces?running")
      assert_true(file.save(folder + "/old", overwrite=true))
      if wait {
        j.until("half", () => file.state.peek() is Running(n) && n > 0L)
      }
      file.cancel()
      assert_eq(page_file(0, folder), "old")
      j.pump(300)
      assert_eq(file.state.peek(), Failed(Cancelled))
      assert_eq(page_file(0, folder), "old")
      assert_eq(page_file(1, folder + "/old"), "old")
    }
  })
}

///|
test "a page that closes ends its downloads" {
  with_files("closed", (j, folder, got) => {
    let asking = j.fetch(got, "/d/pieces?closed1")
    let running = j.fetch(got, "/d/pieces?closed2")
    let started = j.fetch(got, "/d/pieces?closed3")
    assert_true(running.save(folder + "/a"))
    j.until("half", () => running.state.peek() is Running(n) && n > 0L)
    assert_true(started.save(folder + "/b"))
    // One more that WebKit has not turned into a download yet.
    Judge::link("/d/name?0")
    j.page.close()
    for file in [asking, running, started] {
      assert_eq(file.state.peek(), Failed(Cancelled))
      assert_false(file.save(folder + "/c"))
      file.cancel()
    }
    assert_eq(page_file(0, folder), "")
    j.pump(400)
    assert_eq(page_file(0, folder), "")
    assert_eq(got.length(), 3)
  })
}

///|
test "a place is taken only when the application says so" {
  with_files("places", (j, folder, got) => {
    page_file(3, folder + "/old") |> ignore
    page_file(4, folder + "/folder") |> ignore
    // A crash can leave one.
    page_file(4, folder + "/late.part") |> ignore
    let file = j.fetch(got, "/d/name?0")
    for
      bad in [
        "x",
        "",
        "../x",
        folder,
        folder + "/",
        folder + "/folder",
        folder + "/none/x",
        folder + "/old",
      ] {
      assert_false(file.save(bad))
      assert_eq(file.state.peek(), Asking)
    }
    assert_false(file.save(folder + "/folder", overwrite=true))
    assert_true(file.save(folder + "/old", overwrite=true))
    j.ends(file, Done)
    assert_eq(page_file(1, folder + "/old"), "new")
    // A file that appears while the bytes arrive is not replaced.
    let key = "late\{@macos_host.host_now_ns()}"
    let file = j.fetch(got, "/d/pieces?\{key}")
    assert_true(file.save(folder + "/late"))
    page_file(3, folder + "/late") |> ignore
    page_file(5, key) |> ignore
    page_file(5, key) |> ignore
    j.ends(file, Failed(LoadFailed))
    assert_eq(page_file(1, folder + "/late"), "old")
    assert_eq(page_file(0, folder), "folder\nlate\nlate.part\nold")
  })
}

///|
test "a file that has its place is done when the page is told to give it up" {
  for close in [false, true] {
    with_files("told \{close}", (j, folder, got) => {
      let key = "told\{@macos_host.host_now_ns()}"
      let half = j.fetch(got, "/d/pieces?\{key}")
      assert_true(half.save(folder + "/half"))
      j.until("half", () => half.state.peek() is Running(n) && n >= 100000L)
      let file = j.fetch(got, "/d/name?0")
      let path = folder + "/old"
      page_file(3, path) |> ignore
      assert_true(file.save(path, overwrite=true))
      for _ in 0..<500 {
        if page_file(1, path) == "new" {
          break
        }
        nb_page_probe(17) |> ignore
      }
      assert_eq(page_file(1, path), "new")
      // The event of its end has not come yet.
      assert_true(file.state.peek() is Running(_))
      if close {
        j.page.close()
      } else {
        file.cancel()
        half.cancel()
      }
      assert_eq(file.state.peek(), Done)
      assert_eq(half.state.peek(), Failed(Cancelled))
      j.pump(50)
      assert_eq(page_file(0, folder), "old")
      assert_eq(page_file(1, path), "new")
    })
  }
}

///|
test "a name with the word attachment is still a page" {
  with_files("inline", (j, _, got) => {
    // The word may be in capitals and end before a space.
    j.fetch(got, "/inline-?ATTACHMENT%20").cancel()
    j.go(j.a + "/inline-attachment")
    assert_eq(got.length(), 1)
  })
}

///|
test "a page has four downloads at most" {
  with_files("four", (j, folder, got) => {
    let files = Array::makei(4, i => j.fetch(got, "/d/name?0&\{i}"))
    j.go(j.a + "/base")
    assert_true(j.page.load(j.a + "/d/name?0&5"))
    j.until("fifth", () => j.page.state().error == Some(Download))
    let count = j.asked.length()
    Judge::link("/d/unwanted")
    j.pump(200)
    assert_eq(j.asked.length(), count)
    assert_eq(got.length(), 4)
    files[0].cancel()
    assert_true(files[1].save(folder + "/a"))
    j.ends(files[1], Done)
    j.fetch(got, "/d/name?0&6").cancel()
  })
}

///|
test "a link that asks for a download needs a permission of its own" {
  with_files("links", (j, folder, got) => {
    let next = fn(want : Array[(String, @signal.WebNavigation)]) raise {
      j.until("offer \{want.length()}", () => got.length() == 1)
      let file = got[0]
      got.clear()
      assert_true(j.page.state().error is None)
      j.truth("link")
      assert_eq(j.asked[1:].to_owned(), want.map(x => j.a + x.0))
      assert_eq(j.kinds[1:].to_owned(), want.map(x => x.1))
      j.asked.truncate(1)
      j.kinds.truncate(1)
      file
    }
    Judge::link("/d/plain?1", name="my file.txt")
    let file = next([("/d/plain?1", Link)])
    assert_eq(file.name, "my file.txt")
    assert_true(file.save("\{folder}/\{file.name}"))
    j.ends(file, Done)
    assert_eq(page_file(1, folder + "/my file.txt"), "new")
    Judge::link("/d/hop?1")
    let file = next([("/d/hop?1", Link), ("/d/name?0&1", Redirect)])
    assert_eq(file.url, j.a + "/d/name?0&1")
    file.cancel()
    // Before WebKit f3f75e999f1d, one frame could replace its pending policy listener.
    let build = page_file(7, "")
    let single = build.has_prefix("21625.")
    println("Same-frame download test on WebKit \{build}")
    Judge::link("/d/plain?2", name="first.txt")
    Judge::link("/d/plain?3", name="last.txt")
    let first = j.a + "/d/plain?2"
    let last = j.a + "/d/plain?3"
    j.until("same frame", () => {
      got.length() == 2 || (single && got.any(d => d.url == last))
    })
    let asked = j.asked[1:].to_owned()
    assert_eq(j.kinds[1:].to_owned(), [Link, Link])
    assert_eq(asked.length(), 2)
    assert_true(asked.contains(first))
    assert_true(asked.contains(last))
    let offers = got.map(d => (d.url, d.name))
    assert_true(offers.contains((last, "last.txt")))
    if !single || offers.length() != 1 {
      assert_true(offers.contains((first, "first.txt")))
    }
    for file in got {
      assert_eq(file.state.peek(), Asking)
      assert_true(file.save(folder + "/" + file.name))
    }
    for file in got {
      j.ends(file, Done)
      assert_eq(page_file(1, folder + "/" + file.name), "new")
    }
    assert_eq(got.length(), offers.length())
    got.clear()
    for
      (path, error) in [
        ("/d/NO-link", @signal.WebError::Denied),
        ("/d/hop-no?1", Denied),
        ("/d/missing?1", LoadFailed),
        ("nbprobe-x:file", External),
      ] {
      j.go(j.a + "/base")
      Judge::link(path)
      j.until(path, () => j.page.state().error == Some(error))
      j.pump(50)
      j.truth(path)
      assert_eq(j.page.state().url, j.a + "/base")
      assert_eq(got.length(), 0)
    }
    // A frame has no address of its own that the application knows.
    j.go(j.a + "/d/frame?1")
    j.until("frame", () => got.length() == 1)
    assert_eq(j.kinds.last(), Some(Link))
    assert_eq(j.asked.last(), Some(j.a + "/d/name?0&1"))
    got[0].cancel()
  })
}

///|
test "a denied download and an allowed link keep their own addresses in one script" {
  with_files("mixed", (j, folder, got) => {
    let denied = "/d/NO-mixed"
    let allowed = "/d/plain?mixed"
    let script =
      $|for (const path of ['\{denied}', '\{allowed}']) {
      #|  const a = document.createElement('a')
      #|  a.href = path
      #|  a.download = ''
      #|  document.body.append(a)
      #|  a.click()
      #|}
    eval_page(script)
    j.until("mixed", () => got.length() == 1 && j.asked.length() >= 3)
    let file = got[0]
    assert_eq(file.url, j.a + allowed)
    assert_eq(file.state.peek(), Asking)
    assert_true(file.save(folder + "/allowed"))
    j.ends(file, Done)
    assert_eq(page_file(1, folder + "/allowed"), "new")
    assert_eq(got.length(), 1)
    assert_eq(j.asked[1:].to_owned(), [j.a + denied, j.a + allowed])
    assert_eq(j.kinds[1:].to_owned(), [Link, Link])
    assert_eq(j.page.state().url, j.a + "/base")
  })
}

///|
test "two same-origin frames offer their own downloads together" {
  with_files("frames", (j, _, got) => {
    let script =
      #|{
      #|  const frame = document.createElement('iframe')
      #|  document.body.append(frame)
      #|  for (const [doc, id] of [[document, 'parent'], [frame.contentDocument, 'child']]) {
      #|    const a = doc.createElement('a')
      #|    a.href = location.origin + '/d/plain?' + id
      #|    a.download = id + '.txt'
      #|    doc.body.append(a)
      #|    a.click()
      #|  }
      #|}
    eval_page(script)
    j.until("frames", () => got.length() == 2)
    let asked = j.asked[1:].to_owned()
    assert_eq(asked.length(), 2)
    assert_eq(j.kinds[1:].to_owned(), [Link, Link])
    let offers = got.map(d => (d.url, d.name))
    for id in ["parent", "child"] {
      let url = j.a + "/d/plain?" + id
      assert_true(asked.contains(url))
      assert_true(offers.contains((url, id + ".txt")))
    }
    assert_eq(got[0].state.peek(), Asking)
    assert_eq(got[1].state.peek(), Asking)
    got.each(d => d.cancel())
  })
}

///|
test "a page without a handler asks the server for no file" {
  if page_file(6, "") == "" {
    return
  }
  judge(j => {
    j.go(j.a + "/base")
    let count = j.asked.length()
    Judge::link("/d/unwanted?link")
    j.until("link", () => j.page.state().error == Some(Download))
    assert_eq(j.asked.length(), count)
    assert_true(j.page.load(j.a + "/d/name?0"))
    j.until("load", () => !j.page.state().loading)
    assert_eq(j.page.state().error, Some(Download))
    j.pump(100)
    j.truth("load")
  })
}
