#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define NB_HTTP_IMPLEMENTATION
#include "../../common/nb_http.h"
#include <winhttp.h>
#include "../../common/nb_upload.h"
#include <shlwapi.h>
#include <algorithm>
#include <new>
#include <string>
#include <string_view>
#include <vector>
#ifdef _MSC_VER
#pragma comment(lib, "winhttp.lib")
#pragma comment(lib, "shlwapi.lib")
#endif

namespace {
struct Session {
  LONG refs = 1;
  HINTERNET handle = nullptr;
};

// One pending WinHTTP call per slot. Only its worker issues calls and
// closes the handles. The UI signals cancellation or credit and returns.
struct Work {
  NbHttpSlot *slot = nullptr;
  HANDLE wake = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  HANDLE closed = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  HINTERNET connection = nullptr, request = nullptr;
  bool registered = false, identity = false;
  DWORD event = 0, error = 0, count = 0;
  std::string fields;
  std::vector<uint8_t> body;
  uint8_t buffer[65536];
  NbUpload *source = nullptr;
  bool stream = false, generated = false;
  int length = 0;

  ~Work() {
    nb_up_free(source);
    if (wake) CloseHandle(wake);
    if (closed) CloseHandle(closed);
  }
};

int failure(DWORD error) {
  switch (error) {
    case ERROR_WINHTTP_SECURE_FAILURE:
    case ERROR_WINHTTP_SECURE_CHANNEL_ERROR:
    case ERROR_WINHTTP_SECURE_CERT_DATE_INVALID:
    case ERROR_WINHTTP_SECURE_CERT_CN_INVALID:
    case ERROR_WINHTTP_SECURE_INVALID_CA:
    case ERROR_WINHTTP_SECURE_CERT_REV_FAILED:
    case ERROR_WINHTTP_SECURE_INVALID_CERT:
    case ERROR_WINHTTP_SECURE_CERT_REVOKED:
    case ERROR_WINHTTP_SECURE_CERT_WRONG_USAGE:
    case ERROR_WINHTTP_CLIENT_AUTH_CERT_NEEDED: return HTTP_TLS;
    case ERROR_WINHTTP_INVALID_URL: return HTTP_INVALID;
    case ERROR_WINHTTP_HEADER_SIZE_OVERFLOW: return HTTP_LIMIT;
    case ERROR_WINHTTP_INVALID_SERVER_RESPONSE: return HTTP_PROTOCOL;
    default: return HTTP_NETWORK;
  }
}

void CALLBACK completed(HINTERNET, DWORD_PTR context, DWORD status, void *data, DWORD size) {
  auto *w = reinterpret_cast<Work *>(context);
  if (!w) return;
  if (status == WINHTTP_CALLBACK_STATUS_HANDLE_CLOSING) {
    SetEvent(w->closed);
    return;
  }
  NbHttpSlot *s = w->slot;
  HTTP_LOCK(s->port);
  switch (status) {
    case WINHTTP_CALLBACK_STATUS_REQUEST_ERROR:
      w->error = static_cast<WINHTTP_ASYNC_RESULT *>(data)->dwError;
      break;
    case WINHTTP_CALLBACK_STATUS_WRITE_COMPLETE:
      w->count = *static_cast<DWORD *>(data);
      if (w->generated) break;
      s->uploaded += w->count;
      s->progress = true;
      http_ready(s);
      break;
    case WINHTTP_CALLBACK_STATUS_READ_COMPLETE:
      w->count = size;
      if (!s->cancelled && !s->end && size) {
        size_t n = size;
        if (s->limit >= 0)
          n = std::min(n, static_cast<size_t>(s->limit - s->downloaded));
        auto *bytes = n ? malloc(n) : nullptr;
        if (!bytes) http_end(s, HTTP_LIMIT);
        else {
          memcpy(bytes, data, n);
          http_append(s, bytes, size);
        }
      }
      break;
    case WINHTTP_CALLBACK_STATUS_HEADERS_AVAILABLE:
    case WINHTTP_CALLBACK_STATUS_SENDREQUEST_COMPLETE:
      break;
    default:
      HTTP_UNLOCK(s->port);
      return;
  }
  s->due = http_now() + s->idle;
  w->event = status;
  SetEvent(w->wake);
  HTTP_UNLOCK(s->port);
}

// For a full window wait only for credit, cancellation or the total clock.
int wait_for(Work *w, DWORD expected) {
  NbHttpSlot *s = w->slot;
  for (;;) {
    HTTP_LOCK(s->port);
    int64_t now = http_now();
    int64_t until = (s->paused || s->asking) ? s->deadline : std::min(s->deadline, s->due);
    int result = 0;
    bool ready = false;
    if (s->cancelled || s->end) result = HTTP_NETWORK;
    else if (w->error) result = failure(w->error);
    else if (expected && w->event == expected) {
      w->event = 0;
      ready = true;
    } else if (until <= now) {
      result = http_timeout(s, now);
      http_end(s, result);
    } else if (!expected && !s->paused && !s->asking) ready = true;
    HTTP_UNLOCK(s->port);
    if (result || ready) return result;
    DWORD ms = until == INT64_MAX ? INFINITE : static_cast<DWORD>(until - now);
    if (WaitForSingleObject(w->wake, ms) == WAIT_FAILED) return HTTP_NETWORK;
  }
}

std::wstring wide(std::string_view value) {
  int size = static_cast<int>(value.size());
  int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), size, nullptr, 0);
  std::wstring out(n, L'\0');
  if (n) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), size, out.data(), n);
  return out;
}

