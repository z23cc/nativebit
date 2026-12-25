namespace {
constexpr int clipLimit=64<<20;
struct Clip {
  Units text;
  std::string html,png,paths;
  bool partial=false, ready=false, complete=false;
};
thread_local Clip clip;
thread_local unsigned version;
// A foreign Wayland selection supersedes GTK's last seat serial. GDK's
// set_content() can still return true for that stale serial.
thread_local bool copyInput;

GdkClipboard *clipboard() {
  auto c=gdk_display_get_clipboard(gdk_display_get_default());
  if (!g_object_get_data(G_OBJECT(c),"nb-change")) {
    g_object_set_data(G_OBJECT(c),"nb-change",c);
    g_signal_connect(c,"changed",G_CALLBACK(+[](GdkClipboard *sender,void *) {
      if (!gdk_clipboard_is_local(sender)) copyInput=false;
      ++version;
      clip={};
    }),nullptr);
  }
  return c;
}

using CString=std::unique_ptr<char,decltype(&g_free)>;
static std::string localPaths(const std::string &uris) {
  auto list=g_uri_list_extract_uris(uris.c_str());
  std::string result;
  for (int i=0;list[i];++i) {
    auto file=g_file_new_for_uri(list[i]);
    CString path(g_file_get_path(file),g_free);
    g_object_unref(file);
    if (!path || !g_utf8_validate(path.get(),-1,nullptr)) {
      result.clear();
      break;
    }
    if (i) result+='\0';
    result+=path.get();
  }
  g_strfreev(list);
  return result;
}

// Only the GTK thread touches a Paste. Its one outstanding GIO completion owns
// the allocation even when the window has gone away or a timeout has fired.
struct Paste {
  Window *owner;
  Clip result;
  GCancellable *cancel=g_cancellable_new();
  GInputStream *input=nullptr;
  unsigned start=version,timer=0;
  const char *types[2]{};
  int part=-1;
  size_t remaining=1<<20;
  bool preview;
  std::string bytes;

  Paste(Window *w,bool ahead) : owner(w),preview(ahead) {
    timer=g_timeout_add(4000,[](void *data) {
      auto p=static_cast<Paste *>(data);
      p->timer=0;
      if (!p->preview && p->start==version) clip.complete=true;
      p->finish(false);
      return G_SOURCE_REMOVE;
    },this);
  }

  void finish(bool ok) {
    if (!owner) return;
    auto &l=owner->app->ledger;
    if (ok && version==start) {
      result.ready=true;
      result.complete=!preview;
      clip=std::move(result);
    }
    else if (!preview && !l.barriers.count(l.blocked)) l.entries.erase(l.blocked);
    if (!preview) l.blocked=0;
    l.frame=true;
    owner->paste=nullptr;
    owner=nullptr;
    if (timer) g_source_remove(timer);
    g_cancellable_cancel(cancel);
  }

  ~Paste() {
    finish(true);
    g_clear_object(&cancel);
    g_clear_object(&input);
  }

  void chunk() {
    g_input_stream_read_bytes_async(input,65536,G_PRIORITY_DEFAULT,cancel,
      [](GObject *stream,GAsyncResult *r,void *data) {
        auto p=static_cast<Paste *>(data);
        auto b=g_input_stream_read_bytes_finish(G_INPUT_STREAM(stream),r,nullptr);
        gsize n=b ? g_bytes_get_size(b) : 0;
        bool ok=b && p->bytes.size()+n<=(p->part==1 ? 6100000 : clipLimit);
        if (p->preview) {
          if (n>p->remaining || !ok) {
            p->result.partial=true;
            ok=false;
          } else p->remaining-=n;
        }
        if (ok && n) p->bytes.append(static_cast<const char *>(g_bytes_get_data(b,nullptr)),n);
        if (b) g_bytes_unref(b);
        if (ok && n && p->owner) return p->chunk();
        if (ok) switch (p->part) {
          case 0: p->result.text=utf16(p->bytes.c_str()); break;
          case 1: p->result.html=std::move(p->bytes); break;
          case 2: p->result.paths=localPaths(p->bytes); break;
          case 3: p->result.png=std::move(p->bytes); break;
        }
        p->next();
      },this);
  }

  void next() {
    g_clear_object(&input);
    bytes.clear();
    if (!owner || start!=version) return delete this;
    auto formats=gdk_clipboard_get_formats(clipboard());
    const char *mime[]={"text/plain;charset=utf-8","text/html","text/uri-list","image/png"};
    while (++part<4) {
      types[0]=mime[part];
      if (!part && !gdk_content_formats_contain_mime_type(formats,types[0])) types[0]="text/plain";
      if (!gdk_content_formats_contain_mime_type(formats,types[0])) continue;
      if (preview && (part==3 || !remaining)) {
        result.partial=true;
        continue;
      }
      gdk_clipboard_read_async(clipboard(),types,G_PRIORITY_DEFAULT,cancel,
        [](GObject *obj,GAsyncResult *r,void *data) {
          auto p=static_cast<Paste *>(data);
          p->input=gdk_clipboard_read_finish(GDK_CLIPBOARD(obj),r,nullptr,nullptr);
          if (p->input && p->owner) p->chunk(); else p->next();
        },this);
      return;
    }
    delete this;
  }
};

void Window::cancelPaste() {
  if (paste) paste->finish(false);
}

#ifdef NB_LINUX_TEST
} // namespace
bool nb_test_preview() { return clip.partial && clip.png.empty(); }
void nb_test_cancel_paste(int64_t h) { window(h)->cancelPaste(); }
namespace {
#endif

void Window::readClipboard(uint64_t token) {
  auto &l=app->ledger;
  if (l.blocked || clip.complete || (!token && clip.ready) || gdk_clipboard_is_local(clipboard())) return;
  cancelPaste();
  l.blocked=token;
  paste=new Paste(this,!token);
  paste->next();
}

// Takes the provider.
static int startDrag(Window *w,GdkContentProvider *provider) {
  auto seat=gdk_display_get_default_seat(gdk_display_get_default());
  auto surface=gtk_native_get_surface(GTK_NATIVE(w->shell));
  auto drag=gdk_drag_begin(surface,gdk_seat_get_pointer(seat),provider,GDK_ACTION_COPY,0,0);
  g_object_unref(provider);
  if (!drag) return -1;
  w->dragging=drag;
  w->dragResult=0;
  g_signal_connect(drag,"dnd-finished",G_CALLBACK(+[](GdkDrag *d,Window *win) {
    win->dragResult=gdk_drag_get_selected_action(d)==GDK_ACTION_COPY ? 1 : -1;
    win->app->ledger.frame=true;
    g_signal_handlers_disconnect_by_data(win->dragging,win);
    g_clear_object(&win->dragging);
  }),w);
  g_signal_connect(drag,"cancel",G_CALLBACK(+[](GdkDrag *,GdkDragCancelReason,Window *win) {
    win->dragResult=-1;
    win->app->ledger.frame=true;
    g_signal_handlers_disconnect_by_data(win->dragging,win);
    g_clear_object(&win->dragging);
  }),w);
  return 1;
}

static void stopDrag(Window *w) {
  g_signal_handlers_disconnect_by_data(w->dragging,w);
  // GDK ends the drag in its own handler. gdk_drag_drop_done alone keeps the pointer grab on X11.
  g_signal_emit_by_name(w->dragging,"cancel",GDK_DRAG_CANCEL_USER_CANCELLED);
  g_clear_object(&w->dragging);
  w->dragResult=-1;
}

static int publish(Clip c,Window *w=nullptr,bool url=false,const char *type=nullptr,GBytes *extra=nullptr) {
  GdkContentProvider *providers[5];
  unsigned count=0;
  if (extra) {
    providers[count++]=gdk_content_provider_new_for_bytes(type,extra);
    g_bytes_unref(extra);
  }
  auto add=[&](const char *type,const std::string &s) {
    if (s.empty()) return;
    auto bytes=g_bytes_new(s.data(),s.size());
    providers[count++]=gdk_content_provider_new_for_bytes(type,bytes);
    g_bytes_unref(bytes);
  };
  auto text=utf8(c.text.data(),c.text.size());
  if (!text.empty() || (!w && c.png.empty() && c.paths.empty()))
    providers[count++]=gdk_content_provider_new_typed(G_TYPE_STRING,text.c_str());
  add("text/html",c.html);
  add("image/png",c.png);
  std::string uris;
  for (size_t i=0;i<c.paths.size();) {
    auto path=c.paths.c_str()+i;
    CString uri(g_filename_to_uri(path,nullptr,nullptr),g_free);
    if (uri) uris+=std::string(uri.get())+"\r\n";
    i+=std::strlen(path)+1;
  }
  if (url) uris=text+"\r\n";
  add("text/uri-list",uris);
  if (!count) return -2;
  auto provider=gdk_content_provider_new_union(providers,count);
  if (w) return startDrag(w,provider);
  bool ok=gdk_clipboard_set_content(clipboard(),provider);
  if (ok) clip=std::move(c);
  g_object_unref(provider);
  return ok;
}
} // namespace

