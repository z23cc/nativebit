// WebKitGTK 6.0 (GTK 4). Keep the loader, the policies and the view on GTK's thread.
#include <sys/stat.h>
#include <fcntl.h>
#include <set>
namespace { namespace web {
using std::string;
struct Api : media::Library {
  Api():Library("libwebkitgtk-6.0.so.4") {}
  NB_FN(webkit_web_view_get_type,GType);
  NB_FN(webkit_network_session_new_ephemeral,void*);
  NB_FN(webkit_network_session_get_default,void*);
  NB_FN(webkit_web_view_get_settings,void*,void*);
  NB_FN(webkit_web_view_set_is_muted,void,void*,int);
  NB_FN(webkit_web_view_get_uri,const char*,void*);
  NB_FN(webkit_web_view_get_title,const char*,void*);
  NB_FN(webkit_web_view_load_uri,void,void*,const char*);
  NB_FN(webkit_web_view_load_html,void,void*,const char*,const char*);
  NB_FN(webkit_web_view_stop_loading,void,void*);
  NB_FN(webkit_web_view_can_go_back,int,void*);
  NB_FN(webkit_web_view_can_go_forward,int,void*);
  NB_FN(webkit_web_view_go_back,void,void*);
  NB_FN(webkit_web_view_go_forward,void,void*);
  NB_FN(webkit_web_view_reload,void,void*);
  NB_FN(webkit_web_view_evaluate_javascript,void,void*,const char*,gssize,const char*,const char*,
        GCancellable*,GAsyncReadyCallback,void*);
  NB_FN(webkit_web_view_evaluate_javascript_finish,void*,void*,GAsyncResult*,GError**);
  NB_FN(jsc_value_to_string,char*,void*);
  NB_FN(webkit_navigation_policy_decision_get_navigation_action,void*,void*);
  NB_FN(webkit_navigation_action_get_navigation_type,int,void*);
  NB_FN(webkit_navigation_action_is_redirect,int,void*);
  NB_FN(webkit_navigation_action_get_request,void*,void*);
  NB_FN(webkit_web_view_get_user_content_manager,void*,void*);
  NB_FN(webkit_user_script_new_for_world,void*,const char*,int,int,const char*,const char* const*,const char* const*);
  NB_FN(webkit_user_script_unref,void,void*);
  NB_FN(webkit_user_content_manager_add_script,void,void*,void*);
  NB_FN(webkit_uri_request_new,void*,const char*);
  NB_FN(webkit_uri_request_get_http_headers,void*,void*);
  NB_FN(soup_message_headers_replace,void,void*,const char*,const char*);
  NB_FN(webkit_web_view_load_request,void,void*,void*);
  NB_FN(webkit_web_view_call_async_javascript_function,void,void*,const char*,gssize,GVariant*,
        const char*,const char*,GCancellable*,GAsyncReadyCallback,void*);
  NB_FN(webkit_web_view_call_async_javascript_function_finish,void*,void*,GAsyncResult*,GError**);
  NB_FN(jsc_value_to_string_as_bytes,GBytes*,void*);
  NB_FN(webkit_uri_request_get_uri,const char*,void*);
  NB_FN(webkit_response_policy_decision_is_main_frame_main_resource,int,void*);
  NB_FN(webkit_response_policy_decision_is_mime_type_supported,int,void*);
  NB_FN(webkit_response_policy_decision_get_response,void*,void*);
  NB_FN(webkit_uri_response_get_uri,const char*,void*);
  NB_FN(webkit_uri_response_get_status_code,guint,void*);
  NB_FN(webkit_uri_response_get_http_headers,void*,void*);
  NB_FN(soup_message_headers_get_one,const char*,void*,const char*);
  NB_FN(webkit_policy_decision_use,void,void*);
  NB_FN(webkit_policy_decision_ignore,void,void*);
  NB_FN(webkit_policy_decision_download,void,void*);
  NB_FN(webkit_script_dialog_get_dialog_type,int,void*);
  NB_FN(webkit_script_dialog_confirm_set_confirmed,void,void*,int);
  NB_FN(webkit_permission_request_deny,void,void*);
  NB_FN(webkit_authentication_request_cancel,void,void*);
  NB_FN(webkit_file_chooser_request_cancel,void,void*);
  NB_FN(webkit_download_get_web_view,void*,void*);
  NB_FN(webkit_download_get_response,void*,void*);
  NB_FN(webkit_download_get_received_data_length,guint64,void*);
  NB_FN(webkit_download_set_destination,void,void*,const char*);
  NB_FN(webkit_download_cancel,void,void*);
};
static Api &kit() { static Api api; return api; }

// WebKitGTK 2.52 (WTF/glib/Sandbox.cpp) checks bubblewrap itself only in
// /run/.containerenv. Elsewhere a denied namespace can abort the UI process.
static bool sandboxAvailable() {
  auto disabled=g_getenv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS");
  if ((disabled && strcmp(disabled,"0")) ||
      g_file_test("/.flatpak-info",G_FILE_TEST_EXISTS) ||
      (g_getenv("SNAP") && g_getenv("SNAP_NAME") && g_getenv("SNAP_REVISION")) ||
      g_file_test("/run/.containerenv",G_FILE_TEST_EXISTS)) return true;

  // Wait on a private context so mounting cannot dispatch unrelated GTK work.
  g_autoptr(GMainContext) context=g_main_context_new();
  g_autoptr(GCancellable) cancel=g_cancellable_new();
  g_autoptr(GSource) timeout=g_timeout_source_new(200);
  g_autoptr(GSubprocess) child=g_subprocess_new(G_SUBPROCESS_FLAGS_STDERR_SILENCE,nullptr,
    "/usr/bin/bwrap","--ro-bind","/","/","--proc","/proc","--dev","/dev",
    "--unshare-all","/usr/bin/true",nullptr);
  if (!child) return false;
  g_source_set_callback(timeout,[](void *data)->gboolean {
    g_cancellable_cancel(G_CANCELLABLE(data));
    return G_SOURCE_REMOVE;
  },cancel,nullptr);
  g_source_attach(timeout,context);
  g_main_context_push_thread_default(context);
  int status=0;
  g_subprocess_wait_check_async(child,cancel,[](GObject *p,GAsyncResult *r,void *data) {
    *static_cast<int*>(data)=g_subprocess_wait_check_finish(G_SUBPROCESS(p),r,nullptr)?1:-1;
  },&status);
  while (!status) g_main_context_iteration(context,TRUE);
  g_main_context_pop_thread_default(context);
  g_source_destroy(timeout);
  if (g_cancellable_is_cancelled(cancel)) g_subprocess_force_exit(child);
  return status==1;
}

static string str(const char *s) { return s?s:""; }
static string key(const string &url) { return url.substr(0,url.find('#')); }
static string origin(const string &url) { return url.substr(0,url.find_first_of("/?#",8)); }
static bool remote(const string &url) { return url.size()<=32768 && url.compare(0,8,"https://")==0; }

struct Event {
  int kind,id,serial=0,flags=0;
  string a={},b={},c={};
  int status=0;
  int write(int *m,uint8_t *out) const {
    m[0]=id; m[1]=serial; m[2]=flags;
    int i=3;
    for (auto s:{&a,&b,&c}) {
      int n=s->size()<=65536 ? int(s->size()) : 0;
      m[i++]=n;
      memcpy(out,s->data(),n);
      out+=n;
    }
    if (kind==15) m[5]=status;
    return kind;
  }
};

struct Document {
  int generation=0;
  string url,title;
  bool visible=false;
  unsigned read=0;
};
struct Permissions {
  std::deque<string> granted;
  bool has(const string &url) const {
    return std::find(granted.begin(),granted.end(),key(url))!=granted.end();
  }
  void set(const string &url,bool allow) {
    auto k=key(url);
    granted.erase(std::remove(granted.begin(),granted.end(),k),granted.end());
    if (allow && remote(url)) granted.push_back(k);
    if (granted.size()>32) granted.pop_front();
  }
};
struct Navigation {
  string pending,initial;
  std::map<string,string> headers;
  bool loading=false,started=false,inlinePage=false,retried=false;
  int error=0,expected=0,question=0;
  bool clearing=false;
  guint timer=0;
  string stopped;
  bool history=false;
};
struct File;
struct Page {
  Api &api=kit();
  std::weak_ptr<Views> views;
  GtkWidget *box,*view;
  Document doc;
  Permissions permits;
  Navigation nav;
  // Actions have no frame identity. A display state can track one pending
  // address, but the engine needs a separate reply for every frame.
  struct Question {
    Page *page;
    void *decision;
    Event event;
    gint64 deadline;
    guint timer=0;
    bool sent=false,plain=false;
  };
  std::map<int,Question> questions;
  // After a user gesture WebKit asks about a fragment with a synchronous
  // message, which goes ahead of a pushState that is still queued. The question
  // waits until the view names its page or that queue is empty.
  struct { void *decision; string url; guint source; } held{};
  std::deque<Event> events;
  std::map<int,std::unique_ptr<File>> files;
  int serial=0;
  bool dirty=false,ended=false,downloads;
  string requestedFile;

