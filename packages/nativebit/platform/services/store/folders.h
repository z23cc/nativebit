// Data is the directory passed to store.open. Resolve and create it on the file worker.
static Path folder(const Text &kind, const Text &app) {
#ifdef _WIN32
  if (kind == u"tmp") return fs::temp_directory_path() / app;
  PWSTR raw = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData,0,nullptr,&raw))) throw std::runtime_error("no folder");
  Path p(raw);
  CoTaskMemFree(raw);
  return p / app / kind;
#elif defined(__linux__)
  if (kind == u"tmp") return Path(g_get_user_runtime_dir()) / app;
  return Path(kind == u"data" ? g_get_user_data_dir() : g_get_user_cache_dir()) / app;
#else
  NSString *root = kind == u"tmp" ? NSTemporaryDirectory() :
    NSSearchPathForDirectoriesInDomains(kind == u"data" ? NSApplicationSupportDirectory : NSCachesDirectory,
                                       NSUserDomainMask, YES).firstObject;
  if (!root) throw std::runtime_error("no folder");
  return Path(root.fileSystemRepresentation) / app;
#endif
}
