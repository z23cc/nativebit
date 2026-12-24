#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define SECURITY_WIN32
#ifndef SCHANNEL_USE_BLACKLISTS
#define SCHANNEL_USE_BLACKLISTS
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <mswsock.h>
#include <windows.h>
// schannel.h uses UNICODE_STRING without declaring it.
#ifdef _MSC_VER
#pragma warning(push)
#pragma warning(disable : 4201)
#endif
#include <subauth.h>
#ifdef _MSC_VER
#pragma warning(pop)
#endif
#include <security.h>
#include <schannel.h>
#include <atomic>
#include <cwchar>
#include <cstring>
#include <mutex>
#include <new>
#include "../../common/nb_tcp.h"
#ifdef _MSC_VER
#pragma comment(lib, "ws2_32.lib")
#pragma comment(lib, "secur32.lib")
#endif

namespace {
struct Client {
  LONG refs = 1;
  SOCKET sock = INVALID_SOCKET;
  std::atomic<bool> stopped{false};
  wchar_t host[254]{}, port[8]{};
  int mode = 0;
  CredHandle cred{};
  CtxtHandle ctx{};
  SecPkgContext_StreamSizes sizes{};
  bool credential = false, context = false, secure = false;
  // SSPI may return only part of a record or multiple records per recv.
  char wire[65536], clear[16384], result[16384];
  unsigned used = 0, available = 0;
  std::mutex tx, sspi;

  ~Client() {
    if (context) DeleteSecurityContext(&ctx);
    if (credential) FreeCredentialsHandle(&cred);
    if (sock != INVALID_SOCKET) closesocket(sock);
    WSACleanup();
  }
  void drop() { if (!InterlockedDecrement(&refs)) delete this; }
  void stop() { if (!stopped.exchange(true)) shutdown(sock, SD_BOTH); }
  bool sendAll(const char *src, int n) {
    while (n > 0) {
      int count = send(sock, src, n, 0);
      if (count <= 0) return false;
      src += count;
      n -= count;
    }
    return true;
  }
  bool receive() {
    if (used == sizeof(wire)) return false;
    int n = recv(sock, wire + used, int(sizeof(wire) - used), 0);
    if (n <= 0) return false;
    used += unsigned(n);
    return true;
  }
  void keep(unsigned extra) {
    if (extra) memmove(wire, wire + used - extra, extra);
    used = extra;
  }

  // Caller owns tx. Do not hold the SSPI lock across a network read.
  int handshake(bool ending = false) {
    if (!credential) {
      SCH_CREDENTIALS options{};
      options.dwVersion = SCH_CREDENTIALS_VERSION;
      options.dwFlags = SCH_USE_STRONG_CRYPTO | SCH_CRED_AUTO_CRED_VALIDATION | SCH_CRED_NO_DEFAULT_CREDS;
      wchar_t package[] = UNISP_NAME_W;
      if (AcquireCredentialsHandleW(nullptr, package, SECPKG_CRED_OUTBOUND, nullptr, &options,
                                    nullptr, nullptr, &cred, nullptr) != SEC_E_OK) return NB_TCP_TLS;
      credential = true;
    }
    const ULONG flags = ISC_REQ_ALLOCATE_MEMORY | ISC_REQ_CONFIDENTIALITY | ISC_REQ_STREAM |
                        ISC_REQ_SEQUENCE_DETECT | ISC_REQ_REPLAY_DETECT | ISC_REQ_USE_SUPPLIED_CREDS;
    for (;;) {
      SecBuffer in[] = {{used, SECBUFFER_TOKEN, wire}, {0, SECBUFFER_EMPTY, nullptr}};
      SecBuffer out{0, SECBUFFER_TOKEN, nullptr};
      SecBufferDesc input{SECBUFFER_VERSION, 2, in}, output{SECBUFFER_VERSION, 1, &out};
      ULONG attributes = 0;
      SECURITY_STATUS status;
      {
        std::lock_guard<std::mutex> lock(sspi);
        status = InitializeSecurityContextW(&cred, context ? &ctx : nullptr, host, flags, 0,
            SECURITY_NATIVE_DREP, used && !ending ? &input : nullptr, 0, &ctx, &output, &attributes, nullptr);
      }
      if (status == SEC_E_OK || status == SEC_I_CONTINUE_NEEDED) context = true;
      if (out.pvBuffer) {
        bool ok = sendAll(static_cast<char *>(out.pvBuffer), int(out.cbBuffer));
        FreeContextBuffer(out.pvBuffer);
        if (!ok) return NB_TCP_NETWORK;
      }
      if (ending) return status == SEC_E_OK || status == SEC_I_CONTEXT_EXPIRED ? 0 : NB_TCP_TLS;
      if (status == SEC_E_INCOMPLETE_MESSAGE) {
        if (!receive()) return NB_TCP_TLS;
        continue;
      }
      keep(in[1].BufferType == SECBUFFER_EXTRA ? in[1].cbBuffer : 0);
      if (status == SEC_E_OK) break;
      if (status != SEC_I_CONTINUE_NEEDED || (!used && !receive())) return NB_TCP_TLS;
    }
    if (QueryContextAttributesW(&ctx, SECPKG_ATTR_STREAM_SIZES, &sizes) != SEC_E_OK ||
        !sizes.cbMaximumMessage || sizes.cbHeader > 1024 || sizes.cbTrailer > 1024) return NB_TCP_TLS;
    secure = true;
    return 0;
  }

