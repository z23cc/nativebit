#include <crt_externs.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <moonbit.h>
#include <signal.h>
#include <poll.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

enum { max_body = 8 << 20, max_header = 8192, chunk = 64 << 10 };

typedef struct Frame {
  struct Frame *next;
  size_t length, offset;
  char data[];
} Frame;

typedef struct {
  pid_t pid;
  int fd;
  Frame *head, *tail;
  size_t queued;
  char *input;
  size_t used, capacity, header, body;
} Client;

static void reap(void *context) {
  pid_t pid = (pid_t)(intptr_t)context;
  while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
}

MOONBIT_FFI_EXPORT void nb_lsp_stop(void *payload) {
  Client *c = payload;
  if (c->fd < 0) return;
  // Keep the leader waitable until the group signal, so its PID cannot be reused.
  kill(-c->pid, SIGKILL);
  close(c->fd);
  c->fd = -1;
  dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                   (void *)(intptr_t)c->pid, reap);
  free(c->input);
  while (c->head) {
    Frame *frame = c->head;
    c->head = frame->next;
    free(frame);
  }
}

MOONBIT_FFI_EXPORT int32_t nb_lsp_running(Client *c) {
  if (c->fd < 0) return 0;
  siginfo_t info = {0};
  if (waitid(P_PID, c->pid, &info, WEXITED | WNOHANG | WNOWAIT) == 0)
    return info.si_pid == 0;
  return errno == EINTR;
}

MOONBIT_FFI_EXPORT int32_t nb_lsp_ready(Client *c) {
  if (c->fd < 0) return 0;
  if (c->used && !c->header) {
    for (size_t i = 4; i <= c->used && i <= max_header; i++)
      if (!memcmp(c->input + i - 4, "\r\n\r\n", 4)) return 1;
    if (c->used >= max_header) return 1;
  }
  if (c->header && c->used >= c->header + c->body) return 1;
  struct pollfd fd = {.fd = c->fd, .events = POLLIN | (c->head ? POLLOUT : 0)};
  return poll(&fd, 1, 0) > 0 || !nb_lsp_running(c);
}

static int launch(pid_t *pid, int fd, char *path, char *root) {
  posix_spawnattr_t attr;
  posix_spawn_file_actions_t actions;
  if (posix_spawnattr_init(&attr)) return -1;
  if (posix_spawn_file_actions_init(&actions)) {
    posix_spawnattr_destroy(&attr);
    return -1;
  }
  char *argv[] = {path, "--stdio", NULL};
  int failed =
      posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT) ||
      posix_spawnattr_setpgroup(&attr, 0) ||
#if __MAC_OS_X_VERSION_MIN_REQUIRED >= 260000
      posix_spawn_file_actions_addchdir(&actions, root) ||
#else
      posix_spawn_file_actions_addchdir_np(&actions, root) ||
#endif
      posix_spawn_file_actions_adddup2(&actions, fd, STDIN_FILENO) ||
      posix_spawn_file_actions_adddup2(&actions, fd, STDOUT_FILENO) ||
      posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) ||
      posix_spawn(pid, path, &actions, &attr, argv, *_NSGetEnviron());
  posix_spawn_file_actions_destroy(&actions);
  posix_spawnattr_destroy(&attr);
  return failed;
}

MOONBIT_FFI_EXPORT void *nb_lsp_spawn(moonbit_bytes_t path, moonbit_bytes_t root) {
  Client *c = moonbit_make_external_object(nb_lsp_stop, sizeof(Client));
  *c = (Client){.fd = -1};
  int pair[2], yes = 1;
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) return c;
  if (!fcntl(pair[0], F_SETFD, FD_CLOEXEC) &&
      !fcntl(pair[1], F_SETFD, FD_CLOEXEC) &&
      !fcntl(pair[0], F_SETFL, O_NONBLOCK) &&
      !setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes)) &&
      !launch(&c->pid, pair[1], (char *)path, (char *)root))
    c->fd = pair[0];
  else
    close(pair[0]);
  close(pair[1]);
  return c;
}

