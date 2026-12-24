///|
extern "C" fn pause_for_child(microseconds : UInt32) -> Int32 = "usleep"

///|
fn write_shell_command(
  session : @pty.Session,
  command : Bytes,
  offset~ : Int32 = 0,
) -> Unit raise {
  let mut next = offset
  for _ in 0..<500 {
    let written = session.write(command, offset=next)
    assert_true(written >= 0 && written <= command.length() - next)
    next += written
    if next == command.length() {
      return
    }
    ignore(pause_for_child(10_000U))
  }
  fail("timed out writing a command to the PTY")
}

///|
fn read_shell_output(
  session : @pty.Session,
  output : StringBuilder,
) -> Unit raise {
  let chunk = session.read(max_bytes=32)
  assert_true(chunk.length() <= 32)
  for byte in chunk {
    output.write_char(byte.to_char())
  }
}

///|
fn expect_shell_output(
  session : @pty.Session,
  output : StringBuilder,
  expected : String,
) -> Unit raise {
  for _ in 0..<500 {
    read_shell_output(session, output)
    if output.to_string().contains(expected) {
      return
    }
    ignore(pause_for_child(10_000U))
  }
  fail("timed out waiting for \{expected} in PTY output: \{output.to_string()}")
}

///|
test "local PTY runs commands and reports initial and resized dimensions" {
  let session = @pty.Session::start(13, 37)
  defer session.close()
  assert_true(session.status() is @pty.Status::Running)
  let output = StringBuilder()
  // Split each marker in the command so terminal echo cannot satisfy the check.
  // The shell can print a job-control warning before the size, so match each line.
  write_shell_command(session, b"printf 'NB_%s\\n' READY; /bin/stty size\n")
  expect_shell_output(session, output, "NB_READY\r\n")
  expect_shell_output(session, output, "\r\n13 37\r\n")

  session.resize(29, 61)
  write_shell_command(
    session,
    b"exit 99\nprintf 'NB_%s\\n' SIZE; /bin/stty size\n",
    offset=b"exit 99\n".length(),
  )
  expect_shell_output(session, output, "NB_SIZE\r\n")
  expect_shell_output(session, output, "\r\n29 61\r\n")
}

///|
test "local PTY drains unread output before reporting the child's exit code" {
  let session = @pty.Session::start(12, 40)
  defer session.close()
  // exec avoids an interactive exit message after the marker. Darwin can wait
  // for the master to read the trailing output before it lets the child exit.
  write_shell_command(
    session, b"exec /bin/sh -c 'printf \"NB_%s\\n\" BEFORE_EXIT; exit 23'\n",
  )

  let output = StringBuilder()
  expect_shell_output(session, output, "NB_BEFORE_EXIT\r\n")
  for _ in 0..<500 {
    if session.status() is @pty.Status::Draining {
      break
    }
    ignore(pause_for_child(10_000U))
  }
  assert_true(session.status() is @pty.Status::Draining)

  for _ in 0..<500 {
    read_shell_output(session, output)
    if session.status() is @pty.Status::Exited(_) {
      break
    }
    ignore(pause_for_child(10_000U))
  }
  assert_true(session.status() is @pty.Status::Exited(23))
}

///|
test "local PTY closes a live session repeatedly without creating a window" {
  let session = @pty.Session::start(12, 40)
  defer session.close()
  assert_true(session.status() is @pty.Status::Running)
  session.close()
  assert_true(session.status() is @pty.Status::Closed)
  session.close()
  assert_true(session.status() is @pty.Status::Closed)
}
