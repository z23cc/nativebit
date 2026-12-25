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
constexpr unsigned promiseWait=60;  // Seconds for another program to make its next step.

// One file in a folder of its own. The worker shares it with the thread of the windows,
// which alone removes it, at any time and without waiting for the worker.
struct Copy {
  std::string root,file,from;
  uint64_t limit=UINT64_MAX;
  std::atomic<uint64_t> bytes{0};
  std::atomic<bool> stopped{false};
  std::mutex making;

  bool make(const char *kind,const std::string &name) {
    CString path(g_build_filename(g_get_tmp_dir(),kind,nullptr),g_free);
    if (!g_path_is_absolute(path.get()) || !mkdtemp(path.get())) return false;
    root=path.get();
    file=root+"/"+name;
    return true;
  }

  void clear() {
    std::lock_guard<std::mutex> lock(making);
    stopped=true;
    if (root.empty()) return;
    unlink(file.c_str());
    rmdir(root.c_str());
    root.clear();
  }

  int create() {
    std::lock_guard<std::mutex> lock(making);
    return stopped ? -1 : open(file.c_str(),O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,0600);
  }

  int run() {
    int in=open(from.c_str(),O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
    struct stat st;
    int out=in>=0 && !fstat(in,&st) && S_ISREG(st.st_mode) ? create() : -1;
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

// Every file that is there. The end of the process removes what is left.
struct Copies {
  std::set<std::shared_ptr<Copy>> all;
  std::shared_ptr<Copy> add() { return *all.insert(std::make_shared<Copy>()).first; }
  void remove(std::shared_ptr<Copy> copy) {
    if (!copy) return;
    copy->clear();
    all.erase(copy);
  }
  ~Copies() { for (auto &copy:all) copy->clear(); }
} copies;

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

// Calls late() of its owner, once, unless the owner goes on before that.
struct Deadline {
  unsigned id=0;
  ~Deadline() { stop(); }
  void stop() {
    if (id) g_source_remove(id);
    id=0;
  }
  template<class T> void start(T *owner,unsigned seconds=promiseWait) {
    stop();
    id=g_timeout_add_seconds(seconds,[](void *p) {
      auto o=static_cast<T *>(p);
      o->deadline.id=0;
      o->late();
      return G_SOURCE_REMOVE;
    },owner);
  }
};

// The side that drags. Only finish() ends it, from any phase and once.
struct Offer : std::enable_shared_from_this<Offer> {
  enum Phase {
    Dragging,
    Dropped,  // The target has a time limit to ask for the file.
    Making,   // The app has none to make it.
    Served,   // The target has one to say that it is done.
    Over
  } phase=Dragging;
  App *app;
  uint32_t wid;
  std::string name;
  GdkDrag *drag=nullptr;  // Not owned: the drag holds the provider, which holds this.
  std::shared_ptr<Copy> copy;
  std::vector<GTask *> waiting;
  Deadline deadline;
  int result=0;

  void enter(Phase next) {
    phase=next;
    if (next==Dropped || next==Served) deadline.start(this);
    else deadline.stop();
    if (next==Making || next==Over) nb_services_wake(reinterpret_cast<int64_t>(app));
  }

  void late() { finish(-2); }

  void finish(int code) {
    if (phase==Over) return;
    auto self=shared_from_this();
    enter(Over);
    result=code;
    if (code==2) {
      // Some targets read the file after they have ended the drop.
      g_timeout_add_seconds_full(G_PRIORITY_DEFAULT,300,[](void *) { return G_SOURCE_REMOVE; },
        new std::shared_ptr<Copy>(copy),[](void *p) {
          std::unique_ptr<std::shared_ptr<Copy>> old(static_cast<std::shared_ptr<Copy> *>(p));
          copies.remove(*old);
        });
    } else {
      copies.remove(copy);
      for (auto task:waiting) refuse(task);
      waiting.clear();
    }
    // GDK may never hear of the end. The next drag must not wait for it.
    auto it=app->windows.find(wid);
    if (drag && it!=app->windows.end() && it->second->dragging==drag) stopDrag(it->second);
  }

  static void refuse(GTask *task) {
    g_task_return_new_error(task,G_IO_ERROR,G_IO_ERROR_CANCELLED,"The file was not made");
    g_object_unref(task);
  }

  void serve(GTask *task) {
    auto want=static_cast<Want *>(g_task_get_task_data(task));
    auto file=g_file_new_for_path(copy->file.c_str());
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
    if (phase==Served || (result==2 && !copy->stopped)) return serve(task);
    if (phase==Over) return refuse(task);
    waiting.push_back(task);
    if (phase==Dropped) enter(Making);
  }

  void drop() {
    if (phase==Dragging) enter(waiting.empty() ? Dropped : Making);
  }

  void send(std::string path) {
    if (phase!=Making || copy) return;
    copy=copies.add();
    copy->from=std::move(path);
    if (copy->from[0]!='/' || !copy->make("nb-offer-XXXXXX",name)) return finish(-1);
    copyLater(copy,[self=shared_from_this()](int code) {
      if (self->phase!=Making) return;
      if (code!=1) return self->finish(-1);
      self->enter(Served);
      auto tasks=std::move(self->waiting);
      self->waiting.clear();
      for (auto task:tasks) self->serve(task);
    });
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

bool dropFiles(Window *,const GValue *,double,double);

// The side that receives. Only end() ends it, from any phase and once.
struct Promise : std::enable_shared_from_this<Promise> {
  enum Phase {
    Hovering,
    Released,  // We took the drop before its name was known.
    Plain,     // No zone wants it, so it goes the way of an ordinary file.
    Claimed,
    Over
  } phase=Hovering;
  App *app;
  Window *window;  // Its promises hold this one until a zone claims it or it ends.
  GdkDrop *drop;
  GCancellable *cancel=g_cancellable_new();
  GInputStream *input=nullptr;
  std::vector<char> marker;
  std::string name,type;
  int64_t size=-1;
  double x=0,y=0;
  bool placed=false;  // X11 enters at 0,0 and says where with the first motion.
  bool known=false,bad=false;
  std::shared_ptr<Promise> claimed;  // Itself, from the claim to the release by the app.
  std::shared_ptr<Copy> copy;
  NbIdle idle{};
  Deadline deadline;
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
    if (phase==Over) return;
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
    if (phase==Hovering) {
      if (!bad && placed) hover(-1);
    } else if (bad || !hover(-2)) {
      phase=Plain;
      deadline.start(this);
      read();
    }
  }

  // The drop. False leaves it to the next target of the window.
  bool take(double px,double py) {
    if (bad) return false;
    x=px;
    y=py;
    if (known) return hover(-2);
    phase=Released;
    deadline.start(this);
    return true;
  }

  void late() {
    if (phase==Claimed && !nb_stalled(&idle,g_get_monotonic_time()/1000,copy->bytes,0)) deadline.start(this,1);
    else end(-3);
  }

  void claim(int64_t limit) {
    claimed=shared_from_this();
    leave();
    phase=Claimed;
    copy=copies.add();
    copy->limit=limit;
    idle.since=g_get_monotonic_time()/1000;
    deadline.start(this,1);
    read();
  }

  void read() {
    gdk_drop_read_value_async(drop,GDK_TYPE_FILE_LIST,G_PRIORITY_DEFAULT,cancel,
      [](GObject *d,GAsyncResult *r,void *p) {
        std::unique_ptr<Ref> self(static_cast<Ref *>(p));
        (*self)->fetch(gdk_drop_read_value_finish(GDK_DROP(d),r,nullptr));
      },new Ref(shared_from_this()));
  }

  void fetch(const GValue *v) {
    if (phase==Plain) return end(dropFiles(window,v,x,y) ? 1 : -1);
    if (phase!=Claimed) return;
    auto files=v && G_VALUE_HOLDS(v,GDK_TYPE_FILE_LIST) ?
      gdk_file_list_get_files(static_cast<GdkFileList *>(g_value_get_boxed(v))) : nullptr;
    CString path(files && !files->next ? g_file_get_path(G_FILE(files->data)) : nullptr,g_free);
    g_slist_free(files);
    if (!path) return end(-1);
    if (size>=0 && uint64_t(size)>copy->limit) return end(-2);
    copy->from=path.get();
    if (!copy->make("nb-drop-XXXXXX","0-"+name)) return end(-1);
    copyLater(copy,[self=shared_from_this()](int code) {
      if (self->phase!=Claimed) return;
      if (code==1 && self->size>=0 && self->copy->bytes!=uint64_t(self->size)) code=-1;
      self->end(code);
    });
  }

  void leave() {
    if (!window) return;
    auto &all=window->promises;
    window=nullptr;
    all.erase(std::find_if(all.begin(),all.end(),[&](const Ref &p) { return p.get()==this; }));
  }

  void end(int code) {
    if (phase==Over) return;
    auto self=shared_from_this();
    // GTK ends a drop that nobody took.
    bool taken=phase!=Hovering;
    phase=Over;
    state=code;
    deadline.stop();
    leave();
    g_cancellable_cancel(cancel);
    if (code!=1) copies.remove(copy);
    if (taken) gdk_drop_finish(drop,code==1 ? GDK_ACTION_COPY : GdkDragAction(0));
    if (claimed) nb_services_wake(reinterpret_cast<int64_t>(app));
  }

  void release() {
    end(-3);
    copies.remove(copy);
    claimed.reset();
  }
};

void Window::endPromises() {
  while (!promises.empty()) promises.back()->end(-3);
}

// The one under the pointer. Those before it wait for their sender.
std::shared_ptr<Promise> hovering(Window *w) {
  bool any=!w->promises.empty() && w->promises.back()->phase==Promise::Hovering;
  return any ? w->promises.back() : nullptr;
}

void addPromiseTarget(Window *w) {
  if (w->promiseTarget) return;
  const char *formats[]={promiseMime};
  auto target=w->promiseTarget=gtk_drop_target_async_new(gdk_content_formats_new(formats,1),GDK_ACTION_COPY);
  g_signal_connect(target,"drag-enter",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *drop,double,double,Window *win) {
    if (auto old=hovering(win)) old->end(-3);
    win->promises.push_back(std::make_shared<Promise>(win,drop));
    win->promises.back()->describe();
    return GDK_ACTION_COPY;
  }),w);
  g_signal_connect(target,"drag-motion",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *,double x,double y,Window *win) {
    auto p=hovering(win);
    if (!p || p->bad) return GdkDragAction(0);
    p->x=x;
    p->y=y;
    p->placed=true;
    return !p->known || p->hover(-1) ? GDK_ACTION_COPY : GdkDragAction(0);
  }),w);
  g_signal_connect(target,"drag-leave",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *,Window *win) {
    auto p=hovering(win);
    if (!p) return;
    if (p->known) p->hover(-3);
    p->end(-3);
  }),w);
  g_signal_connect(target,"drop",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *,double x,double y,Window *win)->gboolean {
    auto p=hovering(win);
    if (!p) return FALSE;
    if (p->take(x,y)) return TRUE;
    p->end(-3);
    return FALSE;
  }),w);
  gtk_widget_add_controller(GTK_WIDGET(w->area),GTK_EVENT_CONTROLLER(target));
}