int open_request(Work *w) {
  std::string_view text(w->fields);
  auto first = text.find('\n'), last = text.find('\n', first + 1);
  auto verb = wide(text.substr(0, first));
  auto url = wide(text.substr(first + 1, last - first - 1));
  URL_COMPONENTS parsed{};
  parsed.dwStructSize = sizeof(parsed);
  parsed.dwHostNameLength = parsed.dwUrlPathLength = parsed.dwExtraInfoLength = DWORD(-1);
  if (!WinHttpCrackUrl(url.c_str(), 0, 0, &parsed) || !parsed.dwHostNameLength)
    return HTTP_INVALID;
  std::wstring host(parsed.lpszHostName, parsed.dwHostNameLength);
  std::wstring path = parsed.dwUrlPathLength ?
      std::wstring(parsed.lpszUrlPath, parsed.dwUrlPathLength) : L"/";
  if (parsed.dwExtraInfoLength) path.append(parsed.lpszExtraInfo, parsed.dwExtraInfoLength);
  const auto fragment = path.find(L'#');
  if (fragment != std::wstring::npos) path.resize(fragment);
  auto *pool = static_cast<Session *>(w->slot->port->session);
  w->connection = WinHttpConnect(pool->handle, host.c_str(), parsed.nPort, 0);
  if (!w->connection) return failure(GetLastError());
  DWORD flags = parsed.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0;
  auto req = WinHttpOpenRequest(w->connection, verb.c_str(), path.c_str(), nullptr,
                                WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, flags);
  if (!req) return failure(GetLastError());
  w->request = req;
  DWORD disable = WINHTTP_DISABLE_AUTHENTICATION | WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_REDIRECTS;
  DWORD decompress = WINHTTP_DECOMPRESSION_FLAG_ALL;
  DWORD_PTR context = reinterpret_cast<DWORD_PTR>(w);
  if (!WinHttpSetOption(req, WINHTTP_OPTION_DISABLE_FEATURE, &disable, sizeof(disable)) ||
      !WinHttpSetOption(req, WINHTTP_OPTION_CONTEXT_VALUE, &context, sizeof(context)))
    return failure(GetLastError());
  if (!nb_win_route(req, &w->slot->port->proxy, host)) return HTTP_NETWORK;
  // Invert WinHTTP's Windows-1252 header encoding to preserve UTF-8 wire bytes.
  // In particular, byte 0x80 in Last-Event-ID must be U+20AC, not U+0080.
  std::string wire;
  for (char c : text.substr(last + 1)) {
    if (c == '\n') wire += '\r';
    wire += c;
  }
  if (!wire.empty()) {
    int n = static_cast<int>(wire.size());
    std::wstring headers(n, L'\0');
    if (MultiByteToWideChar(1252, 0, wire.data(), n, headers.data(), n) != n ||
        !WinHttpAddRequestHeaders(req, headers.c_str(), n, WINHTTP_ADDREQ_FLAG_ADD))
      return HTTP_INVALID;
  }
  for (auto pos = last; pos != text.npos; pos = text.find('\n', pos + 1))
    if (!_strnicmp(w->fields.c_str() + pos + 1, "Accept-Encoding:", 16)) w->identity = true;
  if (!w->identity && !WinHttpSetOption(req, WINHTTP_OPTION_DECOMPRESSION, &decompress, sizeof(decompress)))
    return failure(GetLastError());
  DWORD events = WINHTTP_CALLBACK_FLAG_HANDLES | WINHTTP_CALLBACK_STATUS_SENDREQUEST_COMPLETE |
      WINHTTP_CALLBACK_STATUS_WRITE_COMPLETE | WINHTTP_CALLBACK_STATUS_READ_COMPLETE |
      WINHTTP_CALLBACK_STATUS_HEADERS_AVAILABLE | WINHTTP_CALLBACK_STATUS_REQUEST_ERROR;
  if (WinHttpSetStatusCallback(req, completed, events, 0) == WINHTTP_INVALID_STATUS_CALLBACK)
    return failure(GetLastError());
  w->registered = true;
  return 0;
}

