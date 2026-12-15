///|
async fn write_sse_head(
  conn : @socket.Tcp,
  status~ : String = "200 OK",
) -> Unit {
  conn.write(
    @utf8.encode(
      "HTTP/1.1 \{status}\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n",
    ),
  )
}

///|
async fn serve(
  server : @socket.TcpServer,
  chunks : Array[Bytes],
  status~ : String = "200 OK",
) -> Unit {
  let conn = server.accept()
  defer conn.close()
  ignore(conn.read_until(b"\r\n\r\n", include_delimiter=true))
  write_sse_head(conn, status~)
  for chunk in chunks {
    conn.write(chunk)
    @async.sleep(5)
  }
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
    let active = client.active()
    for event in client.poll() {
      seen.push(event)
    }
    if seen.length() >= want || !active {
      return seen
    }
    @async.sleep(5)
  }
}

///|
async fn wait_for_closed(client : @http_client.SseClient) -> Unit {
  while !(client.state() is Closed(_)) {
    @async.sleep(5)
  }
}

///|
async fn wait_for_open(client : @http_client.SseClient) -> Unit {
  while client.state() is Connecting {
    @async.sleep(5)
  }
  assert_eq(client.state(), Open)
}

///|
async test "SseClient frames events across chunk splits and ignores heartbeats" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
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
      defer server.close()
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
      wait_for_closed(client)
      assert_eq(client.state(), Closed("HTTP 401"))
      assert_eq(client.poll().length(), 0)
      assert_eq(client.last_event_id(), Some("9"))
    })
  })
}

///|
async test "SseClient sends the last delivered ID on reconnect and clears it on an empty ID" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(tasks => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
      let url = "http://\{server.local_addr()}/events"
      tasks.spawn_bg(() => {
        serve(server, [b"id: checkpoint-7\ndata: first\n\ndata: second\n\n"])
        let conn = server.accept()
        defer conn.close()
        let request = conn.read_until(b"\r\n\r\n", include_delimiter=true)
        assert_true(
          @utf8.decode_lossy(request.unwrap()).contains(
            "\r\nLast-Event-ID: checkpoint-7\r\n",
          ),
        )
        write_sse_head(conn)
        conn.write(b"id:\ndata: reset\n\n")
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url~)
      wait_for_closed(client)
      assert_eq(client.state(), Closed("EOF"))
      assert_eq(client.poll().map(shape), [
        (Some("checkpoint-7"), None, "first"),
        (None, None, "second"),
      ])
      let resume_id = client.last_event_id()
      assert_eq(resume_id, Some("checkpoint-7"))

      client.connect(url~, last_event_id?=resume_id)
      assert_eq(client.last_event_id(), Some("checkpoint-7"))
      wait_for_closed(client)
      assert_eq(client.poll().map(shape), [(Some(""), None, "reset")])
      assert_eq(client.last_event_id(), None)
    })
  })
}

///|
async test "SseClient reports EOF with completed events still queued" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        serve(server, [
          b"data: queued first\n\ndata: queued second\n\ndata: incomplete\n",
        ])
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      wait_for_closed(client)
      assert_eq(client.state(), Closed("EOF"))
      assert_eq(client.poll().map(shape), [
        (None, None, "queued first"),
        (None, None, "queued second"),
      ])
      assert_eq(client.poll().length(), 0)
    })
  })
}

///|
async test "SseClient disconnects and disposes idle open streams promptly without leaks" {
  @async.with_timeout(10000, () => {
    @async.with_task_group(tasks => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
      let url = "http://\{server.local_addr()}/events"
      // Each connection reports the moment libcurl actually hangs up, which is
      // the teardown a global stream count cannot observe while peer tests run.
      let hung_up = @async.Semaphore(2, initial_value=0)
      tasks.spawn_bg(() => {
        for _ in 0..<2 {
          let conn = server.accept()
          defer conn.close()
          assert_true(conn.read_until(b"\r\n\r\n") is Some(_))
          write_sse_head(conn)
          // Leave the body idle until libcurl closes the socket.
          assert_true(conn.read() is None)
          hung_up.release()
        }
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url~)
      wait_for_open(client)
      let start = @bench.monotonic_clock_start()
      client.disconnect()
      let elapsed_us = @bench.monotonic_clock_end(start)
      assert_true(
        elapsed_us < 50_000.0,
        msg="disconnect took \{elapsed_us} µs",
      )
      assert_eq(client.state(), Idle)
      hung_up.acquire()
      client.disconnect()
      assert_eq(client.state(), Idle)

      client.connect(url~)
      wait_for_open(client)
      let start = @bench.monotonic_clock_start()
      client.dispose()
      let elapsed_us = @bench.monotonic_clock_end(start)
      assert_true(elapsed_us < 50_000.0, msg="dispose took \{elapsed_us} µs")
      assert_eq(client.state(), Idle)
      hung_up.acquire()
      client.dispose()
      assert_eq(client.state(), Idle)
      client.connect(url~)
      assert_eq(client.state(), Idle)
    })
  })
}

///|
async test "SseClient parses empty fields and split CRLF and ignores unknown fields" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        serve(server, [
          b"event: replaced\r\nevent:\r", b"\nretry: 1000\r\nunknown: ignored\r\ndata\r",
          b"\ndata: after split\r\n\r", b"\ndata: after\r\n\r\n",
        ])
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      wait_for_closed(client)
      assert_eq(client.poll().map(shape), [
        (None, None, "\nafter split"),
        (None, None, "after"),
      ])
    })
  })
}

///|
async test "SseClient drops an oversized frame and flags the gap" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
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
  @async.with_task_group(_ => {
    @async.with_timeout(5000, () => {
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://127.0.0.1:1/events", headers=[
        ("X-Trace", "a\r\nX-Admin: 1"),
      ])
      assert_eq(client.state(), Closed("Invalid header"))
      client.dispose()
      assert_eq(client.state(), Idle)
    })
  })
}

///|
async test "SseClient sends Last-Event-ID and bounds a burst at 64 events" {
  @async.with_task_group(tasks => {
    @async.with_timeout(10000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer server.close()
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        let conn = server.accept()
        defer conn.close()
        let request = conn
          .read_until(b"\r\n\r\n", include_delimiter=true)
          .unwrap()
        let text = @utf8.decode_lossy(request)
        write_sse_head(conn)
        let resumed = if text.contains("Last-Event-ID: 42\r\n") {
          "yes"
        } else {
          "no"
        }
        conn.write(@utf8.encode("data: \{resumed}\n\n"))
        for i in 0..<200 {
          conn.write(@utf8.encode("id: \{i}\ndata: burst \{i}\n\n"))
        }
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events", last_event_id="42")
      // Wait for the whole burst before draining the ring.
      wait_for_closed(client)
      assert_eq(client.state(), Closed("EOF"))
      let events = client.poll()
      assert_eq(events.length(), 64)
      assert_eq(shape(events[0]), (None, None, "yes"))
      assert_true(client.take_overflowed())
      assert_false(client.take_overflowed())
    })
  })
}
