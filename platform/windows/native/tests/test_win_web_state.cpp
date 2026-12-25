#include "../nb_win_web_state.h"
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <set>
#include <utility>
#include <vector>

using S=NbWebState;
using W=std::wstring;
static std::string scene;
#define CHECK(x) do { if (!(x)) { printf("%s\nFAIL %s:%d %s\n",scene.c_str(),__FILE__,__LINE__,#x); std::abort(); } } while (0)

static const W U=L"https://a.test/app", P=L"https://b.test/page", OLD=L"https://a.test/old", BAD=L"https://b.test/bad",
               INNER=L"data:text/html;base64,QQ==", BEFORE=L"https://a.test/before";

// A browser with one navigation at a time. It names a cancelled one only when `pump` says so.
struct Browser {
  S s;
  std::set<W> said;  // What the app has allowed, by its own command or by an answer.
  bool link=true, blanked=false, live=false;
  int sends=0, ends=0, generation=0;
  uint64_t next=1, running=0;
  W target;
  bool post=false;
  std::vector<uint64_t> lost;

  void see(int todo,bool sending=false) {
    CHECK(!(todo&(S::Halt|S::Blank)) || sending || !s.flying());
    if (todo&S::Blank) {
      CHECK(!s.pending.id && !s.command.op);
      CHECK(s.hidden && s.doc.url.empty() && s.error);
      blanked=true;
    }
    if (todo&S::Halt) stopped();
    if (live && !s.command.op) { live=false; ++ends; }
    if (generation!=s.doc.generation || (todo&S::Show)) CHECK(s.hidden || (todo&S::Show));
    generation=s.doc.generation;
    if (todo&S::Show) CHECK(s.doc.id==s.local ? s.doc.url.empty() : said.count(S::address(s.doc.url))==1);
    if (s.covered) CHECK(s.hidden && s.doc.url.empty() && (s.pending.id || s.command.op));
  }
  void stopped() { if (running) lost.push_back(running); running=0; }
  void command(int op,const W& url) {
    if (op==S::Load) { s.grant(url); said.insert(url); }
    s.order(op,url);
    live=true;
    send();
  }
  void send() {
    CHECK(s.owed() && !s.command.sent);
    see(s.send(1),true);
    ++sends;
  }
  bool begin(const W& url,S::Start kind,bool form=false) {
    stopped();
    uint64_t id=next++;
    int op=s.command.op, todo=s.start(id,url,kind,false,1);
    see(todo);
    CHECK(s.command.op==op);
    if (todo&S::Cancel) return false;
    // A new question takes the old answer back.
    if (s.pending.allowed) said.insert(S::address(url));
    else said.erase(S::address(url));
    running=id; target=url; post=form;
    return true;
  }
  // The document request, and the answer if the app has to give one.
  void fetch() {
    if (running==s.local) return;
    int first=s.request(target,!post,1);
    see(0);
    if (s.pending.id!=running || first!=S::Hold) {
      // Only the app's own GET goes out without a question.
      CHECK(first==S::Refuse || (s.pending.allowed && said.count(S::address(target))));
      if (s.pending.allowed && s.pending.id==s.command.id && s.load()) CHECK(!post);
      return;
    }
    if (!s.pending.asked) {
      s.pending.asked=true;
      W url=S::address(s.pending.url);
      if (link) said.insert(url);
      else said.erase(url);
      see(s.answer(link ? 0 : 1,1));
    }
  }
  void lose() {
    for (auto id : std::exchange(lost,{})) {
      auto before=s.command;
      auto other=s.pending.id;
      see(s.complete(id,6));
      if (id==before.id) {
        CHECK(s.owed()==(before.op==S::Load && !before.retried));
        if (!s.owed()) CHECK(s.error==6);
      } else CHECK(s.command.op==before.op && s.command.id==before.id);
      if (id!=other) CHECK(s.pending.id==other);
    }
  }
  void finish() {
    if (!running) return;
    fetch();
    if (!running) return;
    uint64_t id=std::exchange(running,0);
    bool mine=id==s.command.id;
    see(s.commit(id,target,false));
    if (mine) CHECK(!s.command.op);
    see(s.complete(id,5));
  }
  void late(const W& url,bool bad) {
    uint64_t id=next++;
    auto before=s.command;
    auto other=s.pending.id;
    int shown=s.doc.generation;
    int todo=s.commit(id,url,bad);
    see(todo);
    bool may=!bad && said.count(url);
    CHECK(s.doc.generation==shown+1 && s.hidden==!may);
    CHECK(s.pending.id==other && s.command.op==before.op && s.command.id==before.id);
    CHECK(((todo&S::Blank)!=0)==(!may && !other && !before.op));
  }
};