int follow(Work *w, int code, const std::wstring &location) {
  auto *s = w->slot;
  if (!s->hops || location.empty() || location.find_first_of(L"\\\r\n") != std::wstring::npos)
    return HTTP_REDIRECT;
  std::string_view text(w->fields);
  auto first = text.find('\n'), last = text.find('\n', first + 1);
  auto method = w->fields.substr(0, first);
  auto base = wide(text.substr(first + 1, last - first - 1));
  wchar_t url[8193];
  DWORD count = 8193;
  if (UrlCombineW(base.c_str(), location.c_str(), url, &count, 0) != S_OK) return HTTP_REDIRECT;
  URL_COMPONENTS a{}, b{};
  a.dwStructSize = b.dwStructSize = sizeof(a);
  a.dwHostNameLength = b.dwHostNameLength = b.dwUserNameLength = b.dwPasswordLength = DWORD(-1);
  if (!WinHttpCrackUrl(base.c_str(), 0, 0, &a) || !WinHttpCrackUrl(url, 0, 0, &b) ||
      !b.dwHostNameLength || b.dwUserNameLength || b.dwPasswordLength ||
      (b.nScheme != INTERNET_SCHEME_HTTP && b.nScheme != INTERNET_SCHEME_HTTPS))
    return HTTP_REDIRECT;
  bool same = a.nScheme == b.nScheme && a.nPort == b.nPort &&
      a.dwHostNameLength == b.dwHostNameLength &&
      CompareStringOrdinal(a.lpszHostName, a.dwHostNameLength, b.lpszHostName, b.dwHostNameLength, TRUE) == CSTR_EQUAL;
  int action =
      nb_redirect(code, s->hops, a.nScheme == INTERNET_SCHEME_HTTPS, b.nScheme == INTERNET_SCHEME_HTTPS, same,
                  method.c_str(), w->length, s->upload_left);
  if (action < 0) return action;
  if (!(action & HTTP_GET) && w->length && w->source && w->source->once) return HTTP_REDIRECT;
  if (action & HTTP_GET) {
    method = "GET";
    w->length = 0;
    w->stream = false;
  }
  char address[8193];
  if (!WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, url, -1, address, 8193, nullptr, nullptr))
    return HTTP_REDIRECT;
  std::string next = method + "\n" + address + "\n";
  for (size_t i = last + 1; i < text.size();) {
    auto end = text.find('\n', i);
    if (end == text.npos) end = text.size();
    auto key = w->fields.substr(i, text.find(':', i) - i);
    if (nb_keep_header(action, key.c_str())) {
      if (next.back() != '\n') next += '\n';
      next.append(text.substr(i, end - i));
    }
    i = end + 1;
  }
  w->fields.swap(next);
  s->hops--;
  if (w->length > 0) s->upload_left -= w->length;
  return HTTP_FOLLOW;
}

