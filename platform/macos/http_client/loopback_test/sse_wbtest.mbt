///|
extern "c" fn live_streams() -> Int32 = "nb_sse_live_count"

///|
async fn serve(
  server : @socket.TcpServer,
  chunks : Array[Bytes],
  status~ : String = "200 OK",
) -> Unit {
  let conn = server.accept()
  ignore(conn.read_until(b"\r\n\r\n", include_delimiter=true))
  conn.write(
    @utf8.encode(
      "HTTP/1.1 \{status}\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n",
    ),
  )
  for chunk in chunks {
    conn.write(chunk)
    @async.sleep(5)
  }
  conn.close()
}

///|
fn shape(event : @http_client.SseEvent) -> (String?, String?, String) {
  (event.id, event.event, event.data)
}

///|
async fn drain(
  client : @http_client.SseClient,
  want : Int32,
) -> Array[@http_client.SseEvent] {
  let seen = []
  for ;; {
    for event in client.poll() {
      seen.push(event)
    }
    if seen.length() >= want || !client.active() {
      return seen
    }
    @async.sleep(5)
  }
}

///|
async test "SseClient frames events across chunk splits and ignores heartbeats" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      // The third chunk ends inside the three bytes of 好, and the first ends
      // inside the value of a data line.
      tasks.spawn_bg(no_wait=true, () => {
        serve(server, [
          b":heartbeat\n\nid: 7\nevent: tick\ndata: a", b"b\n\n", b"data: \xe4\xbd\xa0\xe5\xa5",
          b"\xbd\ndata: second\n\n",
        ])
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      let events = drain(client, 2)
      assert_eq(events.length(), 2)
      assert_eq(shape(events[0]), (Some("7"), Some("tick"), "ab"))
      assert_eq(shape(events[1]), (None, None, "你好\nsecond"))
      assert_eq(client.last_event_id(), Some("7"))
      assert_false(client.take_overflowed())
    })
  })
}

///|
async test "SseClient reports HTTP 401 without reading a body" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        serve(server, [b"data: leaked\n\n"], status="401 Unauthorized")
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(
        url="http://\{address}/events",
        headers=[("Authorization", "Bearer x")],
        last_event_id="9",
      )
      for ;; {
        if client.state() is Closed(_) {
          break
        }
        @async.sleep(5)
      }
      assert_eq(client.state(), Closed("HTTP 401"))
      assert_eq(client.poll().length(), 0)
      assert_eq(client.last_event_id(), Some("9"))
    })
  })
}

///|
async test "SseClient drops an oversized frame and flags the gap" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      let huge = Bytes::make(70 * 1024, b'x')
      tasks.spawn_bg(no_wait=true, () => {
        serve(server, [b"data: ", huge, b"\n\ndata: after\n\n"])
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      let events = drain(client, 1)
      assert_eq(events.map(shape), [(None, None, "after")])
      assert_true(client.take_overflowed())
      assert_false(client.take_overflowed())
    })
  })
}

///|
async test "SseClient rejects header injection and frees every stream" {
  let client = @http_client.SseClient::new()
  client.connect(url="http://127.0.0.1:1/events", headers=[
    ("X-Trace", "a\r\nX-Admin: 1"),
  ])
  assert_eq(client.state(), Closed("Invalid header"))
  client.dispose()
  for _ in 0..<100 {
    if live_streams() == 0 {
      break
    }
    @async.sleep(20)
  }
  assert_eq(live_streams(), 0)
}

///|
async test "SseClient sends Last-Event-ID and bounds a burst at 64 events" {
  @async.with_task_group(tasks => {
    @async.with_timeout(10000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        let conn = server.accept()
        let request = conn
          .read_until(b"\r\n\r\n", include_delimiter=true)
          .unwrap()
        let text = @utf8.decode_lossy(request)
        conn.write(
          @utf8.encode(
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n",
          ),
        )
        let resumed = if text.contains("Last-Event-ID: 42\r\n") {
          "yes"
        } else {
          "no"
        }
        conn.write(@utf8.encode("data: \{resumed}\n\n"))
        for i in 0..<200 {
          conn.write(@utf8.encode("id: \{i}\ndata: burst \{i}\n\n"))
        }
        @async.sleep(400)
        conn.close()
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events", last_event_id="42")
      // Deliberately never polled while the burst arrives, so the ring fills.
      @async.sleep(300)
      let events = client.poll()
      assert_true(events.length() <= 64)
      assert_eq(shape(events[0]), (None, None, "yes"))
      assert_true(client.take_overflowed())
    })
  })
}
