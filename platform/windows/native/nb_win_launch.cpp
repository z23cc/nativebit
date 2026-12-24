#define _WIN32_WINNT 0x0A00
#include "nb_win_internal.h"
#include <shellapi.h>
#include <sddl.h>
#include "../../common/nb_launch.h"

static void signal_launch(int64_t handle) {
  auto *app = reinterpret_cast<NbWinAppContext *>(handle);
  app->service_ready.store(true);
  nb_win_ledger_wake_ui(app);
}
ENTRY int nb_launch_attach(int64_t app) {
  ENTER();
  inbox.app = app;
  LEAVE();
  return 1;
}

static HANDLE server, worker, stop;
static BYTE owner[SECURITY_MAX_SID_SIZE];
static bool read_user(HANDLE token, PSID out) {
  alignas(TOKEN_USER) BYTE buffer[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE];
  DWORD size;
  bool ok = GetTokenInformation(token, TokenUser, buffer, sizeof buffer, &size) &&
      CopySid(SECURITY_MAX_SID_SIZE, out, reinterpret_cast<TOKEN_USER *>(buffer)->User.Sid);
  CloseHandle(token);
  return ok;
}

static bool process_user(HANDLE process, PSID out) {
  HANDLE token;
  return OpenProcessToken(process, TOKEN_QUERY, &token) && read_user(token, out);
}

static bool same_server(HANDLE pipe) {
  ULONG pid;
  if (!GetNamedPipeServerProcessId(pipe, &pid)) return false;
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return false;
  BYTE sid[SECURITY_MAX_SID_SIZE];
  bool ok = process_user(process, sid) && EqualSid(owner, sid);
  if (ok) AllowSetForegroundWindow(pid);
  CloseHandle(process);
  return ok;
}

static bool same_client() {
  if (!ImpersonateNamedPipeClient(server)) return false;
  HANDLE token;
  bool ok = OpenThreadToken(GetCurrentThread(), TOKEN_QUERY, TRUE, &token) != FALSE;
  if (!RevertToSelf()) {
    if (ok) CloseHandle(token);
    return false;
  }
  BYTE sid[SECURITY_MAX_SID_SIZE];
  return ok && read_user(token, sid) && EqualSid(owner, sid);
}

static bool wait_io(HANDLE pipe, OVERLAPPED &op, DWORD &n, DWORD timeout) {
  HANDLE events[] = {op.hEvent, stop};
  if (WaitForMultipleObjects(pipe == server ? 2 : 1, events, FALSE, timeout) != WAIT_OBJECT_0) {
    CancelIoEx(pipe, &op);
    GetOverlappedResult(pipe, &op, &n, TRUE);
    return false;
  }
  return GetOverlappedResult(pipe, &op, &n, FALSE) != FALSE;
}

static bool transfer(HANDLE pipe, void *data, DWORD bytes, bool send, ULONGLONG end) {
  OVERLAPPED op{};
  op.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!op.hEvent) return false;
  while (bytes) {
    auto now = GetTickCount64();
    if (now >= end) break;
    DWORD n = 0;
    BOOL ok = send ? WriteFile(pipe, data, bytes, &n, &op) : ReadFile(pipe, data, bytes, &n, &op);
    if (!ok && (GetLastError() != ERROR_IO_PENDING || !wait_io(pipe, op, n, DWORD(end - now)))) break;
    if (!n) break;
    bytes -= n;
    data = static_cast<BYTE *>(data) + n;
  }
  CloseHandle(op.hEvent);
  return !bytes;
}

static DWORD WINAPI serve(void *) {
  OVERLAPPED op{};
  op.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!op.hEvent) return 1;
  while (WaitForSingleObject(stop, 0) == WAIT_TIMEOUT) {
    DWORD n;
    BOOL ok = ConnectNamedPipe(server, &op);
    DWORD err = ok ? ERROR_SUCCESS : GetLastError();
    if (ok || err == ERROR_PIPE_CONNECTED ||
        (err == ERROR_IO_PENDING && wait_io(server, op, n, INFINITE))) {
      auto end = GetTickCount64() + 1000;
      unsigned len;
      if (transfer(server, &len, 4, false, end) && len && len <= LIMIT - 2 && same_client()) {
        auto *s = static_cast<uint16_t *>(malloc(len));
        if (s && transfer(server, s, len, false, end) && accept_args(s, len)) {
          BYTE ack = 1;
          // DisconnectNamedPipe discards unread bytes. Wait for the reader to close.
          if (transfer(server, &ack, 1, true, end)) transfer(server, &ack, 1, false, end);
        }
        free(s);
      }
    }
    DisconnectNamedPipe(server);
  }
  CloseHandle(op.hEvent);
  return 0;
}