  int open(int ms) {
    timeval timeout{ms / 1000, (ms % 1000) * 1000};
    if (!WSAConnectByNameW(sock, host, port, nullptr, nullptr, nullptr, nullptr, &timeout, nullptr))
      return WSAGetLastError() == WSAETIMEDOUT ? NB_TCP_TIMEOUT : NB_TCP_NETWORK;
    if (setsockopt(sock, SOL_SOCKET, SO_UPDATE_CONNECT_CONTEXT, nullptr, 0) != 0 || stopped)
      return NB_TCP_NETWORK;
    return mode == 1 ? handshake() : 0;
  }

  int read(int n) {
    if (!secure) {
      int count = recv(sock, result, n, 0);
      return count < 0 ? NB_TCP_NETWORK : count;
    }
    while (!available) {
      if (!used && !receive()) return NB_TCP_TLS; // bare EOF without close_notify
      SecBuffer b[4] = {{used, SECBUFFER_DATA, wire}};
      SecBufferDesc data{SECBUFFER_VERSION, 4, b};
      SECURITY_STATUS status;
      {
        std::lock_guard<std::mutex> lock(sspi);
        status = DecryptMessage(&ctx, &data, 0, nullptr);
      }
      if (status == SEC_E_INCOMPLETE_MESSAGE) {
        if (!receive()) return NB_TCP_TLS;
        continue;
      }
      if (status == SEC_I_CONTEXT_EXPIRED) return 0;
      if (status != SEC_E_OK && status != SEC_I_RENEGOTIATE) return NB_TCP_TLS;
      unsigned extra = 0;
      for (const auto &part : b) {
        if (part.BufferType == SECBUFFER_EXTRA) extra = part.cbBuffer;
        if (part.BufferType == SECBUFFER_DATA && part.cbBuffer) {
          if (part.cbBuffer > sizeof(clear)) return NB_TCP_TLS;
          memcpy(clear, part.pvBuffer, part.cbBuffer);
          available = part.cbBuffer;
        }
      }
      keep(extra);
      if (status == SEC_I_RENEGOTIATE) {
        std::lock_guard<std::mutex> lock(tx);
        if (handshake() != 0) return NB_TCP_TLS;
      }
    }
    unsigned count = available < unsigned(n) ? available : unsigned(n);
    memcpy(result, clear, count);
    available -= count;
    memmove(clear, clear + count, available);
    return int(count);
  }

  int write(const char *src, int n) {
    std::lock_guard<std::mutex> lock(tx);
    if (!secure) return sendAll(src,n) ? 0 : NB_TCP_NETWORK;
    while (n > 0) {
      char packet[16384 + 2048];
      ULONG size = ULONG(n) < sizes.cbMaximumMessage ? ULONG(n) : sizes.cbMaximumMessage;
      char *body = packet + sizes.cbHeader;
      memcpy(body, src, size);
      SecBuffer b[4] = {{sizes.cbHeader, SECBUFFER_STREAM_HEADER, packet},
                        {size, SECBUFFER_DATA, body}, {sizes.cbTrailer, SECBUFFER_STREAM_TRAILER, body + size}};
      SecBufferDesc msg{SECBUFFER_VERSION, 4, b};
      if (EncryptMessage(&ctx, 0, &msg, 0) != SEC_E_OK) return NB_TCP_TLS;
      if (!sendAll(packet, int(b[0].cbBuffer + b[1].cbBuffer + b[2].cbBuffer))) return NB_TCP_NETWORK;
      n -= int(size);
      src += size;
    }
    return 0;
  }

