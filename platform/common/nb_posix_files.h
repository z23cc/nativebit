static Path absolute_path(Text s) { return Path(s); }
static int link_target(const Path &p, Text &out) {
  std::error_code e;
  auto target = fs::read_symlink(p, e);
  if (e) return e == std::errc::invalid_argument ? -1 : failure(e);
  out = target.u16string();
  return 0;
}
static void replace(const Path &p, const std::string &data) {
  struct stat s;
  bool exists = !lstat(p.c_str(), &s);
  if (!exists) check(errno == ENOENT);
  auto target = exists ? fs::canonical(p) : p;
  if (exists) check(!stat(target.c_str(), &s) && S_ISREG(s.st_mode));
  auto tmp = target.parent_path() / (".nb-" + temporary_id());
  int fd = open(tmp.c_str(), O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, exists ? 0600 : 0666);
  check(fd >= 0);
  bool ok = write(fd, data.data(), data.size()) == ssize_t(data.size()) &&
            (!exists || !fchmod(fd, s.st_mode & 07777)) && !fsync(fd);
  if (close(fd) || !ok || rename(tmp.c_str(), target.c_str())) {
    int error = errno;
    unlink(tmp.c_str());
    throw std::system_error(error, std::generic_category());
  }
}
int Job::list(Path p) {
  if (!dir) {
    int flags = O_DIRECTORY | O_CLOEXEC | O_RDONLY;
    int fd = open(p.c_str(), flags);
    check(fd >= 0);
    for (const auto &part : Path(other)) {
      int child = part == ".." || part == "/" ? -1 : openat(fd, part.c_str(), flags | O_NOFOLLOW);
      close(fd);
      check(child >= 0);
      fd = child;
    }
    dir.reset(fdopendir(fd));
    if (!dir) { close(fd); check(false); }
  }
  text.clear();
  int budget = limit;
  for (int i = 0; !closed;) {
    errno = 0;
    auto e = dir.peek ? dir.peek : readdir(dir.get());
    dir.peek = nullptr;
    if (!e) { check(!errno); return 0; }
    if (!strcmp(e->d_name,".") || !strcmp(e->d_name,"..")) continue;
    if (i == count) { dir.peek = e; return 1; }
    budget -= int(strlen(e->d_name));
    if (budget < 0) return -7;
    if (i++) text += u'\0';
    text += e->d_type == DT_DIR ? 'd' : e->d_type == DT_REG ? 'f' : e->d_type == DT_LNK ? 'l' : '?';
    text += Path(e->d_name).u16string();
  }
  return -9;
}