static void stop_server() {
  if (!server) return;
  SetEvent(stop);
  WaitForSingleObject(worker, INFINITE);
  CloseHandle(worker);
  CloseHandle(stop);
  CloseHandle(server);
  server = nullptr;
}

static int elect(const std::wstring &key, std::wstring &args) {
  LPWSTR sid;
  if (!process_user(GetCurrentProcess(), owner) || !ConvertSidToStringSidW(owner, &sid))
    return ERROR_ACCESS_DENIED;
  auto name = std::wstring(L"\\\\.\\pipe\\NativeBit-") + sid + L"-" + key;
  auto acl = std::wstring(L"D:P(A;;GA;;;") + sid + L")";
  LocalFree(sid);
  SECURITY_ATTRIBUTES sa{sizeof sa, nullptr, FALSE};
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(acl.c_str(), SDDL_REVISION_1,
      &sa.lpSecurityDescriptor, nullptr)) return ERROR_ACCESS_DENIED;
  HANDLE pipe = CreateNamedPipeW(name.c_str(), PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE |
      FILE_FLAG_OVERLAPPED, PIPE_REJECT_REMOTE_CLIENTS, 1, 4096, 4096, 1000, &sa);
  DWORD err = GetLastError();
  LocalFree(sa.lpSecurityDescriptor);
  if (pipe != INVALID_HANDLE_VALUE) {
    server = pipe;
    stop = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (stop) {
      worker = CreateThread(nullptr, 0, serve, nullptr, 0, nullptr);
      if (worker) return 0;
      CloseHandle(stop);
    }
    CloseHandle(pipe);
    server = nullptr;
    return ERROR_NOT_ENOUGH_MEMORY;
  }
  if (err != ERROR_ACCESS_DENIED && err != ERROR_PIPE_BUSY) return int(err);
  auto end = GetTickCount64() + 3000;
  do {
    pipe = CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING,
        FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr);
    if (pipe != INVALID_HANDLE_VALUE) break;
    if (GetLastError() != ERROR_PIPE_BUSY || GetTickCount64() >= end) return ERROR_PIPE_BUSY;
    Sleep(10);
  } while (true);
  unsigned n = unsigned(args.size() * 2);
  BYTE ack;
  bool sent = same_server(pipe) && transfer(pipe, &n, 4, true, end) &&
      transfer(pipe, args.data(), n, true, end) && transfer(pipe, &ack, 1, false, end) && ack == 1;
  CloseHandle(pipe);
  return sent ? -1 : ERROR_PIPE_NOT_CONNECTED;
}

extern "C" { __declspec(selectany) void (*nb_update_stop_launch)(void) = nullptr; }

ENTRY int nb_launch_start(const wchar_t *key, int length) {
  nb_update_stop_launch = nb_launch_close;
  if (inbox.active) return ERROR_BUSY;
  DWORD size = GetCurrentDirectoryW(0, nullptr);
  std::wstring args(size, 0);
  DWORD n = GetCurrentDirectoryW(size, args.data());
  if (!n || n >= size) return ERROR_DIRECTORY;
  args.resize(n);
  int argc;
  auto argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv) return ERROR_INVALID_PARAMETER;
  for (int i = 1; i < argc; ++i) {
    args.push_back(0);
    args += argv[i];
  }
  LocalFree(argv);
  inbox.active = true;
  if (argc > 1 && !accept_args(reinterpret_cast<const uint16_t *>(args.data()), unsigned(args.size() * 2)))
    enqueue('!', nullptr, 0);
  return length ? election_result(elect(std::wstring(key, length), args)) : 0;
}

ENTRY int32_t nb_app_info(void *out) {
  wchar_t path[32768];
  DWORD n = GetModuleFileNameW(nullptr, path, 32768);
  if (!n || n >= 32768) return 0;
  auto *slash = wcsrchr(path, L'\\');
  if (!slash) return 0;
  *slash = 0;
  const DWORD prefix = static_cast<DWORD>((slash + 1 - path) * sizeof(wchar_t));
  memcpy(out, path, prefix);
  if (auto resource = FindResourceW(nullptr, MAKEINTRESOURCEW(30001), MAKEINTRESOURCEW(10))) {
    DWORD size = SizeofResource(nullptr, resource);
    auto data = LockResource(LoadResource(nullptr, resource));
    if (!data || !size || size > 8192) return 0;
    memcpy(static_cast<BYTE *>(out) + prefix, data, size);
    return static_cast<int32_t>(prefix + size);
  }
  HANDLE file = CreateFileW((std::wstring(path) + L"\\nativebit.info").c_str(),
      GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return 0;
  DWORD bytes = 0;
  BOOL ok = ReadFile(file, static_cast<BYTE *>(out) + prefix, 8192, &bytes, nullptr);
  CloseHandle(file);
  return ok ? static_cast<int32_t>(prefix + bytes) : 0;
}
