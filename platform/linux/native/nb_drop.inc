extern "C" int64_t nb_offer(int64_t,int32_t,uint32_t,const uint16_t *,int32_t,const uint16_t *,int32_t,int64_t) { return 0; }
extern "C" int32_t nb_promise(int64_t,int32_t,int32_t,int64_t,uint8_t *,int64_t *) { return 0; }

namespace {
// Only GDK carries the pointer across surfaces. Never deserialize a marker
// offered by another process, even if its MIME type is identical.
constexpr const char *peerMime="application/x-nativebit-peer-drag";
Window *sourceOf(Window *w,GdkDrop *drop) {
  auto drag=gdk_drop_get_drag(drop);
  if (drag) for (auto &entry:w->app->windows) {
    auto src=entry.second;
    if (src->peerTracking && src->dragging==drag) return src;
  }
  return nullptr;
}

GdkDragAction peerMotion(GtkDropTargetAsync *,GdkDrop *drop,double x,double y,Window *w) {
  auto src=sourceOf(w,drop);
  if (!src) return GdkDragAction(0);
  src->peerId=w->id;
  src->peerX=x;
  src->peerY=y;
  src->app->ledger.frame=true;
  return GDK_ACTION_COPY;
}

void addPeerTarget(Window *w) {
  if (w->peerTarget) return;
  w->peerTarget=true;
  const char *formats[]={peerMime};
  auto target=gtk_drop_target_async_new(gdk_content_formats_new(formats,1),GDK_ACTION_COPY);
  g_signal_connect(target,"drag-enter",G_CALLBACK(peerMotion),w);
  g_signal_connect(target,"drag-motion",G_CALLBACK(peerMotion),w);
  g_signal_connect(target,"drag-leave",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *drop,Window *win){
    auto src=sourceOf(win,drop);
    if (src && !src->peerDropped && src->peerId==win->id) {
      src->peerId=0;
      src->app->ledger.frame=true;
    }
  }),w);
  g_signal_connect(target,"drop",G_CALLBACK(+[](GtkDropTargetAsync *t,GdkDrop *drop,double x,double y,Window *win)->gboolean {
    if (!peerMotion(t,drop,x,y,win)) return FALSE;
    sourceOf(win,drop)->peerDropped=true;
    gdk_drop_finish(drop,GDK_ACTION_COPY);
    return TRUE;
  }),w);
  gtk_widget_add_controller(GTK_WIDGET(w->area),GTK_EVENT_CONTROLLER(target));
}

struct FileDrop {
  uint32_t count=0;
  std::string paths,types;

  bool text(const char *s) {
    if (!s || !*s || std::strlen(s)>32767 || !g_utf8_validate(s,-1,nullptr)) return false;
    uint32_t n=std::strlen(s);
    paths.assign(reinterpret_cast<const char *>(&n),4);
    paths+=s;
    types="text/plain";
    count=1;
    return true;
  }

  bool read(const GValue *v) {
    if (v && G_VALUE_HOLDS_STRING(v)) return text(g_value_get_string(v));
    if (!v || !G_VALUE_HOLDS(v,GDK_TYPE_FILE_LIST)) return false;
    auto list=static_cast<GdkFileList *>(g_value_get_boxed(v));
    for (auto p=gdk_file_list_get_files(list);p;p=p->next) {
      CString path(g_file_get_path(G_FILE(p->data)),g_free);
      if (!path && !count && !p->next) {
        CString uri(g_file_get_uri(G_FILE(p->data)),g_free);
        return text(uri.get());
      }
      if (!path || ++count>8 || !g_utf8_validate(path.get(),-1,nullptr)) return false;
      uint32_t n=std::strlen(path.get());
      if (!n || n>32767) return false;
      paths.append(reinterpret_cast<const char *>(&n),4);
      paths+=path.get();
      CString name(g_path_get_basename(path.get()),g_free);
      CString type(g_content_type_guess(name.get(),nullptr,0,nullptr),g_free);
      CString mime(g_content_type_get_mime_type(type.get()),g_free);
      if (!types.empty()) types+='\0';
      types+=name.get();
      types+='\0';
      if (mime) types+=mime.get();
    }
    return count!=0;
  }

  bool accept(Window *w,double x,double y) {
    if (!w->hover) return types!="text/plain";
    w->app->ledger.frame=true;
    return w->hover(reinterpret_cast<int64_t>(w),x,y,reinterpret_cast<int64_t>(types.data()),types.size());
  }
};
} // namespace

