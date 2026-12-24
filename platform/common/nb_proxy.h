#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <string.h>

// The validated descriptor is separate from request text. Own the strings for
// the lifetime of the client, including outstanding callbacks after close.
typedef struct {
  char mode, bytes[8192];
  const char *host, *port, *user, *password, *bypass;
} NbProxy;

static inline bool nb_proxy_init(NbProxy *p, const uint8_t *config, int size) {
  if (!size) return true;
  if (size < 1 || size > 8190) return false;
  p->mode = (char)config[0];
  if (p->mode == 'D') return true;
  if (p->mode != 'H' && p->mode != 'S') return false;
  memcpy(p->bytes, config + 1, size - 1);
  const char *end = p->bytes + size - 1;
  p->host = p->bytes;
  p->port = p->host + strlen(p->host) + 1;
  if (p->port >= end) return false;
  p->user = p->port + strlen(p->port) + 1;
  if (p->user >= end) return false;
  p->password = p->user + strlen(p->user) + 1;
  if (p->password >= end) return false;
  p->bypass = p->password + strlen(p->password) + 1;
  return p->bypass <= end;
}

// Compare the parsed host only. No resolver, platform wildcard expansion or port.
static inline bool nb_direct(const NbProxy *p, const char *host) {
  if (!p->mode || p->mode == 'D') return p->mode == 'D';
  size_t n = strlen(host);
  if (n > 1 && host[0]=='[' && host[n-1]==']') { ++host; n -= 2; }
  if (n && host[n-1]=='.') --n;
  for (const char *q=p->bypass; *q; q+=strlen(q)+1) {
    if (*q=='*') return true;
    bool suffix = *q=='.';
    const char *name=q+suffix;
    size_t m=strlen(name);
    if (m && name[m-1]=='.') --m;
    if (!m || n<m || (n>m && (!suffix || host[n-m-1]!='.'))) continue;
    size_t i=0;
    for (; i<m; ++i) {
      unsigned char a=host[n-m+i], b=name[i];
      if (a!=b && !(a>='A' && a<='Z' && a+32==b) && !(b>='A' && b<='Z' && b+32==a)) break;
    }
    if (i==m) return true;
  }
  return false;
}

#if defined(__APPLE__) || (defined(_WIN32) && defined(__cplusplus))
#ifdef _WIN32
#include <windows.h>
#include <ws2tcpip.h>
#pragma comment(lib, "ws2_32.lib")
#else
#include <arpa/inet.h>
#endif
#include <stdlib.h>
// Network.framework and WinHTTP can silently exempt loopback even with
// explicit proxy settings. The caller's own bypass list takes precedence.
static inline bool nb_loopback(const char *host) {
  char name[1024];
  size_t n = host ? strlen(host) : 0;
  if (!n || n >= sizeof(name)) return true;
  if (*host == '[' && host[n-1] == ']') { ++host; n -= 2; }
  while (n && host[n-1] == '.') --n;
  for (size_t i = 0; i < n; ++i)
    name[i] = host[i] >= 'A' && host[i] <= 'Z' ? (char)(host[i]+32) : host[i];
  name[n] = 0;
  if (!strcmp(name,"localhost") || !strcmp(name,"loopback") ||
      (n > 10 && !strcmp(name+n-10,".localhost"))) return true;
  if (strchr(name, ':')) {
    struct in6_addr v6;
    name[strcspn(name,"%")] = 0;
    return inet_pton(AF_INET6, name, &v6) == 1 &&
        (IN6_IS_ADDR_LOOPBACK(&v6) || (IN6_IS_ADDR_V4MAPPED(&v6) && v6.s6_addr[12] == 127));
  }
  // Also catch legacy IPv4 spellings such as 127.1 and 0x7f000001.
  char *end;
  unsigned long first = strtoul(name, &end, 0);
  if (!*end) return (first >> 24) == 127;
  if (first != 127) return false;
  while (*end == '.' && end[1]) {
    char *part = end + 1;
    strtoul(part, &end, 0);
    if (end == part) return false;
  }
  return !*end;
}
#endif

#if defined(_WIN32) && defined(__cplusplus)
#include <winhttp.h>
#include <string>
static inline int nb_win_route(HINTERNET request, const NbProxy *proxy, const std::wstring &host) {
  char name[1024];
  if (!WideCharToMultiByte(CP_UTF8, 0, host.c_str(), -1, name, sizeof(name), nullptr, nullptr)) return -5;
  bool named = proxy->host && !nb_direct(proxy, name);
  if (named && nb_loopback(name)) return -8;
  DWORD off = WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_REDIRECTS;
  if (!named || !*proxy->user) off |= WINHTTP_DISABLE_AUTHENTICATION;
  if (!WinHttpSetOption(request, WINHTTP_OPTION_DISABLE_FEATURE, &off, sizeof(off))) return -5;
  if (!named) return 0; // Explicit clients already have a NO_PROXY session.
  std::wstring endpoint;
  if (strchr(proxy->host, ':')) endpoint += L"[";
  endpoint.append(proxy->host, proxy->host + strlen(proxy->host));
  endpoint += strchr(proxy->host, ':') ? L"]:" : L":";
  endpoint.append(proxy->port, proxy->port + strlen(proxy->port));
  WINHTTP_PROXY_INFO route{WINHTTP_ACCESS_TYPE_NAMED_PROXY, endpoint.data(), nullptr};
  if (!WinHttpSetOption(request, WINHTTP_OPTION_PROXY, &route, sizeof(route))) return -5;
  if (!*proxy->user) return 0;
  // Disabling authentication also suppresses explicit Basic credentials.
  // Keep the caller's credentials in the proxy space and forbid default logon.
  DWORD policy = WINHTTP_AUTOLOGON_SECURITY_LEVEL_HIGH;
  if (!WinHttpSetOption(request, WINHTTP_OPTION_AUTOLOGON_POLICY, &policy, sizeof(policy))) return -5;
  std::wstring user(proxy->user, proxy->user + strlen(proxy->user));
  std::wstring secret(proxy->password, proxy->password + strlen(proxy->password));
  return WinHttpSetCredentials(request, WINHTTP_AUTH_TARGET_PROXY, WINHTTP_AUTH_SCHEME_BASIC,
                               user.c_str(), secret.c_str(), nullptr) ? 0 : -5;
}
#endif

#if defined(__APPLE__) && defined(__OBJC__)
#import <Network/NSURLSession+Network.h>
API_AVAILABLE(macos(14.0))
static inline nw_proxy_config_t nb_proxy_config(const NbProxy *p) {
  nw_endpoint_t endpoint = nw_endpoint_create_host(p->host, p->port);
  if (!endpoint) return nil;
  nw_proxy_config_t proxy = p->mode == 'H' ? nw_proxy_config_create_http_connect(endpoint, nil)
                                          : nw_proxy_config_create_socksv5(endpoint);
  if (!proxy) return nil;
  if (*p->user) nw_proxy_config_set_username_and_password(proxy, p->user, p->password);
  nw_proxy_config_set_failover_allowed(proxy, false);
  return proxy;
}
#endif