  Page(std::shared_ptr<Views>,int);
  ~Page();
  void wake() { if(auto v=views.lock()) v->owner->app->ledger.frame=true; }
  void post(Event e) { events.push_back(std::move(e)); wake(); }
  void changed() { dirty=true; wake(); }
  void label() {
    gtk_accessible_update_property(GTK_ACCESSIBLE(box),GTK_ACCESSIBLE_PROPERTY_LABEL,doc.title.c_str(),-1);
  }
  void show(bool visible) {
    label();
    // Placement may have reported a non-focusable child while covered.
    if (visible && !gtk_widget_get_visible(view)) post({11,1});
    doc.visible=visible;
    api.webkit_web_view_set_is_muted(view,!visible);
    gtk_widget_set_visible(view,visible);
  }
  void settle(bool ask) {
    auto p=held.decision;
    if (!p) return;
    if (held.source) g_source_remove(held.source);
    held={};
    if (ask) policy(p,0,true);
    else api.webkit_policy_decision_ignore(p);
    g_object_unref(p);
  }
  void reject() {
    settle(false);
    while (!questions.empty()) answer(questions.begin()->first,6);
  }
  void finish(int error) {
    if (nav.timer) g_source_remove(nav.timer);
    nav={};
    nav.error=error;
    changed();
  }
  void stop(int error) {
    // A load_uri action can still arrive after stop_loading, before WebKit
    // has sent LOAD_STARTED. Consume that action without asking a second time.
    string stopped=nav.expected==1?nav.initial:"";
    reject();
    finish(error);
    nav.stopped=std::move(stopped);
    api.webkit_web_view_stop_loading(view);
  }
  void timer(unsigned seconds) {
    if (nav.timer) g_source_remove(nav.timer);
    nav.timer=g_timeout_add(seconds*1000,[](void *data)->gboolean {
      auto page=static_cast<Page*>(data);
      page->nav.timer=0;
      page->stop(8);
      return G_SOURCE_REMOVE;
    },this);
  }
  void pending(const string &url) {
    nav.pending=url;
    nav.loading=true;
    nav.error=0;
    timer(60);
    changed();
  }
  void readLocation();
  void commit();
  void failed(const string &,GError *);
  void policy(void *,int,bool again=false);
  void response(void *);
  void answer(int,int);
  void terminate();
  void download(void *);
  bool fileCommand(int,int,const string &,bool);
  int command(int,int,int,string);
  int next(int *m,uint8_t *text);
  struct Script { Page *page; int id; gint64 deadline; guint timer; };
  struct Answer { int id; string text; size_t offset=0; };
  std::map<int,Script> scripts;
  std::deque<Answer> answers;
  std::set<string> names;
  bool enabled;
  void clearScripts();
  bool arm(int,int);
  void reply(int,string);
  bool evaluate(int,int,const string &);
  int pass(int *,uint8_t *);
  void load(bool refresh=false);
};
static Page *owner(void *view) {
  return view?static_cast<Page*>(g_object_get_data(G_OBJECT(view),"nativebit-page")):nullptr;
}

// A retry after a same-document move keeps its first deadline. No callback
// owns the page: WebKit can finish even after the view has been detached.
void Page::clearScripts() {
  for (auto &[id,s]:scripts) g_source_remove(s.timer);
  scripts.clear();
  answers.clear();
}
bool Page::arm(int id,int ms) {
  if (!enabled || !doc.visible || doc.url.empty() || ms<=0 || scripts.count(id)) return false;
  auto &s=scripts[id];
  s={this,id,g_get_monotonic_time()+gint64(ms)*1000,0};
  s.timer=g_timeout_add(ms,[](void *data)->gboolean {
    auto s=static_cast<Script*>(data);
    s->timer=0;
    s->page->reply(s->id,"t");
    return G_SOURCE_REMOVE;
  },&s);
  return true;
}
void Page::reply(int id,string value) {
  auto i=scripts.find(id);
  if (i==scripts.end()) return;
  if (g_get_monotonic_time()>=i->second.deadline) value="t";
  if (value!="m") {
    if (i->second.timer) g_source_remove(i->second.timer);
    scripts.erase(i);
  }
  answers.push_back({id,std::move(value)});
  wake();
}
bool Page::evaluate(int generation,int id,const string &expression) {
  if (!enabled) return false;
  auto it=scripts.find(id);
  if (doc.generation!=generation) {
    if (it!=scripts.end()) {
      g_source_remove(it->second.timer);
      scripts.erase(it);
    }
    return true;
  }
  if (!doc.visible || doc.url.empty() || it==scripts.end()) return false;
  auto body="return "+expression;
  api.webkit_web_view_call_async_javascript_function(view,body.data(),body.size(),nullptr,
    "NativeBit app",nullptr,nullptr,[](GObject *view,GAsyncResult *r,void *data) {
      int id=GPOINTER_TO_INT(data);
      g_autoptr(GError) error=nullptr;
      auto result=kit().webkit_web_view_call_async_javascript_function_finish(view,r,&error);
      auto p=owner(view);
      if (result) {
        g_autoptr(GBytes) bytes=kit().jsc_value_to_string_as_bytes(result);
        g_object_unref(result);
        if (!p || !bytes) return;
        gsize size;
        auto text=static_cast<const char*>(g_bytes_get_data(bytes,&size));
        p->reply(id,size && g_utf8_validate(text,size,nullptr)?string(text,size):"e");
      } else if (p && error) {
        auto why=strstr(error->message,"SyntaxError");
        if (why) p->reply(id,string("e")+why);
      }
    },GINT_TO_POINTER(id));
  return true;
}
int Page::pass(int *m,uint8_t *text) {
  if (answers.empty()) return 0;
  auto &a=answers.front();
  auto n=std::min<size_t>(196608,a.text.size()-a.offset);
  while (a.offset+n<a.text.size() && (a.text[a.offset+n]&0xc0)==0x80) --n;
  memcpy(text,a.text.data()+a.offset,n);
  a.offset+=n;
  m[0]=a.id;
  m[1]=a.offset<a.text.size();
  m[3]=0;
  m[4]=int(n);
  if (!m[1]) answers.pop_front();
  return 16;
}

void Page::load(bool refresh) {
  nav.expected=1;
  nav.started=false;
  pending(nav.initial);
  auto r=api.webkit_uri_request_new(nav.initial.c_str());
  auto h=api.webkit_uri_request_get_http_headers(r);
  if (refresh) api.soup_message_headers_replace(h,"Cache-Control","no-cache");
  for (auto &[name,value]:nav.headers) {
    names.insert(name);
    api.soup_message_headers_replace(h,name.c_str(),value.c_str());
  }
  api.webkit_web_view_load_request(view,r);
  g_object_unref(r);
}

// notify::uri may name a provisional request. Only the isolated main world
// can confirm a same-document edit, including while a slow image is loading.
void Page::readLocation() {
  if (!doc.visible || doc.url.empty()) return;
  struct Read { int generation; unsigned sequence; };
  auto token=new Read{doc.generation,++doc.read};
  api.webkit_web_view_evaluate_javascript(view,"location.href",-1,"nativebit.location",nullptr,nullptr,
    [](GObject *object,GAsyncResult *result,void *data) {
      std::unique_ptr<Read> read(static_cast<Read*>(data));
      auto value=kit().webkit_web_view_evaluate_javascript_finish(object,result,nullptr);
      if (!value) return;
      auto address=kit().jsc_value_to_string(value);
      string url=str(address);
      g_free(address);
      g_object_unref(value);
      auto p=owner(object);
      if (!p || !p->doc.visible || p->doc.generation!=read->generation ||
          p->doc.read!=read->sequence || !remote(url) || origin(url)!=origin(p->doc.url)) return;
      if (p->doc.url!=url) {
        p->doc.url=url;
        if (!p->nav.started && !p->nav.question && (p->nav.expected==3 ||
            p->nav.expected==10 || (p->nav.history && p->nav.pending==url)))
          p->finish(0);
        p->changed();
      }
    },token);
}

void Page::commit() {
  settle(false);
  clearScripts();
  auto url=str(api.webkit_web_view_get_uri(view));
  bool local=nav.inlinePage && url=="about:blank";
  bool expected=local || (nav.loading && key(nav.pending)==key(url));
  doc=Document{doc.generation+1,{},{}};
  if (nav.clearing && url=="about:blank") {
    nav.clearing=false;
    show(false);
    changed();
    return;
  }
  if (!local && !permits.has(url)) {
    show(false);
    stop(remote(url)?1:4);
    nav.clearing=true;
    nav.expected=2;
    api.webkit_web_view_load_html(view,"",nullptr);
    return;
  }
  if (!local) doc.url=url;
  show(true);
  if (expected) finish(0);
  changed();
}

void Page::failed(const string &url,GError *error) {
  if (!nav.loading || nav.question || (nav.inlinePage ? url!="about:blank" : key(nav.pending)!=key(url))) return;
  // Ignoring the old redirect reports a policy interruption at the very
  // address we just resubmitted, before the new action has even arrived.
  if (error->code==102 && nav.expected==1) return;
  bool cancelled=error->code==302 || error->code==102;
  if (cancelled && !nav.initial.empty() && !nav.retried && permits.has(nav.initial)) {
    nav.retried=true;
    load();
    return;
  }
  finish(cancelled?6:5);
}

void Page::policy(void *p,int type,bool again) {
  if (ended) return api.webkit_policy_decision_ignore(p);
  if (type==2) return response(p);
  if (type!=0) {
    nav.error=2;
    changed();
    return api.webkit_policy_decision_ignore(p);
  }
  auto a=api.webkit_navigation_policy_decision_get_navigation_action(p);
  auto request=api.webkit_navigation_action_get_request(a);
  auto url=str(api.webkit_uri_request_get_uri(request));
  int t=api.webkit_navigation_action_get_navigation_type(a);
  bool redirect=api.webkit_navigation_action_is_redirect(a);
  if (!redirect && t==5 && !nav.stopped.empty() && url==nav.stopped) {
    nav.stopped.clear();
    return api.webkit_policy_decision_ignore(p);
  }
  if (!redirect && (nav.expected==2 || (nav.expected==4 && doc.visible && doc.url.empty())) &&
      url=="about:blank") {
    nav.inlinePage=nav.loading;
    nav.expected=0;
    return api.webkit_policy_decision_use(p);
  }
  if (url.rfind("about:",0)==0 || url.rfind("data:",0)==0 || url.rfind("blob:",0)==0)
    return api.webkit_policy_decision_use(p);
  if (!redirect && nav.expected==1 && url==nav.initial && t==5) {
    nav.expected=0;
    return api.webkit_policy_decision_use(p);
  }
  // pushState and location.hash may run in one script before the isolated
  // read returns. Outside provisional navigation the active URI is current.
  auto current=nav.loading?doc.url:str(api.webkit_web_view_get_uri(view));
  // Form submissions (even to '#') and redirects always need a new answer.
  if (!redirect && (t==0 || t==5) && remote(url) && url.find('#')!=string::npos &&
      doc.visible && origin(doc.url)==origin(url)) {
    if (key(current)==key(url)) {
      if (nav.expected==10) finish(0);
      return api.webkit_policy_decision_use(p);
    }
    if (!again) {
      settle(true);
      // Below WebKit's queue at 100, above a redraw at 120.
      auto source=g_idle_add_full(110,[](void *data)->gboolean {
        auto page=static_cast<Page*>(data);
        page->held.source=0;
        page->settle(true);
        return G_SOURCE_REMOVE;
      },this,nullptr);
      held={g_object_ref(p),key(url),source};
      return;
    }
  }
  if (!remote(url)) {
    finish(4);
    return api.webkit_policy_decision_ignore(p);
  }
  if (questions.size()>=32) answer(questions.begin()->first,1);
  int reason=redirect?5:t==2?3:t==3?4:2;
  int token=++serial;
  auto &q=questions[token];
  q={this,g_object_ref(p),{reason,0,token,0,url},g_get_monotonic_time()+10*G_USEC_PER_SEC};
  // WebKit repeats custom fields on cross-origin redirects and can restore
  // them on reload even after Back. Policy requests cannot be edited in place.
  auto h=api.webkit_uri_request_get_http_headers(request);
  if (redirect && !nav.headers.empty()) q.plain=origin(nav.initial)!=origin(url);
  else if (h && reason==4)
    for (auto &name:names) if (api.soup_message_headers_get_one(h,name.c_str())) q.plain=true;
  q.timer=g_timeout_add(10000,[](void *data)->gboolean {
    auto q=static_cast<Question*>(data);
    q->timer=0;
    q->page->answer(q->event.serial,8);
    return G_SOURCE_REMOVE;
  },&q);
  if (!nav.loading || nav.expected==3 || nav.expected==4 || (redirect && !nav.question)) {
    nav.history=reason==3;
    if (!redirect) nav.initial.clear();
    nav.inlinePage=false;
    nav.expected=0;
    nav.question=token;
    pending(url);
  }
  permits.set(url,false);
  wake();
}

void Page::answer(int token,int error) {
  auto it=questions.find(token);
  if (it==questions.end()) return;
  auto q=std::move(it->second);
  questions.erase(it);
  if (q.timer) g_source_remove(q.timer);
  if (g_get_monotonic_time()>=q.deadline) error=8;
  if (nav.question==token) {
    nav.question=0;
    if (error) finish(error);
    else timer(60);
  }
  if (error) api.webkit_policy_decision_ignore(q.decision);
  else {
    permits.set(q.event.a,true);
    if (q.plain) {
      api.webkit_policy_decision_ignore(q.decision);
      nav.headers.clear();
      nav.initial=q.event.a;
      load(q.event.kind==4);
    } else api.webkit_policy_decision_use(q.decision);
  }
  g_object_unref(q.decision);
}

void Page::response(void *p) {
  auto r=api.webkit_response_policy_decision_get_response(p);
  auto url=str(api.webkit_uri_response_get_uri(r));
  bool main=api.webkit_response_policy_decision_is_main_frame_main_resource(p);
  bool current=nav.loading && key(nav.pending)==key(url);
  auto status=api.webkit_uri_response_get_status_code(r);
  auto headers=api.webkit_uri_response_get_http_headers(r);
  auto disposition=headers?api.soup_message_headers_get_one(headers,"Content-Disposition"):nullptr;
  bool file=(disposition && !g_ascii_strncasecmp(disposition,"attachment",10)) ||
            !api.webkit_response_policy_decision_is_mime_type_supported(p);
  if (main && url=="about:blank" && (nav.inlinePage || nav.clearing))
    return api.webkit_policy_decision_use(p);
  if (main && !permits.has(url)) {
    finish(remote(url)?1:4);
    return api.webkit_policy_decision_ignore(p);
  }
  if (main && !current) {
    nav.question=0;
    pending(url);
    current=true;
  }
  if (status==204 || status==205 || file) {
    if (current) finish(status==204 || status==205?7:3);
    if (file && downloads && remote(url) && status>=200 && status<300 && status!=204 && status!=205) {
      requestedFile=current ? url : "";
      return api.webkit_policy_decision_download(p);
    }
    return api.webkit_policy_decision_ignore(p);
  }
  if (!main && current) finish(0);
  api.webkit_policy_decision_use(p);
}

#include "nb_web_files.inc"

Page::Page(std::shared_ptr<Views> v,int options):views(v),downloads(options&16),enabled(!(options&4)) {
  auto session=(options&2)?api.webkit_network_session_new_ephemeral():api.webkit_network_session_get_default();
  if (!g_object_get_data(G_OBJECT(session),"nativebit-downloads")) {
    g_object_set_data(G_OBJECT(session),"nativebit-downloads",GINT_TO_POINTER(1));
    g_signal_connect(session,"download-started",G_CALLBACK(+[](void *,void *download,void *) {
      auto view=kit().webkit_download_get_web_view(download);
      if (auto p=owner(view)) p->download(download);
      else kit().webkit_download_cancel(download);
    }),nullptr);
  }
  box=GTK_WIDGET(g_object_new(GTK_TYPE_BOX,"orientation",GTK_ORIENTATION_VERTICAL,
                              "accessible-role",GTK_ACCESSIBLE_ROLE_GROUP,nullptr));
  g_object_ref_sink(box);
  view=GTK_WIDGET(g_object_new(api.webkit_web_view_get_type(),"network-session",session,nullptr));
  if (options&2) g_object_unref(session);
  g_object_set_data(G_OBJECT(view),"nativebit-page",this);
  g_object_set(api.webkit_web_view_get_settings(view),
    "enable-javascript",!(options&4),"enable-back-forward-navigation-gestures",!!(options&8),
    "javascript-can-open-windows-automatically",TRUE,"media-playback-requires-user-gesture",TRUE,nullptr);
  if (enabled) {
    // A registered world survives between calls to the same document.
    auto script=api.webkit_user_script_new_for_world("void 0",1,0,"NativeBit app",nullptr,nullptr);
    api.webkit_user_content_manager_add_script(api.webkit_web_view_get_user_content_manager(view),script);
    api.webkit_user_script_unref(script);
  }
  gtk_widget_set_vexpand(view,true);
  gtk_box_append(GTK_BOX(box),view);
  show(false);
  g_signal_connect(view,"decide-policy",G_CALLBACK(+[](void *,void *decision,int type,Page *p)->int {
    p->policy(decision,type);
    return TRUE;
  }),this);
  g_signal_connect(view,"create",G_CALLBACK(+[](void *,void *,Page *p)->GtkWidget* {
    p->nav.error=2;
    p->changed();
    return nullptr;
  }),this);
  g_signal_connect(view,"permission-request",G_CALLBACK(+[](void *,void *r,Page *p)->int {
    p->api.webkit_permission_request_deny(r);
    return TRUE;
  }),this);
  g_signal_connect(view,"authenticate",G_CALLBACK(+[](void *,void *r,Page *p)->int {
    p->api.webkit_authentication_request_cancel(r);
    return TRUE;
  }),this);
  g_signal_connect(view,"run-file-chooser",G_CALLBACK(+[](void *,void *r,Page *p)->int {
    p->api.webkit_file_chooser_request_cancel(r);
    return TRUE;
  }),this);
  g_signal_connect(view,"script-dialog",G_CALLBACK(+[](void *,void *d,Page *p)->int {
    if (p->api.webkit_script_dialog_get_dialog_type(d)==3) // BEFORE_UNLOAD_CONFIRM
      p->api.webkit_script_dialog_confirm_set_confirmed(d,TRUE);
    return TRUE;
  }),this);
  g_signal_connect(view,"context-menu",G_CALLBACK(+[](void *,void *,void *,Page *)->int { return TRUE; }),this);
  g_signal_connect(view,"web-process-terminated",G_CALLBACK(+[](void *,int,Page *p) { p->terminate(); }),this);
  g_signal_connect(view,"load-changed",G_CALLBACK(+[](void *,int step,Page *p) {
    if (p->ended) return;
    if (step==0 && p->nav.loading && !p->nav.expected) p->nav.started=true;
    if (step==2) p->commit();
    if (step==3) p->changed();
  }),this);
  g_signal_connect(view,"load-failed",G_CALLBACK(+[](void *,int,const char *url,GError *e,Page *p)->int {
    p->failed(str(url),e);
    return TRUE;
  }),this);
  g_signal_connect(view,"notify::uri",G_CALLBACK(+[](void *v,GParamSpec *,Page *p) {
    if (!p->nav.loading && key(str(p->api.webkit_web_view_get_uri(v)))==p->held.url) p->settle(true);
    p->readLocation();
  }),this);
  g_signal_connect(view,"notify::title",G_CALLBACK(+[](void *v,GParamSpec *,Page *p) {
    if (p->doc.visible) {
      p->doc.title=str(p->api.webkit_web_view_get_title(v));
      p->label();
      p->changed();
    }
  }),this);
  post({11,1});
}

void Page::terminate() {
  if (ended) return;
  ended=true;
  clearScripts();
  reject();
  doc={};
  permits={};
  show(false);
  finish(0);
  files.clear();
  events.clear();
  dirty=false;
  post({1,0});
}

Page::~Page() {
  g_signal_handlers_disconnect_by_data(view,this);
  g_object_set_data(G_OBJECT(view),"nativebit-page",nullptr);
  terminate();
  api.webkit_web_view_stop_loading(view);
  gtk_box_remove(GTK_BOX(box),view);
  g_object_unref(box);
}

int Page::command(int op,int n,int token,string text) {
  std::map<string,string> headers;
  if (ended) return false;
  switch (op) {
    case 14: return evaluate(n,token,text);
    case 15: return arm(token,n);
    case 8: answer(token,n); return true;
    case 9: permits.set(text,false); stop(n); return true;
    case 11: case 12: case 13: return fileCommand(op,n,text,token!=0);
    case 7: stop(6); return true;
    case 4: if (!api.webkit_web_view_can_go_back(view)) return false; break;
    case 5: if (!api.webkit_web_view_can_go_forward(view)) return false; break;
    case 6: if (!doc.visible) return false; break;
    case 10: if (!doc.visible || key(text)!=key(doc.url)) return false; break;
    case 1: {
      // Signal validated every field. Split before even checking the address.
      auto cut=text.find('\n');
      for (auto i=cut,next=cut;i!=string::npos;i=next) {
        next=text.find('\n',i+1);
        auto colon=text.find(':',i+1);
        if (colon<=i+1 || colon>=next) return false;
        headers.emplace(text.substr(i+1,colon-i-1),text.substr(colon+1,next-colon-1));
      }
      if (cut!=string::npos) text.resize(cut);
      if (!remote(text)) return false;
      break;
    }
    case 2: break;
    default: return false;
  }
  settle(false);
  if (nav.loading || !questions.empty()) stop(6);
  nav.error=0;
  if (op==1 && text==nav.stopped) nav.stopped.clear();
  if (op==1 || op==2) clearScripts();
  if (op==1) {
    permits.set(text,true); // Signal has already asked Initial.
    nav.initial=text;
    nav.headers=std::move(headers);
    load();
  } else if (op==10) {
    nav.expected=op;
    pending(text);
    api.webkit_web_view_load_uri(view,text.c_str());
  } else if (op==2) {
    nav.inlinePage=true;
    nav.expected=2;
    pending("");
    api.webkit_web_view_load_html(view,text.c_str(),nullptr);
  } else {
    nav.expected=op==6?4:3;
    pending(doc.url);
    if (op==4) api.webkit_web_view_go_back(view);
    if (op==5) api.webkit_web_view_go_forward(view);
    if (op==6) api.webkit_web_view_reload(view);
  }
  return true;
}

int Page::next(int *m,uint8_t *text) {
  if (dirty) {
    dirty=false;
    int flags=8 | nav.loading | (api.webkit_web_view_can_go_back(view)?2:0) |
                            (api.webkit_web_view_can_go_forward(view)?4:0);
    return Event{9,doc.generation,nav.error,flags,doc.url,doc.title,nav.pending}.write(m,text);
  }
  for (auto &[id,q]:questions) if (!q.sent) {
    q.sent=true;
    return q.event.write(m,text);
  }
  while (!events.empty()) {
    auto e=std::move(events.front());
    events.pop_front();
    if ((e.kind==13 || e.kind==14) && !files.count(e.id)) continue;
    return e.write(m,text);
  }
  return pass(m,text);
}
}}