int nb_clip_cf_html() { return 0; }
namespace {
struct PrivateRead {
  std::string format,data;
  int result=-3;
  GCancellable *cancel=g_cancellable_new();
  GInputStream *stream=nullptr;
  unsigned timeout=0;
  ~PrivateRead() {
    if (timeout) g_source_remove(timeout);
    g_clear_object(&cancel);
    g_clear_object(&stream);
  }
};
struct ClipClient {
  App *app;
  bool changed=false;
  gulong watch=0;
  guint timer=0;
  unsigned secret=0;
  PrivateRead *request=nullptr;
  void wake() {
    if (app) {
      app->ledger.services.store(true);
      g_main_context_wakeup(nullptr);
    }
  }
};
thread_local ClipClient *client=nullptr;

void clipReady(PrivateRead *r,int code) {
  if (!client || client->request!=r) return delete r;
  r->result=code;
  if (r->timeout) g_source_remove(r->timeout);
  r->timeout=0;
  client->wake();
}

void clipMore(PrivateRead *r) {
  g_input_stream_read_bytes_async(r->stream,65536,G_PRIORITY_DEFAULT,r->cancel,
    [](GObject *source,GAsyncResult *res,void *p) {
      auto job=static_cast<PrivateRead *>(p);
      auto b=g_input_stream_read_bytes_finish(G_INPUT_STREAM(source),res,nullptr);
      if (!b) return clipReady(job,-2);
      size_t n=g_bytes_get_size(b);
      if (n && job->data.size()+n<=(16u<<20)) {
        job->data.append(static_cast<const char *>(g_bytes_get_data(b,nullptr)),n);
        g_bytes_unref(b);
        return clipMore(job);
      }
      g_bytes_unref(b);
      clipReady(job,n ? -4 : int(job->data.size()));
    },r);
}

void expireSecret(ClipClient *c) {
  if (c->secret==version && gdk_clipboard_is_local(clipboard())) gdk_clipboard_set_content(clipboard(),nullptr);
  c->timer=0;
}
}

