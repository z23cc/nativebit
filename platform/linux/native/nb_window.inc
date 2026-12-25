namespace {
constexpr const char *presentVertex = R"glsl(#version 300 es
out vec2 uv;
void main() {
  vec2 pt = vec2(gl_VertexID == 1 ? 2.0 : 0.0,gl_VertexID == 2 ? 2.0 : 0.0);
  gl_Position = vec4(pt*2.0-1.0,0,1);
  uv = vec2(pt.x,1.0-pt.y);
}
)glsl";
constexpr const char *presentFragment = R"glsl(#version 300 es
precision highp float;
in vec2 uv;
uniform highp sampler2D frame;
uniform vec4 backdrop[3];
uniform bool nativeViews;
float encode(float x) {
  return x<=.0031308 ? 12.92*x : 1.055*pow(x,1.0/2.4)-.055;
}
out vec4 pixel;
void main() {
  vec4 c = texture(frame,uv);
  vec2 pos = uv*vec2(textureSize(frame,0));
  bool inside = all(greaterThanEqual(pos,backdrop[0].xy)) && all(lessThan(pos,backdrop[0].zw));
  c += (inside ? backdrop[1] : backdrop[2])*(1.0-c.a);
  vec3 rgb = clamp(c.rgb/max(c.a,1e-6),0.0,1.0);
  rgb = mix(1.055*pow(rgb,vec3(1.0/2.4))-0.055,12.92*rgb,lessThanEqual(rgb,vec3(0.0031308)));
  // GTK blends encoded channels. Match DComp's correction over native child controls.
  float a=c.a;
  if (nativeViews && a>0.0 && a<1.0)
    a=mix(1.0-encode(1.0-a),encode(a),dot(rgb,vec3(.2126,.7152,.0722)));
  pixel = vec4(rgb*a,a);
}
)glsl";

} // namespace
// The optional updater replaces this with its confirmation of a new version.
extern "C" __attribute__((weak,noinline)) void nb_update_presented(void) {}
namespace {
struct Paste;
struct Window;
static void hints(Window *);
struct Presenter {
  App *app;
  int w,h;
  Presenter(App *a,int x,int y):app(a),w(x),h(y) {}
  std::unique_ptr<Target> target;
  GLuint present = 0;
  GLint location=-1,composite=-1;
  bool nativeViews=false;
  float backdrop[12]{};
  GLsync fence = nullptr;
#ifdef NB_LINUX_TEST
  uint32_t samples[2]{}, mismatches = 0;
#endif

  void wait() {
    if (!fence) return;
    glWaitSync(fence,0,GL_TIMEOUT_IGNORED);
    glDeleteSync(fence);
    fence = nullptr;
  }

  void signal() {
    fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE,0);
    glFlush();
  }

  static gboolean render(GtkGLArea *, GdkGLContext *context, Presenter *win) {
    auto &t = win->target;
    auto &gpu = win->app->device;
    // A resize requests a render before the new viewport event has reached the driver.
    if (!t || !t->accepted || t->w!=win->w || t->h!=win->h || t->generation != gpu.generation ||
        !gpu.desktop || !gdk_gl_context_is_shared(context,gpu.desktop)) return FALSE;
    if (!win->present) {
      win->present=program(presentVertex,presentFragment);
      if (win->present) {
        win->location=glGetUniformLocation(win->present,"backdrop");
        win->composite=glGetUniformLocation(win->present,"nativeViews");
      }
    }
    if (!win->present) return FALSE;
    win->wait();
    glDisable(GL_BLEND);
    glDisable(GL_SCISSOR_TEST);
    glUseProgram(win->present);
    glUniform4fv(win->location,3,win->backdrop);
    glUniform1i(win->composite,win->nativeViews);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D,t->image.texture);
    glDrawArrays(GL_TRIANGLES,0,3);
#ifdef NB_LINUX_TEST
    GLint viewport[4];
    glGetIntegerv(GL_VIEWPORT,viewport);
    if (viewport[2]!=t->w || viewport[3]!=t->h) {
      ++win->mismatches;
      std::fprintf(stderr,"viewport %dx%d for %dx%d frame\n",viewport[2],viewport[3],t->w,t->h);
    }
    glReadPixels(1,viewport[3]-2,1,1,GL_RGBA,GL_UNSIGNED_BYTE,win->samples);
    glReadPixels(1,1,1,1,GL_RGBA,GL_UNSIGNED_BYTE,win->samples+1);
#endif
    glBindTexture(GL_TEXTURE_2D,0);
    win->signal();
    static bool shown=false;
    if (!shown) {
      shown=true;
      // GTK swaps the buffers in this same paint, before the next main loop turn.
      g_timeout_add(0,[](void *)->gboolean { nb_update_presented(); return G_SOURCE_REMOVE; },nullptr);
    }
    return TRUE;
  }

  ~Presenter() {
    if (app->device.current()) {
      wait();
      glDeleteProgram(present);
    }
  }
};