int receive_head(Work *w) {
  NbHttpSlot *s = w->slot;
  DWORD code = 0, size = sizeof(code);
  if (!WinHttpQueryHeaders(w->request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                           nullptr, &code, &size, nullptr)) return failure(GetLastError());
  if (code == 407 && s->port->proxy.mode == 'H') return HTTP_PROXY_AUTH;
  if (code < 200 || code > 599) return HTTP_PROTOCOL;
  std::wstring location;
  size = 0;
  WinHttpQueryHeaders(w->request, WINHTTP_QUERY_RAW_HEADERS_CRLF, nullptr, nullptr, &size, nullptr);
  if (!size) return HTTP_PROTOCOL;
  if (size / sizeof(wchar_t) > static_cast<size_t>(s->head_limit) + 8192) return HTTP_LIMIT;
  std::wstring raw(size / sizeof(wchar_t), L'\0');
  if (!WinHttpQueryHeaders(w->request, WINHTTP_QUERY_RAW_HEADERS_CRLF, nullptr,
                           raw.data(), &size, nullptr)) return failure(GetLastError());
  int64_t expected = -1, left = s->head_limit;
  bool encoded = false;
  std::string fields;
  auto pos = raw.find(L"\r\n");
  if (pos == std::wstring::npos) return HTTP_PROTOCOL;
  for (pos += 2; pos < raw.size();) {
    auto next = raw.find(L"\r\n", pos);
    if (next == pos || next == std::wstring::npos) break;
    auto line = raw.substr(pos, next - pos);
    pos = next + 2;
    auto colon = line.find(L':');
    if (!colon || colon == std::wstring::npos) return HTTP_PROTOCOL;
    auto name = line.substr(0, colon);
    if (!_wcsicmp(name.c_str(), L"Set-Cookie")) continue;
    auto start = line.find_first_not_of(L" \t", colon + 1);
    auto value = start == std::wstring::npos ? L"" : line.substr(start);
    if (!_wcsicmp(name.c_str(), L"Location")) location = value;
    if (!_wcsicmp(name.c_str(), L"Content-Encoding")) encoded = true;
    if (code != 304 && !_wcsicmp(name.c_str(), L"Content-Length")) {
      wchar_t *end = nullptr;
      expected = wcstoll(value.c_str(), &end, 10);
      if (end == value.c_str() || *end || expected < 0) return HTTP_PROTOCOL;
    }
    line = name + L":" + value + L"\n";
    int n = WideCharToMultiByte(CP_UTF8, 0, line.c_str(), -1, nullptr, 0, nullptr, nullptr);
    if (!n) return HTTP_PROTOCOL;
    left -= n + 1;
    if (left < 0) return HTTP_LIMIT;
    auto offset = fields.size();
    fields.resize(offset + n);
    WideCharToMultiByte(CP_UTF8, 0, line.c_str(), -1, fields.data() + offset, n, nullptr, nullptr);
    fields.pop_back();
  }
  if (encoded && w->identity) return HTTP_PROTOCOL;
  if (s->hops != HTTP_MANUAL && nb_is_redirect(code)) {
    s->head_limit = static_cast<int>(left);
    if (s->limit >= 0 && expected > 0) {
      if (expected > s->limit) return HTTP_LIMIT;
      s->limit -= expected;
    }
    return follow(w, code, location);
  }
  if (encoded) expected = -1;
  if (s->limit >= 0 && expected > s->limit) return HTTP_LIMIT;
  if (!fields.empty()) {
    s->headers = static_cast<uint8_t *>(malloc(fields.size()));
    if (!s->headers) return HTTP_LIMIT;
    memcpy(s->headers, fields.data(), fields.size());
    s->header_size = fields.size();
  }
  HTTP_LOCK(s->port);
  s->expected = expected;
  s->status = static_cast<int>(code);
  http_ready(s);
  HTTP_UNLOCK(s->port);
  return 0;
}

int write_piece(Work *w, const void *data, DWORD size) {
  while (size) {
    if (!WinHttpWriteData(w->request, data, size, nullptr)) return failure(GetLastError());
    int code = wait_for(w, WINHTTP_CALLBACK_STATUS_WRITE_COMPLETE);
    if (code || !w->count) return code ? code : HTTP_NETWORK;
    size -= w->count;
    data = static_cast<const char *>(data) + w->count;
  }
  return 0;
}

