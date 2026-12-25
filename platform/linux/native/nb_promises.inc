// Files that are made after the drop. GTK has no promise of its own, so the list of
// files is one that is filled on demand: a request for it waits until the drop is made
// and the app has the file. Our own windows learn the name before that from promiseMime.
#include "../../common/nb_promises.h"
#include <atomic>
#include <fcntl.h>
#include <sys/stat.h>
#include <thread>
static void nb_services_wake(int64_t);

namespace {
constexpr const char *promiseMime="application/x-nativebit-file-promise";
constexpr size_t promiseMarker=4096;
constexpr int promiseName=240;  // Bytes, so that a number in front of it still fits a file name.

struct Folder {
  std::string root,file;
  bool make(const char *kind,const std::string &name) {
    CString path(g_build_filename(g_get_tmp_dir(),kind,nullptr),g_free);
    if (!g_path_is_absolute(path.get()) || !mkdtemp(path.get())) return false;
    root=path.get();
    file=root+"/"+name;
    return true;
  }
  ~Folder() {
    if (root.empty()) return;
    unlink(file.c_str());
    rmdir(root.c_str());
  }
};

// What a worker shares with the thread of the windows.
struct Copy {
  Folder folder;
  std::string from;
  uint64_t limit=UINT64_MAX;
  std::atomic<uint64_t> bytes{0};
  std::atomic<bool> stopped{false};

  int run() {
    int in=open(from.c_str(),O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
    struct stat st;
    bool file=in>=0 && !fstat(in,&st) && S_ISREG(st.st_mode);
    int out=file ? open(folder.file.c_str(),O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,0600) : -1;
    int code=-1;
    std::vector<char> part(1<<16);
    while (out>=0 && !stopped) {
      auto n=read(in,part.data(),part.size());
      if (n<0 && errno==EINTR) continue;
      if (n<=0) {
        code=n ? -1 : 1;
        break;
      }
      if (uint64_t(n)>limit-bytes) {
        code=-2;
        break;
      }
      if (write(out,part.data(),n)!=n) break;
      bytes+=n;
    }
    if (out>=0 && close(out)) code=-1;
    if (in>=0) close(in);
    return code;
  }
};

// Copy on a worker, then call done with the code on this thread.
template<class F> void copyLater(std::shared_ptr<Copy> copy,F done) {
  struct Answer { F done; int code; };
  std::thread([copy=std::move(copy),done=std::move(done)]() mutable {
    int code=copy->run();
    copy.reset();
    g_idle_add_full(G_PRIORITY_DEFAULT,[](void *p) {
      std::unique_ptr<Answer> answer(static_cast<Answer *>(p));
      answer->done(answer->code);
      return G_SOURCE_REMOVE;
    },new Answer{std::move(done),code},nullptr);
  }).detach();
}

struct Want {
  std::string mime;
  GOutputStream *out;
  ~Want() { g_object_unref(out); }
};

// Some targets read the file after they have ended the drop.
std::set<std::shared_ptr<Copy>> delivered;

struct Offer : std::enable_shared_from_this<Offer> {
  App *app;
  uint32_t wid;
  std::string name;
  GdkDrag *drag=nullptr;  // Not owned: the drag holds the provider, which holds this.
  std::shared_ptr<Copy> copy;
  std::vector<GTask *> waiting;
  unsigned timer=0;
  int result=0;
  bool dropped=false,ready=false;

  ~Offer() { finish(-2); }

  void wake() {
    if (app) nb_services_wake(reinterpret_cast<int64_t>(app));
  }

  void finish(int code) {
    if (result) return;
    result=code;
    if (timer) g_source_remove(timer);
    timer=0;
    if (code==2) {
      delivered.insert(copy);
      g_timeout_add_seconds(300,[](void *p) {
        auto old=static_cast<Copy *>(p);
        for (auto it=delivered.begin();it!=delivered.end();++it) if (it->get()==old) {
          delivered.erase(it);
          break;
        }
        return G_SOURCE_REMOVE;
      },copy.get());
    } else {
      if (copy) copy->stopped=true;
      for (auto task:waiting) refuse(task);
      waiting.clear();
    }
    wake();
  }