extern "C" {
int32_t nb_host_peer_point(int64_t handle,int32_t mode,float,float,uint32_t *id,float *xy) {
  if (!handle || !mode) return -1;
  auto w=window(handle);
  if (mode==1) {
    if (!w->active[0] || w->dragging) return -1;
    for (auto &entry:w->app->windows) addPeerTarget(entry.second);
    if (publish({},w,false,peerMime,g_bytes_new_static("1",1))!=1) return -1;
    w->peerTracking=true;
    w->peerDropped=false;
    w->peerId=0;
    return 2;
  }
  if (!w->peerTracking) return -1;
  if (mode==3 && w->dragging) {
    g_signal_handlers_disconnect_by_data(w->dragging,w);
    gdk_drag_drop_done(w->dragging,FALSE);
    g_clear_object(&w->dragging);
    w->dragResult=-1;
  }
  *id=w->app->windows.count(w->peerId) ? w->peerId : 0;
  xy[0]=w->peerX;
  xy[1]=w->peerY;
  if (w->dragResult==0) return 0;
  w->peerTracking=false;
  return w->peerDropped && *id && w->dragResult==1 ? 1 : -1;
}

int nb_host_window_set_file_drop(int64_t handle,int enable) {
  if (!handle) return 0;
  auto w=window(handle);
  if (!enable) {
    w->hover=nullptr;
    if (w->drop) gtk_widget_remove_controller(GTK_WIDGET(w->area),GTK_EVENT_CONTROLLER(w->drop));
    w->drop=nullptr;
    return 1;
  }
  if (w->drop) return 1;
  auto target=w->drop=gtk_drop_target_new(GDK_TYPE_FILE_LIST,GDK_ACTION_COPY);
  GType offered[]={GDK_TYPE_FILE_LIST,G_TYPE_STRING};
  gtk_drop_target_set_gtypes(target,offered,2);
  gtk_drop_target_set_preload(target,TRUE);
  auto motion=+[](GtkDropTarget *t,double x,double y,Window *win) {
    FileDrop f;
    auto v=gtk_drop_target_get_value(t);
    return !v || (f.read(v) && f.accept(win,x,y)) ? GDK_ACTION_COPY : GdkDragAction(0);
  };
  g_signal_connect(target,"enter",G_CALLBACK(motion),w);
  g_signal_connect(target,"motion",G_CALLBACK(motion),w);
  g_signal_connect(target,"leave",G_CALLBACK(+[](GtkDropTarget *,Window *win) {
    if (win->hover) win->hover(reinterpret_cast<int64_t>(win),0,0,0,0);
    win->app->ledger.frame=true;
  }),w);
  auto drop=+[](GtkDropTarget *,const GValue *v,double x,double y,Window *win) -> gboolean {
    FileDrop f;
    if (!f.read(v) || !f.accept(win,x,y)) return FALSE;
    auto &l=win->app->ledger;
    auto token=l.next++;
    Payload p{{0,NB_DISPATCH_CHAN_HOST_CMD,win->id,token},{NB_HOST_CMD_FILES_DROPPED,win->id,f.types=="text/plain"?1u:0u,f.count}};
    p.bytes=std::move(f.paths);
    p.x=x;
    p.y=y;
    l.entries.emplace(token,std::move(p));
    return TRUE;
  };
  g_signal_connect(target,"drop",G_CALLBACK(drop),w);
  gtk_widget_add_controller(GTK_WIDGET(w->area),GTK_EVENT_CONTROLLER(target));
  return 1;
}

void nb_host_file_hover(int64_t handle,int (*cb)(int64_t,float,float,int64_t,int)) {
  if (handle) window(handle)->hover=cb;
}
void nb_host_hover_bytes(int64_t ptr,uint8_t *out,int count) {
  if (ptr && out && count>0) std::memcpy(out,reinterpret_cast<void *>(ptr),count);
}
}

int nb_host_take_host_command(int64_t handle,uint64_t token,uint32_t *meta,uint64_t *number,float *xy,
                              uint8_t *out,int cap,int *required) {
  if (required) *required=0;
  if (!handle || !meta || !number || !xy || cap<0) return NB_POLL_ERROR;
  auto &entries=application(handle)->ledger.entries;
  auto it=entries.find(token);
  if (it==entries.end() || it->second.item.channel!=NB_DISPATCH_CHAN_HOST_CMD) return 0;
  auto &p=it->second;
  int n=p.bytes.size();
  if (required) *required=n;
  if (n>cap) return NB_POLL_BUFFER_TOO_SMALL;
  if (n && out) std::memcpy(out,p.bytes.data(),n);
  std::copy_n(p.words.data(),4,meta);
  *number=p.number;
  xy[0]=p.x;
  xy[1]=p.y;
  entries.erase(it);
  return 1;
}