struct Plane;
struct Promise;
struct Views;
struct NbSceneArea { GtkGLArea parent; };
struct NbSceneAreaClass { GtkGLAreaClass parent; };
G_DEFINE_TYPE(NbSceneArea,nb_scene_area,GTK_TYPE_GL_AREA)
static void nb_scene_area_init(NbSceneArea *) {}

struct Window : Presenter {
  std::shared_ptr<Views> views;
  GtkEventController *keyboard=nullptr;
  bool nativeFocus();
  bool nativeKey(guint,GdkModifierType);
  std::vector<std::shared_ptr<Plane>> planes;
  int staged=0,closing=0;
  void listenPointer(GtkWidget *widget);
  int maxW=0,maxH=0;
  double aspect=0;
  bool aux=false,holes=false,blur=false;
  GCancellable *panel=nullptr;
  Paste *paste=nullptr;
  void cancelPaste();
  void readClipboard(uint64_t token=0);
  gulong clipWatch=0;
  GtkDropTarget *drop=nullptr;
  int (*hover)(int64_t,float,float,int64_t,int)=nullptr;
  GdkDrag *dragging=nullptr;
  GtkDropTargetAsync *promiseTarget=nullptr;
  std::vector<std::shared_ptr<Promise>> promises;
  void endPromises();
  bool peerTarget=false,peerTracking=false,peerDropped=false;
  uint32_t peerId=0;
  float peerX=0,peerY=0;
  int dragResult=-1;
  Snapshot ax;
  GtkWidget *access=nullptr;
  std::vector<GtkWidget *> peers;
  bool syncing=false, axActive=false, axExpired=false;
  GDBusProxy *status=nullptr;
  void watchAccess();
  void syncPeers();
  void queueAction(GtkWidget *,uint32_t,const std::string &value={});
  Ime ime{};
  std::vector<float> drag,controls,edges;
  GtkWidget *caption[2]{};
  unsigned announced=0;
  uint32_t id, generation = 1;
  GtkWindow *shell = nullptr;
  GtkGLArea *area = nullptr;
  int minW = 0, minH = 0;
  float scale = 1;
  bool edited = false, initial = true;
  std::string title;
  unsigned tick = 0, active[5]{};
  bool quietShow = false;
  double zoom=1;
  void releasePointer();
  float mouseX = 0, mouseY = 0;
  // Text that comes in hides the pointer until it moves.
  int cursor = 0;
  bool typing = false;
  void hidePointer(bool);
  std::set<guint> pressed;
  void listen();
  void process(const Key &);
  void key(GtkEventControllerKey *,guint,guint,GdkModifierType,bool);
  void pointer(GtkEventController *,unsigned,unsigned,float,float);
  Window(App *host, int width, int height) : Presenter(host,width,height), id(host->nextWindow++) {}

  ~Window() {
    if (!shell) return;
    views.reset();
    planes.clear();
    releasePointer();
    app->cancelDialogs(id);
    if (panel) g_cancellable_cancel(panel);
    syncing=true;
    for (auto peer:peers) g_signal_handlers_disconnect_by_data(peer,this);
    g_object_set_data(G_OBJECT(shell),"nb-window",nullptr);
    g_clear_object(&status);
    if (clipWatch) g_signal_handler_disconnect(gtk_widget_get_clipboard(GTK_WIDGET(area)),clipWatch);
    cancelPaste();
    endPromises();
    if (dragging) {
      g_signal_handlers_disconnect_by_data(dragging,this);
      g_clear_object(&dragging);
    }
    ime.detach();
    app->windows.erase(id);
    gtk_window_destroy(shell);
    app->ledger.close(id);
  }

  void updateTitle() {
    gtk_window_set_title(shell,(title + (edited ? " *" : "")).c_str());
  }

