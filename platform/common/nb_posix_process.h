namespace nbproc {
struct Native {
  pid_t pid = 0;
  int fd[3] = {-1,-1,-1};
  ~Native() { for (int f : fd) if (f >= 0) close(f); }
  bool start(const std::vector<std::u16string> &args, int argc, bool inherit) {
    std::vector<std::string> raw;
    for (auto &s : args) raw.push_back(std::filesystem::path(s).string());
#ifdef __linux__
    // Under x86 emulation spawn can succeed and report a missing file as child exit 127.
    if (access(raw[1].c_str(),X_OK)) return false;
#endif
    std::vector<char*> argv, env;
    for (size_t i = 1; i < raw.size(); i++) (i <= size_t(argc) ? argv : env).push_back(raw[i].data());
    argv.push_back(nullptr);
    env.push_back(nullptr);
    posix_spawnattr_t attr;
    posix_spawn_file_actions_t actions;
    if (posix_spawnattr_init(&attr)) return false;
    if (posix_spawn_file_actions_init(&actions)) { posix_spawnattr_destroy(&attr); return false; }
    int ends[] = {-1,-1,-1};
    short flags = POSIX_SPAWN_SETPGROUP;
#ifdef __APPLE__
    flags |= POSIX_SPAWN_CLOEXEC_DEFAULT;
#endif
    int error = posix_spawnattr_setflags(&attr, flags) ||
                posix_spawnattr_setpgroup(&attr,0);
    if (!error && !raw[0].empty())
#if defined(__APPLE__) && __MAC_OS_X_VERSION_MIN_REQUIRED >= 260000
      error = posix_spawn_file_actions_addchdir(&actions, raw[0].c_str());
#else
      error = posix_spawn_file_actions_addchdir_np(&actions, raw[0].c_str());
#endif
    for (int i=0; !error && i<3; i++) {
      int pair[2];
#ifdef __linux__
      if (pipe2(pair, O_CLOEXEC)) { error = 1; break; }
#else
      if (pipe(pair)) { error = 1; break; }
#endif
      fd[i] = pair[i == 0];
      ends[i] = pair[i != 0];
      error = fcntl(fd[i], F_SETFD, FD_CLOEXEC) || fcntl(ends[i], F_SETFD, FD_CLOEXEC) ||
              posix_spawn_file_actions_adddup2(&actions, ends[i], i);
    }
#ifdef __linux__
    if (!error) error = posix_spawn_file_actions_addclosefrom_np(&actions,3);
    if (!error) error = posix_spawn(&pid,argv[0],&actions,&attr,argv.data(),inherit ? environ : env.data());
#else
    if (!error && fcntl(fd[0], F_SETNOSIGPIPE, 1) == 0)
      error = posix_spawn(&pid,argv[0],&actions,&attr,argv.data(),inherit ? *_NSGetEnviron() : env.data());
    else error = 1;
#endif
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    for (int f : ends) if (f >= 0) close(f);
    return !error;
  }
  int read(int i, char *data, int n) {
    ssize_t count;
    do { count = ::read(fd[i], data, size_t(n)); } while (count < 0 && errno == EINTR);
    return int(count);
  }
  bool write(const char *data, int n) {
#ifdef __linux__
    // This dedicated writer exits after EPIPE. Never change the app's signal policy.
    sigset_t signals;
    sigemptyset(&signals);
    sigaddset(&signals, SIGPIPE);
    pthread_sigmask(SIG_BLOCK, &signals, nullptr);
#endif
    while (n > 0) {
      auto count = ::write(fd[0], data, size_t(n));
      if (count < 0 && errno == EINTR) continue;
      if (count <= 0) return false;
      data += count;
      n -= int(count);
    }
    return true;
  }
  void close_input() { close(fd[0]); fd[0] = -1; }
  void kill() { ::kill(-pid,SIGKILL); }
  // Keep the group leader's PID reserved through the final group kill.
  void wait() {
    siginfo_t status;
    while (waitid(P_PID, id_t(pid), &status, WEXITED | WNOWAIT) && errno == EINTR) {}
  }
  int reap() {
    int status = 0;
    while (waitpid(pid,&status,0)<0 && errno==EINTR) {}
    return WIFSIGNALED(status) ? -WTERMSIG(status) : WEXITSTATUS(status);
  }
};
}
#include "nb_process.h"