int64_t nb_clip_open(int64_t h) {
  if (client) return 0;
  clipboard();
  client=new ClipClient{reinterpret_cast<App *>(h)};
  return reinterpret_cast<int64_t>(client);
}

int nb_clip_watch(int64_t h,int mode) {
  auto c=reinterpret_cast<ClipClient *>(h);
  bool changed=c->changed;
  c->changed=false;
  if (mode==2) return changed;
  if (c->watch) g_signal_handler_disconnect(clipboard(),c->watch);
  c->watch=mode ? g_signal_connect(clipboard(),"changed",G_CALLBACK(+[](GdkClipboard *board,void *) {
    if (!gdk_clipboard_is_local(board)) {
      client->changed=true;
      client->wake();
    }
  }),nullptr) : 0;
  return 1;
}

void nb_clip_close(int64_t h) {
  auto c=reinterpret_cast<ClipClient *>(h);
  nb_clip_watch(h,0);
  if (c->timer) {
    g_source_remove(c->timer);
    expireSecret(c);
  }
  auto r=c->request;
  client=nullptr;
  if (r && r->result==-3) g_cancellable_cancel(r->cancel);
  else delete r;
  delete c;
}

int nb_clip_read(int64_t h,const uint8_t *name,int len,uint8_t *out,int cap) {
  auto &r=reinterpret_cast<ClipClient *>(h)->request;
  if (!r) {
    std::string type(reinterpret_cast<const char *>(name),len);
    if (!gdk_content_formats_contain_mime_type(gdk_clipboard_get_formats(clipboard()),type.c_str())) return -1;
    r=new PrivateRead;
    r->format=type;
    const char *types[]={r->format.c_str(),nullptr};
    r->timeout=g_timeout_add(5000,[](void *p) {
      auto job=static_cast<PrivateRead *>(p);
      job->timeout=0;
      g_cancellable_cancel(job->cancel);
      return G_SOURCE_REMOVE;
    },r);
    gdk_clipboard_read_async(clipboard(),types,G_PRIORITY_DEFAULT,r->cancel,
      [](GObject *obj,GAsyncResult *res,void *data) {
        auto job=static_cast<PrivateRead *>(data);
        job->stream=gdk_clipboard_read_finish(GDK_CLIPBOARD(obj),res,nullptr,nullptr);
        if (job->stream) clipMore(job);
        else clipReady(job,-2);
      },r);
    return -3;
  }
  int n=r->result;
  if (n!=-3 && (n<=0 || cap>=n)) {
    if (n>0) std::memcpy(out,r->data.data(),n);
    delete r;
    r=nullptr;
  }
  return n;
}

