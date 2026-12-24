///|
/// A fake for links and file actions: it records what the app asked to open, reveal or trash, and
/// contacts nothing.
pub struct FakeLinks {
  links : @links.Links
  seen : Array[String]
}

///|
/// Creates the fake; hand `links()` to the code that wants a `@links.Links`, then read `opened()`
/// back.
pub fn fake_links() -> FakeLinks {
  let seen : Array[String] = []
  let links = @links.fake((name, value) => seen.push("\{name}: \{value}"))
  { links, seen, }
}

///|
pub fn FakeLinks::links(self : FakeLinks) -> @links.Links {
  self.links
}

///|
/// What the app asked for, as "kind: target" lines, in the order it asked.
pub fn FakeLinks::opened(self : FakeLinks) -> Array[String] {
  self.seen.copy()
}

///|
/// A route table over `@http.fake`: each route is (method, url, status, body), a negative status
/// fails the request, and a request with no route is recorded so `assert_matched` can fail the test
/// for it.
pub struct FakeHttp {
  port : @http.Port
  seen : Array[String]
  unmatched : Array[String]
}

///|
/// Creates the fake; hand `port()` to the code that wants an `@http.Port`. It is `@http.fake`'s
/// transport on an `@http.Port` whose drain delivers the answers, because `fake` itself has no
/// drain hook.
pub fn fake_http(routes : Array[(String, String, Int32, String)]) -> FakeHttp {
  let seen : Array[String] = []
  let unmatched : Array[String] = []
  let by_key : Map[String, (Int32, String)] = Map([])
  for (m, u, status, body) in routes {
    by_key["\{m} \{u}"] = (status, body)
  }
  let pending : Map[Int32, (@http.Offer, Int32, Int32, String)] = Map([])
  let deliver = () => {
    for (id, job) in pending.to_array() {
      let (offer, stage, status, body) = job
      if stage == 0 && status >= 0 {
        pending[id] = (offer, 1, status, body)
        offer(Data(1UL, Head(status, []))) |> ignore
      } else if stage == 0 {
        pending.remove(id) |> ignore
        offer(End(Err(@http.Network))) |> ignore
      }
    }
  }
  let port = @http.Port::new(
    {
      capabilities: { upload_progress: true, controlled_redirects: true, },
      start: (id, call, offer) => {
        let key = "\{call.verb.as_str()} \{call.url}"
        seen.push(key)
        match by_key.get(key) {
          Some((status, body)) => pending[id] = (offer, 0, status, body)
          None => {
            unmatched.push(key)
            pending[id] = (offer, 0, -1, "")
          }
        }
        Ok(())
      },
      ack: id => {
        if pending.get(id) is Some((offer, 1, _, body)) {
          pending.remove(id) |> ignore
          if !body.is_empty() {
            offer(Data(2UL, Chunk(@utf8.encode(body)))) |> ignore
          }
          offer(End(Ok(()))) |> ignore
        }
      },
      cancel: _ => (),
      close: () => (),
    },
    drain=deliver,
  )
  { port, seen, unmatched, }
}

///|
pub fn FakeHttp::port(self : FakeHttp) -> @http.Port {
  self.port
}

///|
/// Every request the app made, as "METHOD url" lines, in order.
pub fn FakeHttp::requests(self : FakeHttp) -> Array[String] {
  self.seen.copy()
}

///|
/// Fails the test when a request had no route, because the fake answered it with a network error
/// instead of the answer the test meant.
pub fn FakeHttp::assert_matched(self : FakeHttp) -> Unit raise {
  guard self.unmatched.is_empty() else {
    fail("testkit: requests without a route: \{self.unmatched.join(", ")}")
  }
}
