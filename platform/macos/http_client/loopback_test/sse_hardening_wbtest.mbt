// Regressions for the review findings: proxy tunnels, heartbeat liveness,
// byte-order marks, id-only frames, the overflow latch and content types.

///|
/// Shortens the next stream's idle deadline. Set it, connect and reset it with
/// no suspension in between: the value is copied inside nb_sse_start, so a
/// cooperatively scheduled peer test never observes it.
extern "c" fn set_test_idle_ms(value : Int32) -> Unit = "nb_sse_test_idle_ms"

///|
extern "c" fn set_test_tunnel_port(value : Int32) -> Unit = "nb_sse_test_tunnel_port"

///|
async fn accept_request(server : @socket.TcpServer) -> @socket.Tcp {
  let conn = server.accept()
  ignore(conn.read_until(b"\r\n\r\n", include_delimiter=true))
  conn
}

///|
/// Serves one stream whose Content-Type and status the caller chooses.
async fn serve_typed(
  server : @socket.TcpServer,
  chunks : Array[Bytes],
  status~ : String = "200 OK",
  content_type~ : String = "text/event-stream",
) -> Unit {
  let conn = accept_request(server)
  defer conn.close()
  conn.write(
    @utf8.encode(
      "HTTP/1.1 \{status}\r\nContent-Type: \{content_type}\r\nConnection: close\r\n\r\n",
    ),
  )
  for chunk in chunks {
    conn.write(chunk)
    @async.sleep(5)
  }
}

///|
async test "SseClient stays Connecting through a proxy CONNECT 200" {
  @async.with_task_group(tasks => {
    @async.with_timeout(10000, () => {
      let proxy = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let tunnelled = @async.Semaphore(1, initial_value=0)
      let proceed = @async.Semaphore(1, initial_value=0)
      tasks.spawn_bg(no_wait=true, () => {
        let conn = proxy.accept()
        defer conn.close()
        // The proxy's own 200 must not reach the stream's header parser.
        ignore(conn.read_until(b"\r\n\r\n", include_delimiter=true))
        conn.write(@utf8.encode("HTTP/1.1 200 Connection established\r\n\r\n"))
        ignore(conn.read_until(b"\r\n\r\n", include_delimiter=true))
        tunnelled.release()
        proceed.acquire()
        conn.write(
          @utf8.encode(
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n",
          ),
        )
        conn.write(b"data: via-proxy\n\n")
        @async.sleep(50)
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      set_test_tunnel_port(proxy.local_addr().port.to_int())
      client.connect(url="http://127.0.0.1:1/events")
      set_test_tunnel_port(0)
      // The tunnelled GET proves libcurl already consumed the CONNECT response.
      tunnelled.acquire()
      assert_eq(client.state(), Connecting)
      proceed.release()
      let events = drain(client, 1)
      assert_eq(events.map(shape), [(None, None, "via-proxy")])
    })
  })
}

///|
async test "SseClient closes a silent stream on the idle deadline" {
  @async.with_task_group(tasks => {
    @async.with_timeout(10000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        let conn = accept_request(server)
        defer conn.close()
        write_sse_head(conn)
        @async.sleep(8000) // Silent: only the idle deadline can end this.
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      set_test_idle_ms(1000)
      client.connect(url="http://\{address}/events")
      set_test_idle_ms(0)
      wait_for_closed(client)
      assert_eq(client.state(), Closed("Idle timeout"))
    })
  })
}

///|
async test "SseClient keeps a heartbeat-only stream open past the deadline" {
  @async.with_task_group(tasks => {
    @async.with_timeout(10000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        let conn = accept_request(server)
        defer conn.close()
        write_sse_head(conn)
        // Three bytes every 200ms: far below any byte-rate floor, yet alive.
        for _ in 0..<20 {
          conn.write(b":\n\n")
          @async.sleep(200)
        }
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      set_test_idle_ms(1000)
      client.connect(url="http://\{address}/events")
      set_test_idle_ms(0)
      wait_for_open(client)
      for _ in 0..<60 {
        @async.sleep(50)
        assert_eq(client.state(), Open)
      }
    })
  })
}

///|
async test "SseClient strips a byte-order mark split across chunks" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        serve_typed(server, [b"\xef\xbb", b"\xbfid: 1\ndata: x\n\n"])
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      let events = drain(client, 1)
      assert_eq(events.map(shape), [(Some("1"), None, "x")])
      assert_eq(client.last_event_id(), Some("1"))
    })
  })
}

