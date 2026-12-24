// One UI-owned session. Only its worker and the AppKit delegate enqueue.
// Wire lengths are bytes of UTF-16LE, with NUL separators between fields.
#pragma once
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#define ENTRY extern "C"
static SRWLOCK mutex_launch = SRWLOCK_INIT;
#define ENTER() AcquireSRWLockExclusive(&mutex_launch)
#define LEAVE() ReleaseSRWLockExclusive(&mutex_launch)
#elif defined(__linux__)
#define ENTRY extern "C"
static GMutex mutex_launch;
#define ENTER() g_mutex_lock(&mutex_launch)
#define LEAVE() g_mutex_unlock(&mutex_launch)
#else
#include <os/lock.h>
#define ENTRY
static os_unfair_lock mutex_launch = OS_UNFAIR_LOCK_INIT;
#define ENTER() os_unfair_lock_lock(&mutex_launch)
#define LEAVE() os_unfair_lock_unlock(&mutex_launch)
#endif

enum { LIMIT = 1048576, CAP = 64 };
static struct {
  int64_t app;
  uint16_t *data[CAP];
  unsigned sizes[CAP], head, count, bytes;
  bool overflow, active;
} inbox;
static void signal_launch(int64_t app);

// The sender never supplies the tag. Keep Overflow behind all accepted items.
static bool enqueue(uint16_t tag, const void *body, unsigned n) {
  ENTER();
  bool ok = !inbox.overflow && inbox.count < CAP && n <= LIMIT - 2 &&
            inbox.bytes <= LIMIT - 2 - n;
  uint16_t *copy = ok ? (uint16_t *)malloc(n + 2) : NULL;
  if (!copy) inbox.overflow = true;
  else {
    unsigned i = (inbox.head + inbox.count++) % CAP;
    copy[0] = tag;
    if (n) memcpy(copy + 1, body, n);
    inbox.data[i] = copy;
    inbox.sizes[i] = n + 2;
    inbox.bytes += n + 2;
  }
  if (inbox.app) signal_launch(inbox.app);
  LEAVE();
  return copy != NULL;
}

ENTRY int nb_launch_take(void *buffer) {
  ENTER();
  unsigned n = 0;
  if (inbox.count) {
    unsigned i = inbox.head;
    n = inbox.sizes[i];
    memcpy(buffer, inbox.data[i], n);
#ifdef __linux__
    if (n == 2 && *(uint16_t *)buffer == 'r' && launch_visible(inbox.app)) *(uint16_t *)buffer = 'v';
#endif
    free(inbox.data[i]);
    inbox.bytes -= n;
    inbox.head = (i + 1) % CAP;
    inbox.count--;
  } else if (inbox.overflow) {
    *(uint16_t *)buffer = '!';
    inbox.overflow = false;
    n = 2;
  }
  LEAVE();
  return (int)n;
}

static void stop_server(void);
ENTRY void nb_launch_close(void) {
  if (!inbox.active) return;
  stop_server();
  while (inbox.count) {
    free(inbox.data[inbox.head]);
    inbox.head = (inbox.head + 1) % CAP;
    inbox.count--;
  }
  memset(&inbox, 0, sizeof inbox);
}

static bool accept_args(const uint16_t *s, unsigned n) {
  if (!n || n % 2 || !s[0]) return false;
  unsigned fields = 0;
  for (unsigned i = 0; i < n / 2; ++i) {
    if (!s[i] && ++fields > 4096) return false;
    if (s[i] >= 0xd800 && s[i] <= 0xdfff) {
      if (s[i] >= 0xdc00 || ++i == n / 2 || s[i] < 0xdc00 || s[i] > 0xdfff) return false;
    }
  }
#ifdef __linux__
  return linux_args(s, n);
#else
  return enqueue('a', s, n);
#endif
}

// A lost acknowledgement can duplicate an arrival. Never silently lose it.
static int election_result(int result) {
  if (result == -1) {
    nb_launch_close();
    return -1;
  }
  if (result) fprintf(stderr, "[launch] no primary acknowledgement (%d), starting independently\n", result);
  return 0;
}