static void interleave() {
  struct Page { const W* url; S::Start kind; bool form; };
  const Page pages[]={{&P,S::Fresh,false},{&P,S::History,false},{&P,S::Fresh,true},{&U,S::Fresh,false},
                      {&U,S::Again,false},{&U,S::History,false},{&U,S::Fresh,true}};
  int played=0;
  for (int op : {S::Load,S::Inline,S::Back}) for (const auto& page : pages) for (int late=0; late<4; ++late)
  for (bool link : {false,true}) for (bool slow : {false,true}) for (int again=0; again<2; ++again) {
    int order[]={0,1,2,3};
    do {
      Browser b;
      char text[160];
      snprintf(text,160,"op=%d page=%d late=%d link=%d slow=%d again=%d order=%d%d%d%d",op,int(&page-pages),late,link,slow,
               again,order[0],order[1],order[2],order[3]);
      scene=text;
      // The page has been at OLD and shows BEFORE.
      for (auto& u : {OLD,BEFORE}) { b.command(S::Load,u); b.begin(u,S::Fresh); b.finish(); }
      b.link=link;
      b.sends=b.ends=0;
      const W own=op==S::Load ? U : op==S::Inline ? INNER : OLD;
      b.command(op,own);
      bool first=op==S::Load && page.url==&U && page.kind!=S::History && !page.form;
      for (int step : order) {
        if (step==0) {
          bool bound=b.s.command.id!=0;
          b.begin(own,op==S::Back ? S::History : S::Fresh);
          // Only a start of the page that looks the same can take its place.
          if (op!=S::Back) CHECK(b.s.pending.allowed || (first && bound));
        } else if (step==1) {
          int mine=b.s.command.id!=0;
          if (b.begin(*page.url,page.kind,page.form)) {
            if (page.form) { b.fetch(); CHECK(mine || op!=S::Load || b.s.owed()); }
            else CHECK(!b.s.pending.allowed || (first && !mine));
          }
        } else if (step==3) {
          // The page takes the address with pushState.
          auto before=b.s.command;
          b.see(b.s.moved(U));
          if (op!=S::Back) CHECK(b.s.command.op==before.op && b.s.command.id==before.id);
        } else if (late) b.late(late==1 ? OLD : late==2 ? BAD : OLD,late==3);
        if (!slow) b.lose();
        if (b.s.owed() && !b.s.command.sent) b.send();
      }
      if (again) b.begin(P,S::Fresh);
      for (int i=0; i<6; ++i) {
        if (b.s.owed() && !b.s.command.sent) b.send();
        if (b.s.flying()) b.begin(own,op==S::Back ? S::History : S::Fresh);
        if (i%2==int(slow)) b.lose();
        else b.finish();
      }
      CHECK(!b.s.pending.id && !b.s.command.op && b.ends==1 && b.sends<=2);
      if (op==S::Load && !again) CHECK(!b.s.hidden && b.s.doc.url==U && b.s.error==0);
      if (op!=S::Load) CHECK(b.sends==1);
      CHECK(!b.s.hidden || b.blanked || b.s.blank);
      ++played;
    } while (std::next_permutation(order,order+4));
  }
  printf("%d interleavings\n",played);
}