void removePromiseTarget(Window *w) {
  w->endPromises();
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
    if (startDrag(it->second,gdk_content_provider_new_union(both,2))!=1) return 0;
    auto drag=offer->drag=it->second->dragging;
    auto connect=[&](const char *signal,GCallback call) {
      g_signal_connect_data(drag,signal,call,new std::shared_ptr<Offer>(offer),
        [](void *p,GClosure *) { delete static_cast<std::shared_ptr<Offer> *>(p); },GConnectFlags(0));
    };
    connect("drop-performed",G_CALLBACK(+[](GdkDrag *,std::shared_ptr<Offer> *p) { (*p)->drop(); }));
    connect("dnd-finished",G_CALLBACK(+[](GdkDrag *d,std::shared_ptr<Offer> *p) {
      (*p)->drag=nullptr;
      (*p)->finish((*p)->phase==Offer::Served && gdk_drag_get_selected_action(d)==GDK_ACTION_COPY ? 2 : -2);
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
    offer.finish(-2);
    delete ref;
    return 0;
  }
  if (op==1) offer.send(utf8(name,n));
  return offer.phase==Offer::Making ? 1 : offer.result;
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
  auto &text=op==2 ? p.name : op==3 ? p.type : p.copy->file;
  if (op==2) *size=p.size;
  std::memcpy(buf,text.data(),text.size());
  return text.size();
}