  void resize() {
    auto widget = GTK_WIDGET(area);
    auto surface = gtk_native_get_surface(GTK_NATIVE(shell));
    if (!surface || gtk_widget_get_width(widget) <= 0 || gtk_widget_get_height(widget) <= 0) return;
    if (initial) {
      initial = false;
      gtk_widget_set_size_request(widget,minW,minH);
    }
    // GtkGLArea allocates in widget pixels. Let GTK resample once at presentation.
    float s = gtk_widget_get_scale_factor(widget);
    int x = std::lround(gtk_widget_get_width(widget)*s);
    int y = std::lround(gtk_widget_get_height(widget)*s);
    if (x == w && y == h && s == scale) return;
    w = x;
    h = y;
    scale = s;
    if (maxW || aspect) hints(this);
    ++generation;
    app->ledger.signal(id,4,w,h,scale);
  }

  bool create(const uint8_t *name, int n, Window *owner) {
    shell = GTK_WINDOW(gtk_window_new());
    g_object_set_data(G_OBJECT(shell),"nb-window",this);
    if (n) title.assign(reinterpret_cast<const char *>(name),n);
    updateTitle();
    if (owner) {
      aux=true;
      gtk_window_set_transient_for(shell,owner->shell);
      gtk_widget_set_focusable(GTK_WIDGET(shell),false);
    }
    auto d=gtk_widget_get_display(GTK_WIDGET(shell));
    if (!g_object_get_data(G_OBJECT(d),"nb-style")) {
      auto css=gtk_css_provider_new();
      gtk_css_provider_load_from_string(css,"window.nativebit-clear, popover.nb-plane > contents {"
          "padding:0; margin:0; border:none; border-radius:0; box-shadow:none; background:transparent; }");
      gtk_style_context_add_provider_for_display(d,GTK_STYLE_PROVIDER(css),GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
      g_object_set_data_full(G_OBJECT(d),"nb-style",css,g_object_unref);
    }

    area = GTK_GL_AREA(g_object_new(nb_scene_area_get_type(),nullptr));
    gtk_gl_area_set_allowed_apis(area,GDK_GL_API_GLES);
    gtk_gl_area_set_required_version(area,3,0);
    gtk_gl_area_set_auto_render(area,FALSE);
    gtk_widget_set_focusable(GTK_WIDGET(area),TRUE);
    // The request is for the content. A GTK client title bar consumes part of a window default size.
    gtk_widget_set_size_request(GTK_WIDGET(area),w,h);
    if (g_strcmp0(g_getenv("GTK_A11Y"),"none")) {
      auto overlay=gtk_overlay_new();
      gtk_overlay_set_child(GTK_OVERLAY(overlay),GTK_WIDGET(area));
      access=gtk_fixed_new();
      gtk_widget_set_can_target(access,FALSE);
      gtk_widget_set_opacity(access,0);
      gtk_overlay_add_overlay(GTK_OVERLAY(overlay),access);
      gtk_window_set_child(shell,overlay);
    } else gtk_window_set_child(shell,GTK_WIDGET(area));
    g_signal_connect(area,"render",G_CALLBACK(render),static_cast<Presenter *>(this));
    g_signal_connect(area,"resize",G_CALLBACK(+[](GtkGLArea *,int,int,Window *win) {
      win->resize();
    }),this);
    ime.attach(GTK_WIDGET(area),app->ledger,id);
    ime.typed=[this]{ hidePointer(true); };
    listen();
    gtk_widget_realize(GTK_WIDGET(shell));
    auto surface = gtk_native_get_surface(GTK_NATIVE(shell));
    g_signal_connect_object(surface,"notify::scale",G_CALLBACK(+[](GObject *,GParamSpec *,GtkGLArea *area) {
      static_cast<Window *>(g_object_get_data(G_OBJECT(area),"window"))->resize();
    }),area,G_CONNECT_DEFAULT);
    g_object_set_data(G_OBJECT(area),"window",this);
    g_signal_connect_object(gtk_widget_get_settings(GTK_WIDGET(area)),"notify::gtk-enable-animations",
        G_CALLBACK(+[](GtkSettings *,GParamSpec *,GtkGLArea *a) {
          static_cast<Window *>(g_object_get_data(G_OBJECT(a),"window"))->app->ledger.frame=true;
        }),area,G_CONNECT_DEFAULT);
    gtk_widget_realize(GTK_WIDGET(area));
    if (gtk_gl_area_get_error(area)) return false;
    if (!gdk_gl_context_is_shared(gtk_gl_area_get_context(area),app->device.desktop)) return false;
    if (access) watchAccess();
    app->windows.emplace(id,this);
    return true;
  }
};

Window *window(int64_t handle) { return reinterpret_cast<Window *>(handle); }
} // namespace