int nb_clip_offer(int64_t h,const uint8_t *name,int len,const uint8_t *bytes,int n,
                  const uint16_t *text,int units,const uint8_t *html,int size,int ttl) {
  if (n<0 || n>(16<<20)) return 0;
  auto c=reinterpret_cast<ClipClient *>(h);
  Clip value;
  if (units) value.text.assign(text,text+units);
  if (size) value.html.assign(reinterpret_cast<const char *>(html),size);
  std::string type=ttl ? "x-kde-passwordManagerHint" : std::string(reinterpret_cast<const char *>(name),len);
  if (!publish(std::move(value),nullptr,false,type.c_str(),ttl ? g_bytes_new_static("secret",6) : g_bytes_new(bytes,n))) return 0;
  if (c->timer) g_source_remove(c->timer);
  c->secret=version;
  c->timer=ttl ? g_timeout_add(ttl,[](void *p) {
    expireSecret(static_cast<ClipClient *>(p));
    return G_SOURCE_REMOVE;
  },c) : 0;
  return 1;
}

int nb_host_clipboard_set_rich(const uint16_t *s,int n,const uint8_t *html,int len) {
  if (n<0 || n>clipLimit/2 || (n && !s) || len<0 || len>6100000 || (len && !html)) return 0;
  Clip c;
  if (n) c.text.assign(s,s+n);
  if (len) {
    c.html.assign(reinterpret_cast<const char *>(html),len);
    auto from=c.html.find("<!--StartFragment-->");
    auto to=c.html.rfind("<!--EndFragment-->");
    if (from!=std::string::npos && to!=std::string::npos && to>=from+20)
      c.html=c.html.substr(from+20,to-from-20);
  }
  return publish(std::move(c));
}

int nb_host_clipboard_get_rich(uint8_t *out,int cap,int limit) {
  // The shared desktop port expects the UTF-8 fragment offsets of CF_HTML.
  char header[128];
  auto format=[&](unsigned start) {
    return std::snprintf(header,sizeof(header),"Version:0.9\r\nStartFragment:%010u\r\nEndFragment:%010u\r\n<html>",
                         start,start+unsigned(clip.html.size()));
  };
  int h=format(format(0));
  int html=h+clip.html.size();
  if (clip.html.empty() || html>limit) html=0;
  uint32_t units=clip.text.size();
  int length=4+units*2;
  if (out && cap>=length+html) {
    std::memcpy(out,&units,4);
    if (units) std::memcpy(out+4,clip.text.data(),units*2);
    if (html) {
      std::memcpy(out+length,header,h);
      std::memcpy(out+length+h,clip.html.data(),html-h);
    }
  }
  return length+html;
}

extern "C" int nb_host_clipboard_write_system_utf16(const uint16_t *s,int n) {
  auto display=gdk_display_get_default();
  if (!display || (GDK_IS_WAYLAND_DISPLAY(display) && !copyInput)) return 0;
  return nb_host_clipboard_set_utf16(s,n)==1;
}

int nb_host_clipboard_set_utf16(const uint16_t *s,int n) { return nb_host_clipboard_set_rich(s,n,nullptr,0); }
int nb_host_clipboard_get_utf16(uint16_t *out,int cap) {
  int n=clip.text.size();
  if (out && n && cap>=n) std::memcpy(out,clip.text.data(),n*2);
  return n;
}

int nb_host_clipboard_get_data(uint8_t *out,int cap,int limit) {
  auto &data=clip.png.empty() ? clip.paths : clip.png;
  int n=data.size();
  if (n>limit) return 0;
  if (out && n && cap>=n) std::memcpy(out,data.data(),n);
  return clip.png.empty() ? -n : n;
}

int nb_host_transfer(int64_t handle,int kind,const uint8_t *png,int n,const uint16_t *paths,int units,
                     const uint16_t *text,int length) {
  auto w=kind && handle ? window(handle) : nullptr;
  if (kind<0) return w ? w->dragResult : -1;
  if (kind && (!w || w->dragging || !w->active[0])) return -1;
  if (length<0 || units<0 || n<0 || (int64_t(length)+units)*2+n>clipLimit ||
      (length && !text) || (units && !paths) || (n && (!png || n<8 || std::memcmp(png,"\211PNG\r\n\032\n",8)))) return -2;
  Clip c;
  if (length) c.text.assign(text,text+length);
  if (n) c.png.assign(reinterpret_cast<const char *>(png),n);
  for (int i=0;i<units;) {
    int end=i;
    while (end<units && paths[end]) ++end;
    auto path=utf8(paths+i,end-i);
    if (path.empty() || path[0]!='/' || end==units-1) return -2;
    if (i) c.paths+='\0';
    c.paths+=path;
    i=end+1;
  }
  return publish(std::move(c),w,kind==2);
}