  static void refuse(GTask *task) {
    g_task_return_new_error(task,G_IO_ERROR,G_IO_ERROR_CANCELLED,"The file was not made");
    g_object_unref(task);
  }

  void serve(GTask *task) {
    auto want=static_cast<Want *>(g_task_get_task_data(task));
    auto file=g_file_new_for_path(copy->folder.file.c_str());
    GValue list=G_VALUE_INIT;
    g_value_init(&list,GDK_TYPE_FILE_LIST);
    g_value_take_boxed(&list,gdk_file_list_new_from_array(&file,1));
    g_object_unref(file);
    gdk_content_serialize_async(want->out,want->mime.c_str(),&list,g_task_get_priority(task),
      g_task_get_cancellable(task),[](GObject *,GAsyncResult *r,void *p) {
        auto done=static_cast<GTask *>(p);
        GError *error=nullptr;
        if (gdk_content_serialize_finish(r,&error)) g_task_return_boolean(done,TRUE);
        else g_task_return_error(done,error);
        g_object_unref(done);
      },task);
    g_value_unset(&list);
  }

  void ask(GTask *task) {
    if (ready) return serve(task);
    if (result) return refuse(task);
    waiting.push_back(task);
    if (dropped) wake();
  }

  void drop() {
    if (result) return;
    dropped=true;
    if (!waiting.empty()) wake();
    // A target that never asks must not keep the app waiting.
    timer=g_timeout_add_seconds(60,[](void *p) {
      auto o=static_cast<Offer *>(p);
      o->timer=0;
      if (!o->copy && o->waiting.empty()) o->finish(-2);
      return G_SOURCE_REMOVE;
    },this);
  }

  void send(std::string path) {
    if (copy) return;
    copy=std::make_shared<Copy>();
    copy->from=std::move(path);
    if (copy->from[0]!='/' || !copy->folder.make("nb-offer-XXXXXX",name)) return finish(-1);
    copyLater(copy,[self=shared_from_this()](int code) {
      if (self->result) return;
      if (code!=1) return self->finish(-1);
      self->ready=true;
      auto tasks=std::move(self->waiting);
      self->waiting.clear();
      for (auto task:tasks) self->serve(task);
    });
  }

  void release() {
    auto it=app->windows.find(wid);
    if (!dropped && drag && it!=app->windows.end() && it->second->dragging==drag) stopDrag(it->second);
    app=nullptr;
    finish(-2);
  }
};

struct OfferProvider {
  GdkContentProvider parent;
  std::shared_ptr<Offer> *offer;
};
struct OfferProviderClass { GdkContentProviderClass parent; };
G_DEFINE_TYPE(OfferProvider,nb_offer_provider,GDK_TYPE_CONTENT_PROVIDER)

void nb_offer_provider_init(OfferProvider *) {}
void nb_offer_provider_class_init(OfferProviderClass *c) {
  G_OBJECT_CLASS(c)->finalize=[](GObject *o) {
    delete reinterpret_cast<OfferProvider *>(o)->offer;
    G_OBJECT_CLASS(nb_offer_provider_parent_class)->finalize(o);
  };
  // The portal formats are there only on a desktop that has the portal.
  c->parent.ref_formats=[](GdkContentProvider *) {
    auto all=gdk_content_formats_union_serialize_mime_types(gdk_content_formats_new_for_gtype(GDK_TYPE_FILE_LIST));
    auto some=gdk_content_formats_builder_new();
    gsize n;
    auto types=gdk_content_formats_get_mime_types(all,&n);
    for (gsize i=0;i<n;++i)
      if (!strcmp(types[i],"text/uri-list") || g_str_has_prefix(types[i],"application/vnd.portal."))
        gdk_content_formats_builder_add_mime_type(some,types[i]);
    gdk_content_formats_unref(all);
    return gdk_content_formats_builder_free_to_formats(some);
  };
  c->parent.write_mime_type_async=[](GdkContentProvider *p,const char *mime,GOutputStream *out,int priority,
                                     GCancellable *cancel,GAsyncReadyCallback done,void *data) {
    auto task=g_task_new(p,cancel,done,data);
    g_task_set_priority(task,priority);
    g_task_set_task_data(task,new Want{mime,G_OUTPUT_STREAM(g_object_ref(out))},
                         [](void *w) { delete static_cast<Want *>(w); });
    (*reinterpret_cast<OfferProvider *>(p)->offer)->ask(task);
  };
  c->parent.write_mime_type_finish=[](GdkContentProvider *,GAsyncResult *r,GError **error) {
    return g_task_propagate_boolean(G_TASK(r),error);
  };
}

// The sender may be any program: nothing it says is trusted.
std::string cleanName(std::string s) {
  if (!g_utf8_validate(s.data(),s.size(),nullptr)) return "file";
  for (auto &c:s) if ((c>=0 && c<32) || c==127 || strchr("<>:\"/\\|?*",c)) c='_';
  if (s.size()>promiseName) s.resize(g_utf8_find_prev_char(s.c_str(),s.c_str()+promiseName)-s.c_str());
  while (!s.empty() && (s.back()=='.' || s.back()==' ')) s.pop_back();
  return s.empty() ? "file" : s;
}

struct Promise : std::enable_shared_from_this<Promise> {
  App *app;
  Window *window;  // While it hovers. Cleared by Window::leavePromise.
  GdkDrop *drop;
  GCancellable *cancel=g_cancellable_new();
  GInputStream *input=nullptr;
  std::vector<char> marker;
  std::string name,type;
  int64_t size=-1;
  double x=0,y=0;
  bool placed=false;  // X11 enters at 0,0 and says where with the first motion.
  bool known=false,bad=false,dropped=false;
  std::shared_ptr<Promise> claimed;
  std::shared_ptr<Copy> copy;
  NbIdle idle{};
  unsigned timer=0;
  int state=0;

