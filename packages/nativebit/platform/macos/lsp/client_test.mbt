///|
extern "C" fn pause_for_server(microseconds : UInt32) -> Int32 = "usleep"

///|
fn start_fixture() -> @lsp.Client raise {
  let root = "packages/nativebit/platform/macos/lsp"
  let executable = @env.current_dir().unwrap() +
    "/" +
    root +
    "/stdio_fixture.py"
  guard @lsp.Client::start(executable, root) is Some(client) else {
    fail("could not start the stdio fixture")
  }
  return client
}

///|
fn next_body(client : @lsp.Client) -> String raise {
  for _ in 0..<500 {
    if client.poll() is Some(body) {
      return body
    }
    assert_true(client.alive())
    ignore(pause_for_server(10_000U))
  }
  fail("timed out waiting for an LSP frame")
}

///|
test "LSP queues UTF-8 frames and polls split and adjacent replies in order" {
  let client = start_fixture()
  defer client.close()
  assert_true(client.alive())
  assert_true(client.poll() is None)
  let first = "{\"jsonrpc\":\"2.0\",\"method\":\"你好🌍\"}"
  let second = "{\"jsonrpc\":\"2.0\",\"method\":\"界" +
    "x".repeat(256 * 1024) +
    "\"}"
  let third = "{\"jsonrpc\":\"2.0\",\"method\":\"done\"}"
  assert_true(client.send(first))
  assert_true(client.send(second))
  assert_eq(next_body(client), first)
  // The server waits for the third request midway through the UTF-8 bytes of 界.
  assert_true(client.poll() is None)
  assert_true(client.send(third))
  assert_eq(next_body(client), second)
  assert_eq(next_body(client), third)
  assert_true(client.poll() is None)
  client.close()
  client.close()
  assert_false(client.alive())
  assert_false(client.send(first))
  assert_true(client.poll() is None)
}

///|
test "LSP rejects outgoing bodies over eight MiB by UTF-8 byte length" {
  let client = start_fixture()
  defer client.close()
  let body = "{\"method\":\"" + "é".repeat(4 * 1024 * 1024) + "\"}"
  assert_false(client.send(body))
}

///|
test "LSP closes on malformed or oversized lengths without waiting for a body" {
  for scenario in ["malformed", "oversized"] {
    let client = start_fixture()
    defer client.close()
    assert_true(client.send("{\"jsonrpc\":\"2.0\",\"method\":\"\{scenario}\"}"))
    for _ in 0..<500 {
      assert_true(client.poll() is None)
      if !client.alive() {
        break
      }
      ignore(pause_for_server(10_000U))
    }
    assert_false(client.alive())
  }
}

///|
test "LSP requires an absolute executable path" {
  let path = "packages/nativebit/platform/macos/lsp/stdio_fixture.py"
  if @lsp.Client::start(path, ".") is Some(client) {
    client.close()
    fail("accepted a relative executable path")
  }
}