#include "nb_pointer.inc"
#include "nb_shell.inc"
#include "nb_views.inc"
void Window::releasePointer() { if (capture.area==GTK_WIDGET(area)) capture.release(); }
void Window::hidePointer(bool on) {
  if (typing==on) return;
  typing=on;
  if (!on) nb_host_window_set_cursor(reinterpret_cast<int64_t>(this),cursor);
  else if (!capture.granted || capture.area!=GTK_WIDGET(area))
    gtk_widget_set_cursor_from_name(GTK_WIDGET(area),"none");
}

int64_t nb_host_window_create_ex(int64_t handle, uint32_t role, uint32_t policy, uint32_t owner,
                                 const uint8_t *name, int n, int w, int h) {
  auto app = reinterpret_cast<App *>(handle);
  if (!app || !app->device.desktop || !app->nextWindow || role != NB_WINDOW_ROLE_PEER ||
      policy != NB_DOMAIN_MAIN_SHARED || n < 0 || (n && !name) || !good_dimensions(w,h)) return 0;
  auto it = app->windows.find(owner);
  if (owner && it == app->windows.end()) return 0;
  try {
    auto win = std::make_unique<Window>(app,w,h);
    return win->create(name,n,owner ? it->second : nullptr) ? reinterpret_cast<int64_t>(win.release()) : 0;
  } catch (const std::bad_alloc &) { return 0; }
}

int64_t nb_host_window_create(int64_t app, const uint8_t *title, int n, int w, int h) {
  return nb_host_window_create_ex(app,NB_WINDOW_ROLE_PEER,NB_DOMAIN_MAIN_SHARED,0,title,n,w,h);
}

extern "C" int64_t nb_win_window_create_standard(int64_t app,const uint8_t *title,int n,int w,int h) {
  return nb_host_window_create(app,title,n,w,h);
}

void nb_host_window_destroy(int64_t handle) { delete window(handle); }
void nb_host_window_show(int64_t handle) {
  auto w=window(handle);
  if (w->aux) {
    if (auto d=xdisplay(w)) {
      XSetWindowAttributes attrs{};
      attrs.override_redirect=True;
      XChangeWindowAttributes(d,gdk_x11_surface_get_xid(native(w)),CWOverrideRedirect,&attrs);
    }
    gtk_widget_set_visible(GTK_WIDGET(w->shell),true);
  } else if (w->quietShow) {
    w->quietShow=false;
    gdk_x11_surface_set_user_time(native(w),0);
    gtk_widget_set_visible(GTK_WIDGET(w->shell),true);
  } else gtk_window_present(w->shell);
  if (w->maxW || w->aspect) hints(w);
}
uint32_t nb_host_window_id(int64_t handle) { return window(handle)->id; }
int64_t nb_host_window_resource_domain(int64_t handle) { return reinterpret_cast<int64_t>(window(handle)->app); }
int32_t nb_host_window_is_key(int64_t handle) { return gtk_window_is_active(window(handle)->shell); }
uint32_t nb_host_window_metrics_gen(int64_t handle) { return window(handle)->generation; }

int32_t nb_host_window_get_metrics(int64_t handle, int *px, float *scale) {
  auto win = window(handle);
  if (!win || !px || !scale) return 0;
  win->resize();
  px[0] = win->w;
  px[1] = win->h;
  *scale = win->scale;
  return 1;
}

int32_t nb_host_window_submit_ext(int64_t handle, const uint8_t *base, int n, const uint8_t *side, int len) {
  auto win = window(handle);
  if (!win || !win->app->device.current()) return NB_SUBMIT_RETRY;
  win->wait();
  auto &t = win->target;
  if (!t || t->w != win->w || t->h != win->h)
    t.reset(new (std::nothrow) Target{win->app->device,win->app->book,win->w,win->h});
  int status;
  if ((win->holes || win->blur || win->views) && t) {
    Packet packet;
    status=validate(base,n,side,len,packet);
    if (status==NB_SUBMIT_ACCEPTED) {
      if (win->blur) linearColor(win->backdrop+8,packet.header.clear_rgba,1);
      if (!win->views) packet.header.clear_rgba=0;
      try {
        if (win->views && !win->views->prepare(packet,*t)) return NB_SUBMIT_NEED_FULL;
        status=t->submit(packet);
        t->views=nullptr;
        if (win->views && status==NB_SUBMIT_ACCEPTED) win->views->accept();
      } catch (const std::bad_alloc &) { t->views=nullptr; return NB_SUBMIT_RETRY; }
    }
  } else status=nb_host_offscreen_submit_ext(reinterpret_cast<int64_t>(t.get()),base,n,side,len);
  if (status == NB_SUBMIT_ACCEPTED && t->painted) {
    if (win->holes) hitRegion(win);
    win->signal();
    gtk_gl_area_queue_render(win->area);
  }
  return status;
}