  Promise(Window *w,GdkDrop *d) : app(w->app),window(w),drop(GDK_DROP(g_object_ref(d))) {}
  ~Promise() {
    g_clear_object(&input);
    g_object_unref(cancel);
    g_clear_object(&drop);
  }

  int hover(int mode) {
    if (!window || !window->hover) return 0;
    app->ledger.frame=true;
    return window->hover(reinterpret_cast<int64_t>(window),x,y,reinterpret_cast<int64_t>(this),mode);
  }

  using Ref=std::shared_ptr<Promise>;
  void describe() {
    const char *types[]={promiseMime,nullptr};
    gdk_drop_read_async(drop,types,G_PRIORITY_DEFAULT,cancel,[](GObject *d,GAsyncResult *r,void *p) {
      std::unique_ptr<Ref> self(static_cast<Ref *>(p));
      auto &me=**self;
      me.input=gdk_drop_read_finish(GDK_DROP(d),r,nullptr,nullptr);
      if (!me.input) return me.learn(0);
      me.marker.resize(promiseMarker);
      g_input_stream_read_all_async(me.input,me.marker.data(),promiseMarker,G_PRIORITY_DEFAULT,me.cancel,
        [](GObject *s,GAsyncResult *res,void *q) {
          std::unique_ptr<Ref> self(static_cast<Ref *>(q));
          gsize n=0;
          if (!g_input_stream_read_all_finish(G_INPUT_STREAM(s),res,&n,nullptr)) n=0;
          (*self)->learn(n);
        },self.release());
    },new Ref(shared_from_this()));
  }

  void learn(size_t n) {
    std::string text(marker.data(),n);
    auto a=text.find('\0');
    auto b=a==text.npos ? a : text.find('\0',a+1);
    bad=b==text.npos || n==promiseMarker;
    known=true;
    if (!bad) {
      name=cleanName(text.substr(0,a));
      type=text.substr(a+1,b-a-1);
      if (!g_utf8_validate(type.data(),type.size(),nullptr)) type.clear();
      char *end;
      size=g_ascii_strtoll(text.c_str()+b+1,&end,10);
      if (*end || size<0) size=-1;
    }
    if (!window) return;
    if (!bad && placed) hover(-1);
    // The drop came before the name.
    if (dropped) {
      if (bad || !hover(-2)) gdk_drop_finish(drop,GdkDragAction(0));
      window->leavePromise();
    }
  }

