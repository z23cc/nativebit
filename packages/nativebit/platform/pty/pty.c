#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
#ifndef _WIN32
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <moonbit.h>
#include <signal.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __linux__
#include <pty.h>
#else
#include <util.h>
#endif

enum { transfer_limit = 16384 };

typedef struct {
  int master;
  pid_t child;
  int exit_code;
  int error;
  bool closed;
} Session;

static void close_master(Session *session) {
  if (session->master >= 0) {
    close(session->master);
    session->master = -1;
  }
}

static void reap(Session *session, int options) {
  if (session->child <= 0) return;
  int status;
  pid_t result;
  do {
    result = waitpid(session->child, &status, options);
  } while (result < 0 && errno == EINTR);

  if (result > 0) {
    session->exit_code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
    session->child = -1;
  } else if (result < 0 && errno == ECHILD) {
    session->exit_code = 255;
    session->child = -1;
  }
}

static void close_session(void *payload) {
  Session *session = payload;
  if (session->closed) return;
  session->closed = true;

  if (session->master >= 0) {
    pid_t foreground = tcgetpgrp(session->master);
    if (foreground > 0 && foreground != session->child) {
      kill(-foreground, SIGHUP);
    }
  }
  if (session->child > 0) {
    kill(-session->child, SIGHUP);
    kill(session->child, SIGKILL);
  }
  close_master(session);
  reap(session, 0);
}

static void run_shell(char *home, int fd_limit) {
  // After fork, stay within async-signal-safe operations until exec.
#ifdef __linux__
  if (close_range(3, ~0U, 0) < 0)
#endif
  for (int fd = STDERR_FILENO + 1; fd < fd_limit; ++fd) close(fd);
  struct sigaction action = { .sa_handler = SIG_DFL };
  sigemptyset(&action.sa_mask);
  for (int sig = 1; sig < NSIG; ++sig) sigaction(sig, &action, NULL);
  sigset_t mask;
  sigemptyset(&mask);
  sigprocmask(SIG_SETMASK, &mask, NULL);

  char *const args[] = { "sh", "-i", NULL };
  char *const env[] = {
    "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "TERM=ansi",
#ifdef __linux__
    "LANG=C.UTF-8",
#else
    "LANG=en_US.UTF-8",
#endif
    "ENV=/dev/null", "INPUTRC=/dev/null", "HISTFILE=/dev/null", "PS1=$ ",
    home, NULL,
  };
  execve("/bin/sh", args, env);
  const char message[] = "Could not execute /bin/sh\r\n";
  ssize_t ignored = write(STDERR_FILENO, message, sizeof(message) - 1);
  (void)ignored;
  _exit(127);
}

MOONBIT_FFI_EXPORT void *nb_pty_open(int32_t rows, int32_t columns) {
  Session *session = moonbit_make_external_object(close_session, sizeof(Session));
  *session = (Session){ .master = -1, .child = -1, .exit_code = 255 };

  const char *inherited_home = getenv("HOME");
  char home[5 + PATH_MAX] = "HOME=/";
  if (inherited_home && inherited_home[0] == '/' &&
      strlen(inherited_home) < sizeof(home) - 5) {
    strcpy(home + 5, inherited_home);
  }
  const int fd_limit = getdtablesize();
  struct winsize size = {
    .ws_row = (unsigned short)rows, .ws_col = (unsigned short)columns,
  };
  int master;
  pid_t child = forkpty(&master, NULL, NULL, &size);
  if (child == 0) run_shell(home, fd_limit);
  if (child < 0) {
    session->error = errno;
    return session;
  }

  session->master = master;
  session->child = child;
  if (fcntl(master, F_SETFD, FD_CLOEXEC) < 0 ||
      fcntl(master, F_SETFL, O_NONBLOCK) < 0) {
    session->error = errno;
    close_session(session);
  }
  return session;
}

MOONBIT_FFI_EXPORT int32_t nb_pty_last_error(Session *session) {
  return session->error;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_pty_read(Session *session, int32_t limit) {
  session->error = 0;
  if (session->master < 0) return moonbit_make_bytes_raw(0);
  unsigned char buffer[transfer_limit];
  ssize_t count;
  do {
    count = read(session->master, buffer, (size_t)limit);
  } while (count < 0 && errno == EINTR);
  if (count > 0) {
    moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)count);
    memcpy(bytes, buffer, (size_t)count);
    return bytes;
  }

  // BSD PTYs can report EIO instead of a zero-length read when the slave closes.
  if (count == 0 || errno == EIO) {
    close_master(session);
  } else if (errno != EAGAIN && errno != EWOULDBLOCK) {
    session->error = errno;
  }
  return moonbit_make_bytes_raw(0);
}

MOONBIT_FFI_EXPORT int32_t nb_pty_write(
    Session *session, moonbit_bytes_t bytes, int32_t offset) {
  if (session->master < 0) return -1;
  size_t length = Moonbit_array_length(bytes) - (size_t)offset;
  if (length == 0) return 0;
  if (length > transfer_limit) length = transfer_limit;
  ssize_t count;
  do {
    count = write(session->master, bytes + offset, length);
  } while (count < 0 && errno == EINTR);
  if (count >= 0) return (int32_t)count;
  if (errno == EAGAIN || errno == EWOULDBLOCK) return 0;
  return -1 - errno;
}

MOONBIT_FFI_EXPORT int32_t nb_pty_resize(Session *session, int32_t rows, int32_t columns) {
  if (session->master < 0) return EBADF;
  struct winsize size = {
    .ws_row = (unsigned short)rows, .ws_col = (unsigned short)columns,
  };
  int result;
  do {
    result = ioctl(session->master, TIOCSWINSZ, &size);
  } while (result < 0 && errno == EINTR);
  return result == 0 ? 0 : errno;
}

MOONBIT_FFI_EXPORT int64_t nb_pty_status(Session *session) {
  if (session->closed) return -3;
  reap(session, WNOHANG);
  if (session->child > 0 && session->master >= 0) return -1;
  if (session->child > 0 || session->master >= 0) return -2;
  return session->exit_code;
}

MOONBIT_FFI_EXPORT void nb_pty_close(Session *session) {
  close_session(session);
}
#endif