///|
async test "SseClient replays a prefix that is not a byte-order mark" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      // The third byte breaks the mark, so the held bytes form an unknown field
      // instead of being swallowed with the line they belong to.
      tasks.spawn_bg(no_wait=true, () => {
        serve_typed(server, [b"\xef\xbb", b"\ndata: z\n\n"])
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      let events = drain(client, 1)
      assert_eq(events.map(shape), [(None, None, "z")])
    })
  })
}

///|
async test "SseClient advances and clears the resume point on id-only frames" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        serve_typed(server, [
          b"id: 7\n\n", b"id:\n\n", b"id: 9\n\ndata: done\n\n",
        ])
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      wait_for_open(client)
      // The first frame carries no data, so it moves the cursor silently.
      for ;; {
        if client.poll().length() > 0 || client.last_event_id() is Some("7") {
          break
        }
        @async.sleep(5)
      }
      assert_eq(client.last_event_id(), Some("7"))
      wait_for_closed(client)
      let events = drain(client, 1)
      assert_eq(events.map(shape), [(None, None, "done")])
      assert_eq(client.last_event_id(), Some("9"))
      assert_false(client.take_overflowed())
    })
  })
}

///|
async test "SseClient merges a burst of id-only frames without overflowing" {
  @async.with_task_group(tasks => {
    @async.with_timeout(10000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        let conn = accept_request(server)
        defer conn.close()
        write_sse_head(conn)
        for i in 0..<200 {
          conn.write(@utf8.encode("id: \{i}\n\n"))
        }
        @async.sleep(100)
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      wait_for_closed(client)
      // 200 consecutive cursors collapse onto one slot, so nothing is dropped.
      assert_eq(client.poll().length(), 0)
      assert_eq(client.last_event_id(), Some("199"))
      assert_false(client.take_overflowed())
    })
  })
}

///|
async test "SseClient keeps the overflow latch across a disconnect" {
  @async.with_task_group(tasks => {
    @async.with_timeout(10000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        let conn = accept_request(server)
        defer conn.close()
        write_sse_head(conn)
        for i in 0..<200 {
          conn.write(@utf8.encode("data: burst \{i}\n\n"))
        }
        @async.sleep(100)
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      wait_for_closed(client)
      // Never polled, so the flag only exists inside the handle being released.
      client.disconnect()
      assert_eq(client.state(), Idle)
      assert_true(client.take_overflowed())
      assert_false(client.take_overflowed())
    })
  })
}

///|
async test "SseClient rejects a 200 that is not an event stream" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        serve_typed(server, [b"data: leaked\n\n"], content_type="text/plain")
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      wait_for_closed(client)
      assert_eq(client.state(), Closed("Unexpected Content-Type"))
      assert_eq(client.poll().length(), 0)
    })
  })
}

///|
async test "SseClient accepts a parameterised event stream content type" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        serve_typed(
          server,
          [b"data: ok\n\n"],
          content_type="TEXT/Event-Stream; charset=utf-8",
        )
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      let events = drain(client, 1)
      assert_eq(events.map(shape), [(None, None, "ok")])
    })
  })
}

///|
async test "SseClient refuses a 101 protocol switch" {
  @async.with_task_group(tasks => {
    @async.with_timeout(5000, () => {
      let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        let conn = accept_request(server)
        defer conn.close()
        conn.write(
          @utf8.encode(
            "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\n",
          ),
        )
        @async.sleep(50)
      })
      let client = @http_client.SseClient::new()
      defer client.dispose()
      client.connect(url="http://\{address}/events")
      wait_for_closed(client)
      assert_eq(client.state(), Closed("HTTP 101"))
    })
  })
}

///|
async test "SseClient clears the resume point when connect rejects an argument" {
  let client = @http_client.SseClient::new()
  defer client.dispose()
  client.connect(url="http://127.0.0.1:1/events", last_event_id="5")
  assert_eq(client.last_event_id(), Some("5"))
  client.connect(url="http://127.0.0.1:1/events", headers=[
    ("X-Trace", "a\r\nX-Admin: 1"),
  ])
  assert_eq(client.state(), Closed("Invalid header"))
  assert_eq(client.last_event_id(), None)
}