#ifdef NB_LINUX_TEST
void nb_test_web_timeout(int64_t h) {
  auto p=reinterpret_cast<web::Page*>(h);
  auto timer=p->questions.empty()?p->nav.timer:p->questions.begin()->second.timer;
  g_source_set_ready_time(g_main_context_find_source_by_id(nullptr,timer),0);
}
void nb_test_web_revoke(int64_t h) {
  auto p=reinterpret_cast<web::Page*>(h);
  p->permits={};
  p->commit();
}
#endif

extern "C" {
int64_t nb_web_attach(int64_t h,uint64_t id,uint64_t packed,int options) {
  auto w=window(h);
  if (!w || !w->views || !id || w->views->slots.count(id) || (options&1) || !web::kit().ok) return 0;
  static const bool available=web::sandboxAvailable();
  if (!available) return 0;
  auto v=w->views;
  auto p=new web::Page(v,options);
  gtk_widget_set_visible(p->box,false);
  gtk_widget_set_parent(p->box,GTK_WIDGET(v->layer));
  v->slots.emplace(id,Slot{p->box,packed});
  g_signal_connect(p->box,"notify::parent",G_CALLBACK(Views::detached),v.get());
  return reinterpret_cast<int64_t>(p);
}
void nb_web_close(int64_t h) { delete reinterpret_cast<web::Page*>(h); }
int nb_web_next(int64_t h,int *meta,uint8_t *text) {
  return h?reinterpret_cast<web::Page*>(h)->next(meta,text):0;
}
int nb_web_command(int64_t h,int op,int n,int token,const uint16_t *text,int length) {
  // The expression includes the wrapper and the escaped document address.
  if (!h || length<0 || length>(op==14?1048576+65536:524288) || (length && !text)) return 0;
  return reinterpret_cast<web::Page*>(h)->command(op,n,token,length?utf8(text,length):"");
}
}