MOONBIT_FFI_EXPORT int32_t nb_lsp_enqueue(Client *c, moonbit_bytes_t body) {
  size_t length = Moonbit_array_length(body);
  if (c->fd < 0 || !length || length > max_body) return 0;
  char header[64];
  size_t n = snprintf(header, sizeof(header), "Content-Length: %zu\r\n\r\n", length);
  if (c->queued + n + length > 2 * max_body) return 0;
  Frame *frame = malloc(sizeof(Frame) + n + length);
  if (!frame) return 0;
  *frame = (Frame){.length = n + length};
  memcpy(frame->data, header, n);
  memcpy(frame->data + n, body, length);
  if (c->tail) c->tail->next = frame;
  else c->head = frame;
  c->tail = frame;
  c->queued += frame->length;
  return 1;
}

static int pending(void) {
  return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR;
}

static int flush_frame(Client *c) {
  Frame *frame = c->head;
  if (!frame) return 1;
  size_t left = frame->length - frame->offset;
  ssize_t n = write(c->fd, frame->data + frame->offset, left < chunk ? left : chunk);
  if (n < 0) return pending();
  frame->offset += n;
  if (frame->offset == frame->length) {
    c->queued -= frame->length;
    c->head = frame->next;
    if (!c->head) c->tail = NULL;
    free(frame);
  }
  return 1;
}

// Parse only a complete header, never treating body bytes as a C string.
static size_t body_length(char *header, size_t size) {
  if (memchr(header, 0, size)) return 0;
  header[size - 1] = 0;
  size_t length = 0;
  for (char *line = header; *line != '\r'; ) {
    char *end = strstr(line, "\r\n");
    if (!end) return 0;
    *end = 0;
    if (!strchr(line, ':')) return 0;
    if (!strncasecmp(line, "Content-Length:", 15)) {
      if (length) return 0;
      char *p = line + 15;
      while (*p == ' ' || *p == '\t') p++;
      while (*p >= '0' && *p <= '9') {
        length = length * 10 + (*p++ - '0');
        if (length > max_body) return 0;
      }
      while (*p == ' ' || *p == '\t') p++;
      if (*p || !length) return 0;
    }
    line = end + 2;
  }
  return length;
}

static int read_chunk(Client *c) {
  if (c->capacity - c->used < chunk) {
    size_t cap = c->capacity ? 2 * c->capacity : chunk;
    if (cap > max_body + max_header + chunk) cap = max_body + max_header + chunk;
    char *input = realloc(c->input, cap);
    if (!input) return 0;
    c->input = input;
    c->capacity = cap;
  }
  ssize_t n = read(c->fd, c->input + c->used, chunk);
  if (n < 0) return pending();
  c->used += n;
  return n != 0;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_lsp_pump(Client *c) {
  if (c->fd < 0) return moonbit_make_bytes_raw(0);
  if (!flush_frame(c)) goto failed;
  // Consume buffered frames before reading again. At most one syscall per direction.
  for (int pass = 0; pass < 2; pass++) {
    if (!c->header) {
      size_t limit = c->used < max_header ? c->used : max_header;
      for (size_t i = 4; i <= limit; i++) {
        if (memcmp(c->input + i - 4, "\r\n\r\n", 4)) continue;
        c->header = i;
        c->body = body_length(c->input, i);
        if (!c->body) goto failed;
        break;
      }
      if (!c->header && c->used >= max_header) goto failed;
    }
    if (c->header && c->used >= c->header + c->body) {
      moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)c->body);
      memcpy(bytes, c->input + c->header, c->body);
      c->used -= c->header + c->body;
      memmove(c->input, c->input + c->header + c->body, c->used);
      c->header = c->body = 0;
      return bytes;
    }
    if (!pass && !read_chunk(c)) goto failed;
  }
  return moonbit_make_bytes_raw(0);
failed:
  nb_lsp_stop(c);
  return moonbit_make_bytes_raw(0);
}