  int finish() {
    std::lock_guard<std::mutex> lock(tx);
    if (secure) {
      DWORD flag = SCHANNEL_SHUTDOWN;
      SecBuffer b{sizeof(flag), SECBUFFER_TOKEN, &flag};
      SecBufferDesc msg{SECBUFFER_VERSION, 1, &b};
      {
        std::lock_guard<std::mutex> guard(sspi);
        if (ApplyControlToken(&ctx, &msg) != SEC_E_OK) return NB_TCP_TLS;
      }
      if (handshake(true) != 0) return NB_TCP_TLS;
    }
    return shutdown(sock, SD_SEND) == 0 ? 0 : NB_TCP_NETWORK;
  }
};

struct Request {
  Client *client;
  int64_t queue;
  int ticket, op, size, ms;
  std::atomic<bool> done{false};
  char data[16384];
  void complete(int code) {
    if (!done.exchange(true)) {
      if (code < 0) client->stop();
      nb_services_done(queue, ticket, code);
    }
  }
  int run() {
    if (client->stopped) return NB_TCP_NETWORK;
    switch (op) {
      case TCP_OPEN: return client->open(ms);
      case TCP_READ_BYTES: return client->read(size);
      case TCP_WRITE_BYTES: return client->write(data, size);
      case TCP_UPGRADE: return client->handshake();
      default: return client->finish();
    }
  }
};

void CALLBACK expired(PTP_CALLBACK_INSTANCE, void *arg, PTP_TIMER) {
  static_cast<Request *>(arg)->complete(NB_TCP_TIMEOUT);
}
DWORD WINAPI execute(void *arg) {
  auto r = static_cast<Request *>(arg);
  PTP_TIMER timer = CreateThreadpoolTimer(expired, r, nullptr);
  if (timer) {
    LARGE_INTEGER due{};
    due.QuadPart = -10000LL * r->ms;
    FILETIME time{due.LowPart, static_cast<DWORD>(due.HighPart)};
    SetThreadpoolTimer(timer, &time, 0, 0);
    r->complete(r->run());
    SetThreadpoolTimer(timer, nullptr, 0, 0);
    WaitForThreadpoolTimerCallbacks(timer, TRUE);
    CloseThreadpoolTimer(timer);
  } else r->complete(NB_TCP_NETWORK);
  r->client->drop();
  delete r;
  return 0;
}
}

int64_t nb_tcp_new(const char *host, int port, int mode, int keep_alive) {
  WSADATA data;
  if (WSAStartup(MAKEWORD(2,2), &data)) return 0;
  auto s = new(std::nothrow) Client;
  if (!s) { WSACleanup(); return 0; }
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, host, -1, s->host, 254) ||
      std::swprintf(s->port, 8, L"%d", port) < 0) {
    delete s;
    return 0;
  }
  s->mode = mode;
  s->sock = socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP);
  DWORD v6 = 0;
  if (s->sock == INVALID_SOCKET ||
      setsockopt(s->sock, IPPROTO_IPV6, IPV6_V6ONLY, reinterpret_cast<char *>(&v6), sizeof(v6)) ||
      setsockopt(s->sock, SOL_SOCKET, SO_KEEPALIVE, reinterpret_cast<char *>(&keep_alive), sizeof(keep_alive))) {
    delete s;
    return 0;
  }
  return reinterpret_cast<int64_t>(s);
}

void nb_tcp_start(int64_t h, int op, const uint8_t *bytes, int n, int ms, int64_t queue, int ticket) {
  nb_services_hold(queue);
  auto s = reinterpret_cast<Client *>(h);
  auto r = new(std::nothrow) Request;
  if (r) {
    r->client=s; r->queue=queue; r->ticket=ticket; r->ms=ms; r->op=op; r->size=n;
    if (op == TCP_WRITE_BYTES) memcpy(r->data, bytes, size_t(n));
    InterlockedIncrement(&s->refs);
    HANDLE thread = CreateThread(nullptr, 0, execute, r, 0, nullptr);
    if (thread) { CloseHandle(thread); return; }
    s->drop();
    delete r;
  }
  nb_services_done(queue,ticket,NB_TCP_NETWORK);
}
void nb_tcp_copy(int64_t h, uint8_t *dst, int n) {
  memcpy(dst, reinterpret_cast<Client *>(h)->result, size_t(n));
}
void nb_tcp_close(int64_t h) {
  auto s = reinterpret_cast<Client *>(h);
  s->stop();
  s->drop();
}
