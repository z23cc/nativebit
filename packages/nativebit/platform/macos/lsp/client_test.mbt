///|
extern "C" fn pause_for_server(microseconds : UInt32) -> Int32 = "usleep"

///|
// ZIP extraction does not preserve executable bits. Never change the installed SDK.
async fn start_fixture(root : String) -> @lsp.Client {
  let executable = root + "/stdio_fixture.py"
  let source = @fs.read_binary(
    "packages/nativebit/platform/macos/lsp/stdio_fixture.py",
  )
  @fs.write_binary(executable, source, permission=0o700)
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
async test "LSP queues UTF-8 frames and polls split and adjacent replies in order" {
  let root = @fs.tmpdir(prefix="nativebit-lsp")
  defer @fs.remove(root, recursive=true)
  let client = start_fixture(root)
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
async test "LSP rejects outgoing bodies over eight MiB by UTF-8 byte length" {
  let root = @fs.tmpdir(prefix="nativebit-lsp")
  defer @fs.remove(root, recursive=true)
  let client = start_fixture(root)
  defer client.close()
  let body = "{\"method\":\"" + "é".repeat(4 * 1024 * 1024) + "\"}"
  assert_false(client.send(body))
}

///|
async test "LSP closes on malformed or oversized lengths without waiting for a body" {
  for scenario in ["malformed", "oversized"] {
    let root = @fs.tmpdir(prefix="nativebit-lsp")
    defer @fs.remove(root, recursive=true)
    let client = start_fixture(root)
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

///|
extern "C" fn check_pid(pid : Int32, sig : Int32) -> Int32 = "kill"

///|
async test "scope disposal kills the group and retracts already posted output" {
  let root = @fs.tmpdir(prefix="nativebit-process")
  defer @fs.remove(root, recursive=true)
  let executable = root + "/tree.py"
  @fs.write_binary(
    executable,
    b"#!/usr/bin/python3\nimport os, time\npid = os.fork()\nif pid:\n    with open('ids','wb') as f: f.write(os.getpid().to_bytes(4,'little')+pid.to_bytes(4,'little'))\n    print('ready',flush=True)\ntime.sleep(15)\n",
    permission=0o700,
  )
  let scope = @signal.Scope::root(@signal.Graph::new())
  let posted : Array[() -> Unit] = []
  let bus = @desktop.Desktop::new(f => posted.push(f))
  let (drain, close) = bus.attach(0L)
  defer close()
  defer scope.dispose()
  let mut seen = false
  guard @native.processes(bus).spawn(
      scope,
      executable,
      [],
      _ => seen = true,
      max_bytes=4096L,
      cwd=root,
    )
    is Ok(child) else {
    fail("spawn failed")
  }
  for _ in 0..<500 {
    drain()
    if !posted.is_empty() {
      break
    }
    ignore(pause_for_server(10000U))
  }
  assert_false(posted.is_empty())
  let data = @fs.read_binary(root + "/ids")
  let ids = [0, 4].map(i => {
    data[i].to_int() +
    256 *
    (
      data[i + 1].to_int() +
      256 * (data[i + 2].to_int() + 256 * data[i + 3].to_int())
    )
  })
  assert_eq(ids.length(), 2)
  for pid in ids {
    assert_true(pid > 0 && check_pid(pid, 0) == 0)
  }
  scope.dispose()
  assert_false((child.write)(b"x"))
  for f in posted {
    f()
  }
  assert_false(seen)
  for _ in 0..<200 {
    if ids.all(pid => check_pid(pid, 0) != 0) {
      return
    }
    ignore(pause_for_server(10000U))
  }
  fail("process group survived disposal")
}

///|
async test "checking readiness twice does not consume a pending LSP event" {
  let root = @fs.tmpdir(prefix="nativebit-ready")
  defer @fs.remove(root, recursive=true)
  let executable = root + "/quiet.py"
  @fs.write_binary(
    executable,
    b"#!/usr/bin/python3\nimport time\ntime.sleep(15)\n",
    permission=0o700,
  )
  guard @lsp.Client::start(executable, root) is Some(client) else {
    fail("failed to start test peer")
  }
  defer client.close()
  assert_true(client.send("{}"))
  for _ in 0..<500 {
    if client.ready() {
      assert_true(client.ready())
      assert_true(client.poll() is None)
      return
    }
    ignore(pause_for_server(10000U))
  }
  fail("no writable notification")
}

///|
async test "a queued peer exit cannot overtake a readable frame" {
  let root = @fs.tmpdir(prefix="nativebit-ready")
  defer @fs.remove(root, recursive=true)
  let executable = root + "/once.py"
  @fs.write_binary(
    executable,
    b"#!/usr/bin/python3\nimport sys\nsys.stdout.buffer.write(b'Content-Length: 2\\r\\n\\r\\n{}')\n",
    permission=0o700,
  )
  guard @lsp.Client::start(executable, root) is Some(client) else {
    fail("failed to start test peer")
  }
  defer client.close()
  for _ in 0..<500 {
    if client.ready() {
      ignore(pause_for_server(100000U))
      assert_true(client.ready())
      assert_eq(client.poll(), Some("{}"))
      return
    }
    ignore(pause_for_server(10000U))
  }
  fail("no peer output")
}

///|
async test "a 1 MiB frame needs at most 25 empty polls once ready" {
  let root = @fs.tmpdir(prefix="nativebit-frame")
  defer @fs.remove(root, recursive=true)
  let executable = root + "/frame.py"
  @fs.write_binary(
    executable,
    b"#!/usr/bin/python3\nimport sys\nsys.stdout.buffer.write(b'Content-Length: 1048576\\r\\n\\r\\n'+b'x'*1048576)\n",
    permission=0o700,
  )
  guard @lsp.Client::start(executable, root) is Some(client) else {
    fail("failed to start test peer")
  }
  defer client.close()
  let mut empty = 0
  for _ in 0..<1000 {
    if client.ready() {
      if client.poll() is Some(reply) {
        assert_eq(reply.length(), 1048576)
        assert_true(empty <= 25)
        return
      }
      empty += 1
    }
    ignore(pause_for_server(5000U))
  }
  fail("no reply")
}

///|
test "native spawn rejects a relative program synchronously" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  defer scope.dispose()
  let bus = @desktop.Desktop::new(f => f())
  let (_, close) = bus.attach(0L)
  defer close()
  assert_true(
    @native.processes(bus).spawn(scope, "./missing", [], _ => (), max_bytes=0L)
    is Err(Invalid),
  )
}
