#pragma once
#include <cstdint>
#include <cwchar>
#include <string>
#include <unordered_set>
#include <utility>
#include <vector>

// What the page may load and show, in plain values. WebView2 reports events for several
// navigations in any order, so test_win_web_state.cpp plays them on every host.
struct NbWebState {
  using W=std::wstring;
  enum Op { Load=1, Inline, Back=4, Forward, Reload };
  enum Start { Fresh, Again, History };
  enum Do { Cancel=1, Refuse=2, Release=4, Halt=8, Blank=16, Show=32, Hold=64, Stamp=128 };
  // The app's command. Only its own navigation, the next command, a stop or a close ends it.
  struct Command {
    int op=0;
    W url;
    uint64_t id=0, deadline=0;
    bool sent=false, retried=false;
    std::vector<std::pair<W,W>> headers{};
    bool away=false; // A redirect has left the origin. The headers do not come back.
  } command;
  struct Pending {
    uint64_t id=0;
    W url;
    int kind=0;
    bool allowed=false, asked=false;
    uint64_t deadline=0;
    int http=0;
    bool fetched=false;
  } pending;
  struct Document {
    uint64_t id=0;
    W url,title;
    int generation=0;
  } doc;
  std::unordered_set<W> granted,refused;
  uint64_t local=0, clearing=0, stamped=0; // The last one is the latest with headers.
  int serial=0, error=0;
  bool hidden=false, blank=false, saturated=false;
  bool covered=false; // The document may not show. An empty one follows if no request replaces it.

