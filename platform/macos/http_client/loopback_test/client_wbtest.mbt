///|
async fn reply(conn : @wire_http.ServerConnection, body : String) -> Unit {
  conn.send_response(200, "OK")
  conn.text.write(body)
  conn.end_response()
  conn.close()
}

///|
async fn next_response(
  client : @http_client.ClientGroup,
  pending : Array[(Int32, @http.Request)],
) -> (Int32, @http.Response) {
  for ;; {
    match client.poll(pending) {
      Some((ticket, Ok(response))) => return (ticket, response)
      Some((ticket, Err(reason))) => fail("Ticket \{ticket} failed: \{reason}")
      None => @async.sleep(5)
    }
  }
}

///|
async test "ClientGroup sends five HTTP methods and explicit empty payloads to loopback" {
  @async.with_task_group <| tasks => {
    @async.with_timeout(5000) <| () => {
      let server = @wire_http.Server(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      tasks.spawn_bg(no_wait=true, () => {
        server.run_forever(allow_failure=false, (request, conn) => {
          let content_type = request.headers
            .get(@wire_http.CaseInsensitiveString("content-type"))
            .unwrap_or("-")
          let content_length = request.headers
            .get(@wire_http.CaseInsensitiveString("content-length"))
            .unwrap_or("-")
          let body = conn.text.read_all()
          reply(
            conn,
            "\{request.meth} \{request.path}\n\{content_type}\n\{content_length}\n\{body}",
          )
        })
      })

      let custom_header = "Content-Type: application/vnd.api+json"
      let json_header = "application/json"
      let cases : Array[(@http.Method, String, String, String, String, String)] = [
        (@http.Method::get(), "GET", "", "", "-", "-"),
        (@http.Method::post(), "POST", "{}", "", json_header, "2"),
        (
          @http.Method::put(),
          "PUT",
          "{\"x\":1}",
          custom_header,
          "application/vnd.api+json",
          "7",
        ),
        (
          @http.Method::patch(),
          "PATCH",
          "\"你好🙂\"",
          "",
          json_header,
          "12",
        ),
        (@http.Method::delete(), "DELETE", "", "", "-", "-"),
        (@http.Method::post(), "POST", "", "", json_header, "0"),
        (@http.Method::put(), "PUT", "", "", json_header, "0"),
        (@http.Method::patch(), "PATCH", "", "", json_header, "0"),
      ]
      let expected : Map[Int32, String] = Map([])
      let pending = cases.mapi((index, entry) => {
        let (verb, wire_verb, body, headers, content_type, content_length) = entry
        let ticket = index + 1
        let path = "/requests/\{ticket}"
        expected[ticket] = "\{wire_verb} \{path}\n\{content_type}\n\{content_length}\n\{body}"
        (
          ticket,
          @http.Request::new(verb, "http://\{address}\{path}", headers~, body~).unwrap(),
        )
      })
      let client = @http_client.ClientGroup::new(3)
      defer client.dispose()
      for _ in cases {
        let (ticket, response) = next_response(client, pending)
        guard expected.get(ticket) is Some(echo) else {
          fail("Unexpected or repeated ticket \{ticket}")
        }
        assert_eq(response.status(), 200)
        assert_eq(response.body(), echo)
        assert_true(response.elapsed_ms() >= 0)
        expected.remove(ticket)
      }
      assert_false(client.active())
    }
  }
}

///|
async test "ClientGroup cancels one in-flight loopback connection and retains its peer" {
  @async.with_task_group <| tasks => {
    @async.with_timeout(5000) <| () => {
      let server = @wire_http.Server(@socket.Addr::parse("127.0.0.1:0"))
      let address = server.local_addr()
      let accepted = @async.Semaphore(2, initial_value=0)
      let cancelled = @async.Semaphore(1, initial_value=0)
      let respond = @async.Semaphore(1, initial_value=0)
      let mut kept = false
      tasks.spawn_bg(no_wait=true, () => {
        server.run_forever(allow_failure=false, (request, conn) => {
          match request.path {
            "/cancel" => {
              // Withhold the response and observe the client closing its socket.
              conn.enter_passthrough_mode()
              accepted.release()
              assert_true(conn.read() is None)
              conn.close()
              cancelled.release()
            }
            "/keep" => {
              assert_false(kept)
              kept = true
              accepted.release()
              respond.acquire()
              reply(conn, "kept")
            }
            path => fail("Unexpected request \{path}")
          }
        })
      })

      let client = @http_client.ClientGroup::new(2)
      defer client.dispose()
      let cancel = @http.Request::new(
        @http.Method::get(),
        "http://\{address}/cancel",
      ).unwrap()
      let keep = @http.Request::new(
        @http.Method::get(),
        "http://\{address}/keep",
      ).unwrap()
      assert_true(client.poll([(1, cancel), (2, keep)]) is None)
      // Neither connection can finish before both have reached the server.
      accepted.acquire()
      accepted.acquire()
      let remaining = [(2, keep)]
      assert_true(client.poll(remaining) is None)
      assert_true(client.active())
      cancelled.acquire()
      respond.release()
      let (ticket, response) = next_response(client, remaining)
      assert_eq(ticket, 2)
      assert_eq(response.status(), 200)
      assert_eq(response.body(), "kept")
      assert_true(client.poll(remaining) is None)
      assert_false(client.active())
    }
  }
}