  void claim(int64_t limit) {
    claimed=shared_from_this();
    copy=std::make_shared<Copy>();
    copy->limit=limit;
    idle.since=g_get_monotonic_time()/1000;
    timer=g_timeout_add_seconds(1,[](void *p)->gboolean {
      auto me=static_cast<Promise *>(p);
      if (!nb_stalled(&me->idle,g_get_monotonic_time()/1000,me->copy->bytes,0)) return G_SOURCE_CONTINUE;
      me->timer=0;
      me->end(-3);
      return G_SOURCE_REMOVE;
    },this);
    gdk_drop_read_value_async(drop,GDK_TYPE_FILE_LIST,G_PRIORITY_DEFAULT,cancel,
      [](GObject *d,GAsyncResult *r,void *p) {
        std::unique_ptr<Ref> self(static_cast<Ref *>(p));
        (*self)->fetch(gdk_drop_read_value_finish(GDK_DROP(d),r,nullptr));
      },new Ref(shared_from_this()));
  }

  void fetch(const GValue *v) {
    if (state) return;
    auto files=v && G_VALUE_HOLDS(v,GDK_TYPE_FILE_LIST) ?
      gdk_file_list_get_files(static_cast<GdkFileList *>(g_value_get_boxed(v))) : nullptr;
    CString path(files && !files->next ? g_file_get_path(G_FILE(files->data)) : nullptr,g_free);
    g_slist_free(files);
    if (!path) return end(-1);
    if (size>=0 && uint64_t(size)>copy->limit) return end(-2);
    copy->from=path.get();
    if (!copy->folder.make("nb-drop-XXXXXX","0-"+name)) return end(-1);
    copyLater(copy,[self=shared_from_this()](int code) {
      if (self->state) return;
      if (code==1 && self->size>=0 && self->copy->bytes!=uint64_t(self->size)) code=-1;
      self->end(code);
    });
  }

  void end(int code) {
    if (state) return;
    state=code;
    if (timer) g_source_remove(timer);
    timer=0;
    if (code!=1) copy->stopped=true;
    g_cancellable_cancel(cancel);
    gdk_drop_finish(drop,code==1 ? GDK_ACTION_COPY : GdkDragAction(0));
    if (app) nb_services_wake(reinterpret_cast<int64_t>(app));
  }

  void release() {
    app=nullptr;
    end(-3);
    copy.reset();
    claimed.reset();
  }
};

void Window::leavePromise() {
  if (!promise) return;
  promise->window=nullptr;
  if (!promise->claimed) g_cancellable_cancel(promise->cancel);
  promise.reset();
}

void addPromiseTarget(Window *w) {
  if (w->promiseTarget) return;
  const char *formats[]={promiseMime};
  auto target=w->promiseTarget=gtk_drop_target_async_new(gdk_content_formats_new(formats,1),GDK_ACTION_COPY);
  g_signal_connect(target,"drag-enter",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *drop,double,double,Window *win) {
    win->leavePromise();
    win->promise=std::make_shared<Promise>(win,drop);
    win->promise->describe();
    return GDK_ACTION_COPY;
  }),w);
  g_signal_connect(target,"drag-motion",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *,double x,double y,Window *win) {
    auto p=win->promise;
    if (!p || p->bad) return GdkDragAction(0);
    p->x=x;
    p->y=y;
    p->placed=true;
    return !p->known || p->hover(-1) ? GDK_ACTION_COPY : GdkDragAction(0);
  }),w);
  g_signal_connect(target,"drag-leave",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *,Window *win) {
    auto p=win->promise;
    if (!p || p->dropped) return;
    if (p->known) p->hover(-3);
    win->leavePromise();
  }),w);
  // Without a zone for it the drop is one of an ordinary file, for the target of nb_drop.inc.
  g_signal_connect(target,"drop",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *,double x,double y,Window *win)->gboolean {
    auto p=win->promise;
    if (!p || p->bad) return FALSE;
    p->x=x;
    p->y=y;
    p->dropped=true;
    if (!p->known) return TRUE;
    bool taken=p->hover(-2);
    win->leavePromise();
    return taken;
  }),w);
  gtk_widget_add_controller(GTK_WIDGET(w->area),GTK_EVENT_CONTROLLER(target));
}