int generate(Work *w) {
  auto *s = w->slot;
  bool chunked = w->length < 0;
  for (;;) {
    HTTP_LOCK(s->port);
    int n = http_pull(s, w->buffer, sizeof(w->buffer));
    HTTP_UNLOCK(s->port);
    if (n < 0) {
      int code = wait_for(w, 0);
      if (code) return code;
      continue;
    }
    if (chunked) {
      char prefix[16];
      int count = snprintf(prefix, sizeof(prefix), "%x\r\n", (unsigned)n);
      int code = write_piece(w, prefix, (DWORD)count);
      if (code) return code;
    }
    int result = write_piece(w, w->buffer, (DWORD)n);
    if (!result && chunked) result = write_piece(w, "\r\n", 2);
    if (result || !n) return result;
    HTTP_LOCK(s->port);
    s->uploaded += n;
    s->progress = true;
    http_ready(s);
    HTTP_UNLOCK(s->port);
  }
}

int transfer(Work *w) {
  NbHttpSlot *s = w->slot;
  if (w->stream && !w->source) {
    int e = nb_up_open(&w->source, reinterpret_cast<const char *>(w->body.data()), (int)w->body.size(),
                       s->upload_left);
    if (e) return e;
    w->length = w->source->length;
    if (w->source->delimiter[0]) {
      if (w->fields.back() != '\n') w->fields += '\n';
      w->fields += "Content-Type:multipart/form-data; boundary=";
      w->fields += w->source->delimiter + 2;
    }
    if (!w->source->generated) s->upload_left -= w->length;
  }
  if (!nb_up_same(w->source)) return HTTP_INVALID;
  HTTP_LOCK(s->port);
  w->generated = w->stream && w->source->generated;
  if (w->generated) http_begin_source(s, w->length);
  else s->upload_total = s->uploaded + w->length;
  HTTP_UNLOCK(s->port);
  int result = open_request(w);
  if (result) return result;
  DWORD length = w->length < 0 ? 0 : static_cast<DWORD>(w->length);
  if (w->generated && w->length &&
      !WinHttpAddRequestHeaders(w->request, L"Expect: 100-continue", DWORD(-1), WINHTTP_ADDREQ_FLAG_ADD))
    return HTTP_PROTOCOL;
  if (w->length < 0 &&
      !WinHttpAddRequestHeaders(w->request, L"Transfer-Encoding: chunked", DWORD(-1), WINHTTP_ADDREQ_FLAG_ADD))
    return HTTP_PROTOCOL;
  if (!WinHttpSendRequest(w->request, nullptr, 0, nullptr, 0, length, reinterpret_cast<DWORD_PTR>(w)))
    return failure(GetLastError());
  result = wait_for(w, WINHTTP_CALLBACK_STATUS_SENDREQUEST_COMPLETE);
  if (result) return result;
  if (w->generated) {
    result = generate(w);
    if (result && result != HTTP_NETWORK) return result;
    // An early response may interrupt the write. Ask for the pending response.
    HTTP_LOCK(s->port);
    http_stop_source(s);
    w->error = 0;
    bool stop = s->cancelled || s->end;
    HTTP_UNLOCK(s->port);
    if (stop) return HTTP_NETWORK;
  } else for (DWORD at = 0; at < length; at += w->count) {
    DWORD n = std::min<DWORD>(65536, length - at);
    if (w->stream) {
      int got = nb_up_read(w->source, (int)at, w->buffer, sizeof(w->buffer));
      if (got <= 0) return HTTP_INVALID;
      n = (DWORD)got;
    }
    if (!WinHttpWriteData(w->request, w->stream ? w->buffer : w->body.data() + at, n, nullptr))
      return failure(GetLastError());
    result = wait_for(w, WINHTTP_CALLBACK_STATUS_WRITE_COMPLETE);
    if (result || !w->count) return result ? result : HTTP_NETWORK;
  }
  if (!WinHttpReceiveResponse(w->request, nullptr)) return failure(GetLastError());
  result = wait_for(w, WINHTTP_CALLBACK_STATUS_HEADERS_AVAILABLE);
  if (result) return result;
  if (!nb_up_same(w->source)) return HTTP_INVALID;
  result = receive_head(w);
  if (result) return result;
  for (;;) {
    result = wait_for(w, 0);
    if (result) return result;
    HTTP_LOCK(s->port);
    DWORD room = static_cast<DWORD>(HTTP_WINDOW - s->count);
    HTTP_UNLOCK(s->port);
    DWORD n = std::min<DWORD>(sizeof(w->buffer), room);
    if (!WinHttpReadData(w->request, w->buffer, n, nullptr)) return failure(GetLastError());
    result = wait_for(w, WINHTTP_CALLBACK_STATUS_READ_COMPLETE);
    if (result) return result;
    if (!w->count) return s->expected >= 0 && s->expected != s->downloaded ? HTTP_NETWORK : HTTP_DONE;
  }
}