int32_t nb_host_window_submit(int64_t handle, const uint8_t *base, int n) {
  return nb_host_window_submit_ext(handle,base,n,nullptr,0);
}

void nb_host_window_set_cursor(int64_t handle, int kind) {
  static const char *names[] = {"default","text","pointer","crosshair","grab","grabbing","ew-resize",
    "ns-resize","nwse-resize","nesw-resize","col-resize","row-resize","not-allowed","copy","alias","context-menu"};
  auto w=window(handle);
  w->cursor=kind;
  if (w->typing || (capture.granted && capture.area==GTK_WIDGET(w->area))) return;
  gtk_widget_set_cursor_from_name(GTK_WIDGET(w->area), names[kind >= 0 && kind < 16 ? kind : 0]);
}

int32_t nb_host_window_op(int64_t handle, uint32_t id, int op, double *v, const uint16_t *name, int n) {
  auto app = reinterpret_cast<App *>(handle);
  if (!app || !app->device.desktop || !v) return 0;
  if (op==32) {
    auto seat=gdk_display_get_default_seat(gdk_display_get_default());
    auto keyboard=seat ? gdk_seat_get_keyboard(seat) : nullptr;
    if (!keyboard) return 0;
    v[0]=gdk_device_get_caps_lock_state(keyboard);
    return 1;
  }
  if (!op) {
    auto displays = gdk_display_get_monitors(gdk_display_get_default());
    auto monitor = GDK_MONITOR(g_list_model_get_item(displays,id));
    if (!monitor) return 0;
    GdkRectangle r{};
    gdk_monitor_get_geometry(monitor,&r);
    for (int i : {0,4}) { v[i]=r.x; v[i+1]=r.y; v[i+2]=r.width; v[i+3]=r.height; }
    if (GDK_IS_X11_MONITOR(monitor)) {
      gdk_x11_monitor_get_workarea(monitor,&r);
      v[4]=r.x; v[5]=r.y; v[6]=r.width; v[7]=r.height;
    }
    v[8]=id+1;
    v[9]=gdk_monitor_get_scale(monitor);
    v[10]=id==0;
    g_object_unref(monitor);
    return 1;
  }
  auto it = app->windows.find(id);
  if (it == app->windows.end()) return 0;
  auto win = it->second;
  auto shell = win->shell;
  if (op==31) { win->quietShow=xdisplay(win)!=nullptr; return win->quietShow; }
  if (op==30) {
    auto d=xdisplay(win);
    if (!d || !XQueryTree || !XFree) return 0;
    v[0]=-1;
    if (!gtk_widget_get_mapped(GTK_WIDGET(shell))) return 1;
    // Reparenting window managers stack frames, not the client windows.
    XWindow child=gdk_x11_surface_get_xid(native(win)), root, parent, *list=nullptr;
    unsigned n=0;
    for (int depth=0;depth<64;++depth) {
      if (!XQueryTree(d,child,&root,&parent,&list,&n)) return 0;
      if (list) XFree(list);
      if (root==parent) {
        if (!XQueryTree(d,root,&root,&parent,&list,&n)) return 0;
        for (unsigned i=0;i<n;++i) if (list[i]==child) v[0]=n-i-1;
        if (list) XFree(list);
        return 1;
      }
      child=parent;
    }
    return 0;
  }
  switch (op) {
    case 1: {
      auto surface = gtk_native_get_surface(GTK_NATIVE(shell));
      std::fill(v,v+14,0.);
      int x,y;
      origin(win,x,y);
      auto scale=gdk_surface_get_scale(surface);
      v[0]=x/scale; v[1]=y/scale;
      v[2]=win->w/win->scale;
      v[3]=win->h/win->scale;
      v[4]=win->minW;
      v[5]=win->minH;
      v[6]=win->maxW; v[7]=win->maxH; v[8]=win->aspect;
      v[9]=gtk_window_get_resizable(shell);
      v[10]=gtk_window_is_fullscreen(shell);
      v[11]=surface && (gdk_toplevel_get_state(GDK_TOPLEVEL(surface)) & GDK_TOPLEVEL_STATE_MINIMIZED);
      v[12]=gtk_window_is_maximized(shell);
      return 1;
    }
    case 2: win->title=utf8(name,n); win->updateTitle(); break;
    case 3: win->edited=v[0]!=0; win->updateTitle(); break;
    case 5: {
      auto d=xdisplay(win);
      if (!d) return 0;
      auto scale=gdk_surface_get_scale(native(win));
      gtk_window_set_default_size(shell,std::ceil(v[2]),std::ceil(v[3]));
      if (win->initial) gtk_widget_set_size_request(GTK_WIDGET(win->area),win->minW,win->minH);
      XMoveResizeWindow(d,gdk_x11_surface_get_xid(native(win)),std::lround(v[0]*scale),
          std::lround(v[1]*scale),std::lround(v[2]*scale),std::lround(v[3]*scale));
      XFlush(d);
      break;
    }
    case 6:
      for (int i=0;i<5;++i) if (!(v[i]>=0 && v[i]<=1e6)) return 0;
      if ((v[2] || v[3] || v[4]) && !xdisplay(win)) return 0;
      win->maxW=std::ceil(v[2]);
      win->maxH=std::ceil(v[3]);
      win->aspect=v[4];
      hints(win);
      win->minW=std::ceil(v[0]);
      win->minH=std::ceil(v[1]);
      gtk_widget_set_size_request(GTK_WIDGET(win->area),win->initial ? std::max(win->w,win->minW) : win->minW,
                                  win->initial ? std::max(win->h,win->minH) : win->minH);
      break;
    case 7: gtk_window_set_resizable(shell,v[0]!=0); break;
    case 8: (v[0] ? gtk_window_fullscreen : gtk_window_unfullscreen)(shell); break;
    case 9: (v[0] ? gtk_window_minimize : gtk_window_unminimize)(shell); break;
    case 11: return stateHint(win,"_NET_WM_STATE_ABOVE",v[0]!=0);
    case 12: return stateHint(win,"_NET_WM_STATE_STICKY",v[0]!=0);
    case 13:
      if ((win->blur || win->views) && v[0]) return 0;
      if (win->holes==(v[0]!=0)) return 1;
      win->holes=v[0]!=0;
      if (!win->holes) gdk_surface_set_input_region(native(win),nullptr);
      transparent(win);
      break;
    case 14: return roleAction(win,int(v[0]));
    case 15:
      if (!xdisplay(win)) return 0;
      gdk_x11_surface_set_skip_taskbar_hint(native(win),v[0]==0);
      break;
    case 17: {
      if (!(v[0]>=1 && v[1]>=1 && v[0]<=1e6 && v[1]<=1e6) || gtk_window_is_fullscreen(shell) ||
          gtk_window_is_maximized(shell) ||
          (gdk_toplevel_get_state(GDK_TOPLEVEL(native(win))) & GDK_TOPLEVEL_STATE_MINIMIZED)) return 0;
      auto area=GTK_WIDGET(win->area);
      int w=std::ceil(v[0]), h=std::ceil(v[1]);
      if (win->initial) {
        gtk_widget_set_size_request(area,std::max(w,win->minW),std::max(h,win->minH));
        break;
      }
      // A title bar that GTK draws is part of the default size.
      gtk_window_set_default_size(shell,w+gtk_widget_get_width(GTK_WIDGET(shell))-gtk_widget_get_width(area),
                                  h+gtk_widget_get_height(GTK_WIDGET(shell))-gtk_widget_get_height(area));
      break;
    }
    case 22: return material(win,v);
    case 23: return capture.change(win,uint32_t(v[0]),v[1]!=0);
    case 10: (v[0] ? gtk_window_maximize : gtk_window_unmaximize)(shell); break;
    default: return 0;
  }
  return 1;
}

#ifdef NB_LINUX_TEST
int64_t nb_test_window_target(int64_t handle) { return reinterpret_cast<int64_t>(window(handle)->target.get()); }
unsigned nb_test_mismatches(int64_t handle) { return window(handle)->mismatches; }
unsigned nb_test_iterations(int64_t handle) { return reinterpret_cast<App *>(handle)->ledger.iterations; }
uint32_t nb_test_presented(int64_t handle,int row) { return window(handle)->samples[row]; }
#endif