void removePromiseTarget(Window *w) {
  w->leavePromise();
  if (w->promiseTarget) gtk_widget_remove_controller(GTK_WIDGET(w->area),GTK_EVENT_CONTROLLER(w->promiseTarget));
  w->promiseTarget=nullptr;
}
} // namespace

extern "C" int64_t nb_offer(int64_t key,int32_t op,uint32_t wid,const uint16_t *name,int32_t n,
                            const uint16_t *type,int32_t t,int64_t size) {
  if (op==2) {
    if (!key || !nb_offer_name(name,n)) return 0;
    auto app=application(key);
    auto it=app->windows.find(wid);
    if (it==app->windows.end() || it->second->dragging || !it->second->active[0]) return 0;
    auto offer=std::make_shared<Offer>();
    offer->app=app;
    offer->wid=wid;
    offer->name=utf8(name,n);
    if (offer->name.empty() || offer->name.size()>promiseName) return 0;
    auto marker=offer->name+'\0'+utf8(type,t)+'\0'+std::to_string(size);
    auto bytes=g_bytes_new(marker.data(),marker.size());
    auto files=reinterpret_cast<OfferProvider *>(g_object_new(nb_offer_provider_get_type(),nullptr));
    files->offer=new std::shared_ptr<Offer>(offer);
    GdkContentProvider *both[]={gdk_content_provider_new_for_bytes(promiseMime,bytes),&files->parent};
    g_bytes_unref(bytes);
    if (startDrag(it->second,gdk_content_provider_new_union(both,2))!=1) {
      offer->app=nullptr;
      return 0;
    }
    auto drag=offer->drag=it->second->dragging;
    auto connect=[&](const char *signal,GCallback call) {
      g_signal_connect_data(drag,signal,call,new std::shared_ptr<Offer>(offer),
        [](void *p,GClosure *) { delete static_cast<std::shared_ptr<Offer> *>(p); },GConnectFlags(0));
    };
    connect("drop-performed",G_CALLBACK(+[](GdkDrag *,std::shared_ptr<Offer> *p) { (*p)->drop(); }));
    connect("dnd-finished",G_CALLBACK(+[](GdkDrag *d,std::shared_ptr<Offer> *p) {
      (*p)->drag=nullptr;
      (*p)->finish((*p)->ready && gdk_drag_get_selected_action(d)==GDK_ACTION_COPY ? 2 : -2);
    }));
    connect("cancel",G_CALLBACK(+[](GdkDrag *,GdkDragCancelReason,std::shared_ptr<Offer> *p) {
      (*p)->drag=nullptr;
      (*p)->finish(-2);
    }));
    return reinterpret_cast<int64_t>(new std::shared_ptr<Offer>(offer));
  }
  auto ref=reinterpret_cast<std::shared_ptr<Offer> *>(key);
  auto &offer=**ref;
  if (op<0) {
    offer.release();
    delete ref;
    return 0;
  }
  if (offer.result) return offer.result;
  if (!offer.dropped || offer.waiting.empty()) return 0;
  if (op==1) {
    offer.send(utf8(name,n));
    if (offer.result) return offer.result;
  }
  return 1;
}

extern "C" int32_t nb_promise(int64_t key,int32_t op,int32_t i,int64_t limit,uint8_t *buf,int64_t *size) {
  if (!op) return 1;
  auto &p=*reinterpret_cast<Promise *>(key);
  if (op==1) return 1;
  if (op==4) {
    p.claim(limit);
    return 1;
  }
  if (op==6) {
    p.release();
    return 0;
  }
  if (i) return -1;
  if (op==5 && p.state!=1) return p.state;
  auto &text=op==2 ? p.name : op==3 ? p.type : p.copy->folder.file;
  if (op==2) *size=p.size;
  std::memcpy(buf,text.data(),text.size());
  return text.size();
}
