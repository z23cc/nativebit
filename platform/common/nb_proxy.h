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

#if defined(_WIN32) && defined(__cplusplus)
#include <windows.h>
#include <winhttp.h>
#include <string>
// Credentials belong to WinHTTP's proxy space, never to the request header list.
static inline bool nb_win_route(HINTERNET request, const NbProxy *proxy, const std::wstring &host) {
  if (!proxy->mode) return true;
  char name[1024];
  if (!WideCharToMultiByte(CP_UTF8, 0, host.c_str(), -1, name, sizeof(name), nullptr, nullptr)) return false;
  bool direct = nb_direct(proxy, name);
  WINHTTP_PROXY_INFO route{WINHTTP_ACCESS_TYPE_NO_PROXY, nullptr, nullptr};
  std::wstring endpoint;
  if (!direct) {
    if (strchr(proxy->host, ':')) endpoint += L"[";
    endpoint.append(proxy->host, proxy->host + strlen(proxy->host));
    endpoint += strchr(proxy->host, ':') ? L"]:" : L":";
    endpoint.append(proxy->port, proxy->port + strlen(proxy->port));
    route = {WINHTTP_ACCESS_TYPE_NAMED_PROXY, endpoint.data(), nullptr};
  }
  if (!WinHttpSetOption(request, WINHTTP_OPTION_PROXY, &route, sizeof(route))) return false;
  if (direct || !*proxy->user) return true;
  std::wstring user(proxy->user, proxy->user + strlen(proxy->user));
  std::wstring secret(proxy->password, proxy->password + strlen(proxy->password));
  return WinHttpSetCredentials(request, WINHTTP_AUTH_TARGET_PROXY, WINHTTP_AUTH_SCHEME_BASIC,
                               user.c_str(), secret.c_str(), nullptr) != FALSE;
}
#endif

#if defined(__APPLE__) && defined(__OBJC__)
#import <Network/NSURLSession+Network.h>
#include <arpa/inet.h>
// Network.framework always exempts loopback, even with failover disabled.
// Refuse that implicit direct route unless the caller opted into bypass.
static inline bool nb_loopback(NSString *host) {
  NSString *name = [host.lowercaseString stringByTrimmingCharactersInSet:
      [NSCharacterSet characterSetWithCharactersInString:@"[]."]];
  if ([name isEqual:@"localhost"] || [name hasSuffix:@".localhost"]) return true;
  const char *s = name.UTF8String;
  struct in_addr ip;
  struct in6_addr v6;
  if (!s || inet_aton(s, &ip)) return !s || (ntohl(ip.s_addr) >> 24) == 127;
  return inet_pton(AF_INET6, s, &v6) == 1 &&
      (IN6_IS_ADDR_LOOPBACK(&v6) || (IN6_IS_ADDR_V4MAPPED(&v6) && v6.s6_addr[12] == 127));
}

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