DWORD WINAPI run(void *ptr) {
  auto *w = static_cast<Work *>(ptr);
  auto *s = w->slot;
  int code;
  try {
    for (;;) {
      code = transfer(w);
      if (code != HTTP_FOLLOW) break;
      WinHttpCloseHandle(w->request);
      WaitForSingleObject(w->closed, INFINITE);
      WinHttpCloseHandle(w->connection);
      w->request = w->connection = nullptr;
      w->registered = false;
      ResetEvent(w->closed);
      code = wait_for(w, 0);
      if (code) break;
    }
  } catch (const std::bad_alloc &) {
    code = HTTP_LIMIT;
  }
  HTTP_LOCK(s->port);
  s->work = nullptr;
  http_end(s, code);
  HTTP_UNLOCK(s->port);
  if (w->request) {
    WinHttpCloseHandle(w->request);
    if (w->registered) WaitForSingleObject(w->closed, INFINITE);
  }
  if (w->connection) WinHttpCloseHandle(w->connection);
  http_session_close(s->port->session);
  delete w;
  http_release(s);
  return 0;
}
} // namespace

static void http_drop_block(void *owner) { free(owner); }
static void http_copy_block(void *owner, size_t off, size_t size, uint8_t *out) {
  memcpy(out, static_cast<uint8_t *>(owner) + off, size);
}

static void http_unpark(NbHttpSlot *s) {
  if (s->work) SetEvent(static_cast<Work *>(s->work)->wake);
}
static void http_control(NbHttpSlot *s, bool cancel) {
  if (s->work && (cancel || !s->paused)) SetEvent(static_cast<Work *>(s->work)->wake);
}

static void http_session_close(void *ptr) {
  auto *pool = static_cast<Session *>(ptr);
  if (!InterlockedDecrement(&pool->refs)) {
    WinHttpCloseHandle(pool->handle);
    delete pool;
  }
}

int64_t nb_http_client(const uint8_t *config, int size) {
  if (size && config[0] == 'S') return -1;
  auto *pool = new (std::nothrow) Session();
  if (!pool) return 0;
  pool->handle = WinHttpOpen(L"NativeBit", size ? WINHTTP_ACCESS_TYPE_NO_PROXY : WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                            WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, WINHTTP_FLAG_ASYNC);
  if (!pool->handle) { delete pool; return 0; }
  auto *p = static_cast<NbHttpPort *>(calloc(1, sizeof(NbHttpPort)));
  if (!p || !nb_proxy_init(&p->proxy, config, size) || !WinHttpSetTimeouts(pool->handle, 0, 15000, 0, 0)) {
    http_session_close(pool);
    free(p);
    return 0;
  }
  p->session = pool;
  p->refs = 1;
  return reinterpret_cast<int64_t>(p);
}

int64_t nb_http_start(int64_t handle, const uint8_t *text, int32_t size, const uint8_t *body,
                      int32_t length, int32_t limit, int32_t head_limit, int32_t idle,
                      int32_t total, int32_t hops, int32_t upload) {
  auto *p = reinterpret_cast<NbHttpPort *>(handle);
  auto *w = new (std::nothrow) Work;
  if (!w || !w->wake || !w->closed) { delete w; return 0; }
  try {
    w->fields.assign(reinterpret_cast<const char *>(text), size);
    w->stream = length < 0;
    w->length = w->stream ? 0 : length;
    if (length) w->body.assign(body, body + (w->stream ? -length : length));
  } catch (const std::bad_alloc &) {
    delete w;
    return 0;
  }
  auto *s = http_slot(p, limit, head_limit, idle, total);
  if (!s) { delete w; return 0; }
  s->hops = hops;
  s->upload_left = upload - w->length;
  s->work = w;
  w->slot = s;
  InterlockedIncrement(&static_cast<Session *>(p->session)->refs);
  if (!QueueUserWorkItem(run, w, WT_EXECUTELONGFUNCTION)) {
    http_session_close(p->session);
    delete w;
    http_release(s);
    http_release(s);
    return 0;
  }
  return reinterpret_cast<int64_t>(s);
}