static void rules() {
  scene="start A, start B, complete A, twice";
  Browser b;
  b.command(S::Load,U);
  b.begin(U,S::Fresh);
  b.begin(P,S::Fresh);
  b.lose();
  CHECK(b.s.owed() && !b.s.command.sent && b.s.pending.url==P);
  b.send();
  b.begin(U,S::Fresh);
  b.lost.clear();
  b.begin(P,S::Fresh);
  uint64_t other=b.s.pending.id;
  b.lose();
  CHECK(!b.s.command.op && b.s.error==6 && b.s.pending.id==other && b.sends==2);

  scene="an address that the app forbids is not sent again";
  b=Browser();
  b.command(S::Load,U);
  b.begin(U,S::Fresh);
  b.begin(P,S::Fresh);
  b.see(b.s.refuse(U,1));
  b.lose();
  CHECK(!b.s.command.op && b.s.pending.url==P);

  // The end of a redirect that the app or the view stops is no reason to send the load again.
  for (const wchar_t* to : {L"http://a.test/",L"https://b.test/bad"}) {
    scene="redirect";
    S s;
    s.grant(U);
    s.order(S::Load,U);
    s.send(1);
    s.start(1,U,S::Fresh,false,1);
    int todo=s.start(1,to,S::Fresh,true,1);
    bool open=to[4]==L's';
    CHECK(((todo&S::Cancel)!=0)==!open);
    if (open) { CHECK(s.pending.kind==5 && !s.pending.allowed && s.command.id==1); s.answer(1,1); }
    s.complete(1,6);
    CHECK(!s.command.op && !s.pending.id && s.error==(open ? 1 : 4));
  }

  scene="a redirect of the page to the address of the command";
  b=Browser();
  b.begin(P,S::Fresh);
  uint64_t moved=b.s.pending.id;
  b.command(S::Load,U);
  b.see(b.s.start(moved,U,S::Fresh,true,1));
  CHECK(b.s.owed() && !b.s.pending.allowed && b.s.pending.kind==5);
  b.begin(U,S::Fresh);
  CHECK(!b.s.owed() && b.s.pending.allowed);

  scene="a frame posts to the address of the load";
  CHECK(b.s.request(U,true,1)==0 && b.s.request(U,false,1)==0 && b.s.command.id && b.s.pending.allowed);

  scene="a load takes the place of the empty document";
  Browser c;
  c.late(BAD,false);
  CHECK(c.blanked && c.s.blank);
  c.command(S::Load,U);
  c.begin(U,S::Fresh);
  c.finish();
  CHECK(!c.s.hidden && c.begin(P,S::Fresh) && !c.s.pending.allowed);

  scene="a refused document while Back has not started";
  c=Browser();
  c.command(S::Back,L"");
  c.s.commit(50,BAD,false);
  CHECK(c.s.hidden && c.s.error==1 && !c.s.blank);
  c.see(c.s.expire());
  CHECK(c.blanked && c.s.error==1);

  scene="a question about the same address does not take the command's own answer";
  uint64_t own=b.s.command.id;
  b.begin(U,S::History);
  CHECK(!b.s.pending.allowed && b.s.pending.kind==3);
  b.said.insert(U);
  b.see(b.s.commit(own,U,false));
  CHECK(!b.s.hidden && b.s.doc.url==U && !b.s.command.op && b.s.pending.id>own);

  // The refused document is hidden at once. The running request decides what follows.
  for (int way=0; way<4; ++way) {
    scene="late refused document";
    b=Browser();
    b.begin(P,S::Fresh);
    b.fetch();
    b.late(BAD,false);
    CHECK(b.s.hidden && !b.blanked && b.s.error==0 && b.s.pending.url==P);
    CHECK(!b.begin(BAD,S::Fresh) && b.s.pending.url==P);
    int todo=0;
    if (way==0) todo=b.s.commit(b.s.pending.id,P,false);
    else if (way==1) todo=b.s.complete(b.s.pending.id,5);
    else if (way==2) todo=b.s.expire();
    else todo=b.s.commit(b.s.pending.id,P,true);
    b.see(todo);
    CHECK(b.blanked==(way>0) && b.s.error==(way==0 ? 0 : way==2 ? 8 : 5) && b.s.hidden==(way>0));
    if (!way) continue;
    CHECK(b.s.start(90,L"about:blank",S::Fresh,false,1)==0);
    b.s.commit(90,L"about:blank",false);
    CHECK(b.s.hidden && b.s.doc.url.empty() && b.s.error && !b.s.pending.id);
  }

  // A service worker commits before the answer.
  for (int way=0; way<3; ++way) {
    scene="worker";
    b=Browser();
    b.command(S::Load,U);
    b.begin(U,S::Fresh);
    b.finish();
    const W next=L"https://a.test/next";
    b.begin(next,S::Fresh);
    b.running=0;
    CHECK(b.s.commit(b.s.pending.id,next,false)==0 && b.s.hidden && b.s.pending.id);
    CHECK(b.s.complete(b.s.pending.id,5)==0);
    if (way==0) b.said.insert(next);
    int todo=way==2 ? b.s.expire() : b.s.answer(way,1);
    b.see(todo);
    CHECK(b.s.hidden==(way>0) && b.blanked==(way>0) && b.s.error==(way==2 ? 8 : way));
  }

  // The headers of a load go with its own requests, and no longer once it has left the origin.
  const W deep=L"https://a.test/deep?x";
  struct Hop { W url; bool stamped; };
  for (bool retried : {false,true}) for (const auto& way : std::vector<std::vector<Hop>>{
      {{deep,true}},{{P,false},{U,false}},{{deep,true},{L"https://a.test:444/app",false},{deep,false}}}) {
    scene="headers";
    S s;
    uint64_t id=1;
    s.grant(U);
    s.order(S::Load,U);
    s.command.headers={{L"X",L"1"}};
    s.send(1);
    s.start(id,U,S::Fresh,false,1);
    if (retried) {
      s.start(id,P,S::Fresh,true,1);
      CHECK(s.request(P,true,1)==S::Hold && s.command.away);
      s.pending.id=0;
      s.complete(id,6);
      CHECK(s.owed());
      s.send(1);
      s.start(++id,U,S::Fresh,false,1);
    }
    CHECK(s.request(U,true,1)==S::Stamp);
    CHECK(s.request(U,true,1)==0); // A frame with the same address.
    CHECK(!(s.request(L"https://a.test/frame",true,1)&S::Stamp));
    for (const auto& hop : way) {
      s.start(id,hop.url,S::Fresh,true,1);
      CHECK(s.request(hop.url,true,1)==(hop.stamped ? S::Hold|S::Stamp : S::Hold));
      s.answer(0,1);
    }
    s.commit(id,way.back().url,false);
    CHECK(s.command.headers.empty() && !s.hidden);
    // The page's own request for the same address, and its form.
    s.start(++id,U,S::Again,false,1);
    CHECK(s.request(U,true,1)==S::Hold);
    s.order(S::Load,deep);
    s.command.headers={{L"X",L"1"}};
    s.send(1);
    s.grant(deep);
    s.start(++id,deep,S::Fresh,false,1);
    CHECK(s.request(deep,false,1)==S::Hold);
  }
  // The app has moved on, but the browser still follows a redirect of the load with headers.
  for (int next : {int(S::Load),int(S::Back),0}) for (bool sent : {false,true}) {
    scene="headers of a load that is over";
    S s;
    s.grant(U);
    s.order(S::Load,U);
    s.command.headers={{L"X",L"1"}};
    s.send(1);
    s.start(1,U,S::Fresh,false,1);
    CHECK(s.request(U,true,1)==S::Stamp);
    if (next) s.order(next,next==S::Load ? deep : W{});
    else s.stop(6);
    if (next && sent) s.send(1);
    CHECK((s.start(1,P,S::Fresh,true,1)&S::Cancel) && !s.pending.id && s.owed()==(next!=0));
  }

  scene="commands without a start";
  S s;
  s.grant(U);
  s.order(S::Load,U);
  CHECK(!s.due());
  s.send(1);
  CHECK(s.due()==60001);
  s.expire();
  CHECK(!s.command.op && s.error==8);
  s=S();
  s.doc={3,U+L"#a",{},1};
  s.order(S::Load,U+L"#b");
  s.send(1);
  s.moved(U+L"#c");
  CHECK(s.flying());
  s.moved(U+L"#b");
  CHECK(!s.command.op && !s.error && s.doc.url==U+L"#b");
}