  static W address(const W& u) { return u.substr(0,u.find(L'#')); }
  static W origin(const W& u) { return u.substr(0,u.find_first_of(L"/?#",8)); }
  // The browser escapes a few characters that the shared address check lets through.
  static bool same(const W& ours,const W& theirs) {
    size_t j=0;
    for (wchar_t c : ours) {
      if (j<theirs.size() && theirs[j]==c) { ++j; continue; }
      wchar_t code[4];
      swprintf(code,4,L"%%%02X",unsigned(c));
      if (!wcschr(L"'^{|}",c) || theirs.compare(j,3,code)!=0) return false;
      j+=3;
    }
    return j==theirs.size();
  }
  bool load() const { return command.op==Load || command.op==Inline; }
  // The browser has not named the navigation of the command yet.
  bool owed() const { return command.op && !command.id; }
  bool flying() const { return owed() && command.sent; }
  // Stop would also take a command that has not started.
  int halt() const { return blank || flying() ? 0 : Halt; }
  void grant(const W& u) {
    if (granted.size()>=32) granted.erase(granted.begin());
    granted.insert(address(u));
    refused.erase(address(u));
  }
  int rest() {
    if (!covered || pending.id || command.op) return 0;
    covered=false;
    blank=true;
    return Blank;
  }
  int drop(int reason) {
    if (!pending.id) return 0;
    W key=address(pending.url);
    if (!pending.allowed) granted.erase(key);
    if (reason && pending.id!=local && !(pending.allowed && pending.id==command.id)) {
      if (refused.size()<32) refused.insert(key);
      else saturated=true;
    }
    // The page committed before its answer.
    if (reason && hidden && doc.id==pending.id) { covered=true; doc.url.clear(); }
    pending={};
    return Refuse;
  }
  int end(int reason) {
    if (command.id && command.id==pending.id) command={};
    int todo=drop(reason);
    error=reason;
    return todo|rest();
  }
  int start(uint64_t id,const W& url,Start kind,bool redirected,uint64_t now) {
    if (blank && url==L"about:blank") { clearing=id; blank=false; return 0; }
    // Its headers would come along, and the app no longer wants it.
    if (redirected && id==stamped && id!=command.id) return (id==pending.id ? drop(6) : 0)|Cancel;
    bool mine=!redirected && flying() &&
      (load() ? kind!=History && same(command.url,url) : kind==(command.op==Reload ? Again : History));
    bool text=mine && command.op==Inline, hop=redirected && id==pending.id;
    if (!text && url.compare(0,8,L"https://")!=0) {
      if (hop) return end(4)|Cancel;
      if (mine) command={};
      error=4;
      return Cancel;
    }
    // A document that may not show cannot stay by asking for the next one.
    if ((covered || blank) && !mine && !hop) return Cancel;
    bool approved=mine && load();
    int todo=drop(6);
    // The command came after a waiting empty document and takes its place.
    if (mine) { command.id=id; blank=false; }
    if (approved) command.url=url;
    if (text) local=id;
    else if (approved) grant(url);
    else granted.erase(address(url));
    pending={id,url,redirected ? 5 : kind==History ? 3 : kind==Again && url==doc.url ? 4 : 2,
             approved,false,now+(approved ? 60000 : 10000)};
    ++serial;
    error=0;
    return todo;
  }
  int request(const W& url,bool get,uint64_t now) {
    W u=address(url);
    if (!pending.id || u!=address(pending.url)) return saturated || refused.count(u) ? Refuse : 0;
    const bool first=!std::exchange(pending.fetched,true);
    if (first && !get && pending.allowed && pending.id==command.id && command.op==Load) {
      // The command only gets. A form of the page came first, and the command still has to start.
      // Later requests are those of frames.
      command.id=0;
      granted.erase(u);
      pending.allowed=pending.asked=false;
      pending.deadline=now+10000;
      ++serial;
    }
    int todo=pending.allowed ? 0 : Hold;
    if (first && pending.id==command.id && !command.headers.empty()) {
      command.away=command.away || origin(u)!=origin(command.url);
      if (!command.away) { todo|=Stamp; stamped=command.id; }
    }
    return todo;
  }
  // The document changes whatever the app has said, also when it comes late.
  int commit(uint64_t id,const W& url,bool bad) {
    bool local_site=!hidden && !doc.url.empty() && origin(url)==origin(doc.url);
    bool match=id && id==pending.id, mine=id && id==command.id, text=id && id==local;
    bool ok=!bad && (text || granted.count(address(url)) || (mine && load() && address(url)==address(command.url)));
    doc={id,text ? W{} : url,{},doc.generation+1};
    refused.clear();
    saturated=false;
    if (mine) command={};
    if (id && id==clearing) { doc.url.clear(); return 0; }
    if (ok) {
      covered=hidden=false;
      if (!match) return Show;
      error=0;
      return drop(0)|Show;
    }
    hidden=true;
    // A service worker can commit before a request or an answer.
    if (!bad && local_site && match && !pending.allowed && address(url)==address(pending.url)) return 0;
    covered=true;
    doc.url.clear();
    int todo=match ? drop(0) : 0;
    if (match || mine || (!pending.id && !load())) error=bad ? 5 : 1;
    return todo|rest();
  }
  int complete(uint64_t id,int reason) {
    bool match=id==pending.id, mine=id==command.id;
    if (!id || (!match && !mine) || id==doc.id) return 0;
    if (mine && reason==6 && command.op==Load && !command.retried) {
      command={Load,command.url,0,0,false,true,std::move(command.headers)};
      return match ? drop(0) : 0;
    }
    if (match) return end(reason);
    command={};
    error=reason;
    return rest();
  }
  // The document changed its address without a navigation.
  int moved(const W& url) {
    if (doc.url.empty() || origin(url)!=origin(doc.url)) return 0;
    doc.url=url;
    // Only a load with a fragment can end this way. The page itself may take any address of its site.
    if (flying() && (!load() || (command.url.find(L'#')!=W::npos && same(command.url,url)))) {
      command={};
      error=0;
    }
    return 0;
  }
  int answer(int reason,uint64_t now) {
    if (reason) {
      int todo=end(reason);
      return todo|halt();
    }
    grant(pending.url);
    pending.allowed=true;
    pending.deadline=now+60000;
    if (doc.id!=pending.id) return Release;
    if (command.id==pending.id) command={};
    pending={};
    error=0;
    covered=hidden=false;
    return Release|Show;
  }
  uint64_t due() const { return pending.id ? pending.deadline : command.sent ? command.deadline : 0; }
  int expire() {
    if (pending.id) return answer(8,0);
    bool wanted=load();
    command={};
    if (wanted) error=8;
    int todo=rest();
    return wanted ? todo|halt() : todo;
  }
  void order(int op,const W& url) { command={op,url}; }
  // Right before the call to the browser.
  int send(uint64_t now) {
    int todo=pending.id && !blank ? Halt : 0;
    todo|=drop(6);
    command.sent=true;
    command.deadline=now+60000;
    return todo;
  }
  int stop(int reason) {
    command={};
    int todo=end(reason);
    return todo|halt();
  }
  int refuse(const W& url,int reason) {
    W key=address(url);
    granted.erase(key);
    if (load() && address(command.url)==key) command={};
    if (pending.id && address(pending.url)==key) return answer(reason,0);
    error=reason;
    return rest();
  }
  // The view's own inline and empty documents are not steps of the history. Beside such an entry the
  // page before it counts as the current one. The answer of Page.getNavigationHistory lists them all.
  static int entry(const W& json,int step) {
    static const W current=L"\"currentIndex\":", number=L"\"id\":", link=L"\"url\":\"";
    size_t at=json.find(current);
    if (at==W::npos) return 0;
    long index=wcstol(json.c_str()+at+current.size(),nullptr,10);
    int here=0, before=0;
    // An unescaped quote cannot stand in a title, so these keys are the list's own.
    for (long i=0; (at=json.find(number,at))!=W::npos; ++i) {
      int id=int(wcstol(json.c_str()+at+number.size(),nullptr,10));
      at=json.find(link,at);
      if (at==W::npos) break;
      if (json.compare(at+link.size(),8,L"https://")!=0) continue;
      if (i>index) return step>0 ? id : before;
      before=here;
      here=id;
    }
    return step>0 ? 0 : before;
  }
};