static void values() {
  scene="values";
  CHECK(S::same(L"https://a/?q='{'",L"https://a/?q=%27%7B%27"));
  CHECK(!S::same(L"https://a/b/c",L"https://a/b%2Fc") && !S::same(L"https://a/b",L"https://a/b?"));
  auto list=[](int at,std::vector<const wchar_t*> urls) {
    W json=L"{\"currentIndex\":"+std::to_wstring(at)+L",\"entries\":[";
    for (size_t i=0; i<urls.size(); ++i)
      json+=L"{\"id\":"+std::to_wstring(i+2)+L",\"url\":\""+urls[i]+
        L"\",\"userTypedURL\":\"x\",\"title\":\"\\\",\\\"id\\\":99,\\\"url\\\":\\\"https://\",\"transitionType\":\"link\"},";
    return json+L"]}";
  };
  const wchar_t *A=L"https://a/",*B=L"https://b/",*I=L"data:text/html;x",*E=L"about:blank";
  auto both=[&](int at,std::vector<const wchar_t*> urls,int back,int forward) {
    W json=list(at,urls);
    CHECK(S::entry(json,-1)==back && S::entry(json,1)==forward);
  };
  both(1,{A,B,A},2,4);
  both(1,{A,I},0,0);         // The page before an inline one counts as the current one.
  both(2,{A,B,I},2,0);
  both(2,{A,I,B},2,0);
  both(0,{A,I,E,B},0,5);
  both(1,{A,I,B},0,4);
  both(0,{I,A},0,3);
  CHECK(S::entry(L"",1)==0);
}

int main() {
  interleave();
  rules();
  values();
  puts("WIN_WEB_STATE_PASS");
}
