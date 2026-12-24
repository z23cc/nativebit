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
out vec4 pixel;
void main() {
  vec4 c = texture(frame,uv);
  vec3 rgb = clamp(c.rgb/max(c.a,1e-6),0.0,1.0);
  rgb = mix(1.055*pow(rgb,vec3(1.0/2.4))-0.055,12.92*rgb,lessThanEqual(rgb,vec3(0.0031308)));
  pixel = vec4(rgb*c.a,c.a);
}
)glsl";

struct Paste;
struct Window {
  Paste *paste=nullptr;
  void cancelPaste();
  void readClipboard(uint64_t token=0);
  gulong clipWatch=0;
  GtkDropTarget *drop=nullptr;
  int (*hover)(int64_t,float,float,int64_t,int)=nullptr;
  GdkDrag *dragging=nullptr;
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
  std::vector<float> drag;
  App *app;
  uint32_t id, generation = 1;
  GtkWindow *shell = nullptr;
  GtkGLArea *area = nullptr;
  int w, h, minW = 0, minH = 0;
  float scale = 1;
  bool edited = false, initial = true;
  std::string title;
  std::unique_ptr<Target> target;
  GLuint present = 0;
  GLsync fence = nullptr;
  unsigned tick = 0, active[3]{};
  double zoom=1;
  void releasePointer();
  float mouseX = 0, mouseY = 0;
  std::set<guint> pressed;
  void listen();
  void process(const Key &);
  void key(GtkEventControllerKey *,guint,guint,GdkModifierType,bool);
  void pointer(GtkEventController *,unsigned,unsigned,float,float);
#ifdef NB_LINUX_TEST
  uint32_t samples[2]{}, mismatches = 0;
#endif

  Window(App *host, int width, int height) : app(host), id(host->nextWindow++), w(width), h(height) {}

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

  ~Window() {
    if (!shell) return;
    releasePointer();
    app->cancelDialogs(id);
    syncing=true;
    for (auto peer:peers) g_signal_handlers_disconnect_by_data(peer,this);
    g_object_set_data(G_OBJECT(shell),"nb-window",nullptr);
    g_clear_object(&status);
    if (clipWatch) g_signal_handler_disconnect(gtk_widget_get_clipboard(GTK_WIDGET(area)),clipWatch);
    cancelPaste();
    if (dragging) {
      g_signal_handlers_disconnect_by_data(dragging,this);
      g_clear_object(&dragging);
    }
    ime.detach();
    app->windows.erase(id);
    if (app->device.current()) {
      wait();
      glDeleteProgram(present);
    }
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
    float s = float(gdk_surface_get_scale(surface));
    int x = std::lround(gtk_widget_get_width(widget)*s);
    int y = std::lround(gtk_widget_get_height(widget)*s);
    if (x == w && y == h && s == scale) return;
    w = x;
    h = y;
    scale = s;
    ++generation;
    app->ledger.signal(id,4,w,h,scale);
  }

  static gboolean render(GtkGLArea *, GdkGLContext *context, Window *win) {
    auto &t = win->target;
    auto &gpu = win->app->device;
    // A resize requests a render before the new viewport event has reached the driver.
    if (!t || !t->accepted || t->w!=win->w || t->h!=win->h || t->generation != gpu.generation ||
        !gpu.desktop || !gdk_gl_context_is_shared(context,gpu.desktop)) return FALSE;
    if (!win->present) win->present = program(presentVertex,presentFragment);
    if (!win->present) return FALSE;
    win->wait();
    glDisable(GL_BLEND);
    glDisable(GL_SCISSOR_TEST);
    glUseProgram(win->present);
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
    return TRUE;
  }

  bool create(const uint8_t *name, int n, Window *owner) {
    shell = GTK_WINDOW(gtk_window_new());
    if (n) title.assign(reinterpret_cast<const char *>(name),n);
    updateTitle();
    if (owner) gtk_window_set_transient_for(shell,owner->shell);

    area = GTK_GL_AREA(gtk_gl_area_new());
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
    g_signal_connect(area,"render",G_CALLBACK(render),this);
    g_signal_connect(area,"resize",G_CALLBACK(+[](GtkGLArea *,int,int,Window *win) {
      win->resize();
    }),this);
    ime.attach(GTK_WIDGET(area),app->ledger,id);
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
void Window::releasePointer() { if (capture.area==GTK_WIDGET(area)) capture.release(); }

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

void nb_host_window_destroy(int64_t handle) { delete window(handle); }
void nb_host_window_show(int64_t handle) { gtk_window_present(window(handle)->shell); }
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
  int status = nb_host_offscreen_submit_ext(reinterpret_cast<int64_t>(t.get()),base,n,side,len);
  if (status == NB_SUBMIT_ACCEPTED && t->painted) {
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
  if (capture.granted && capture.area==GTK_WIDGET(window(handle)->area)) return;
  gtk_widget_set_cursor_from_name(GTK_WIDGET(window(handle)->area), names[kind >= 0 && kind < 16 ? kind : 0]);
}

int32_t nb_host_window_op(int64_t handle, uint32_t id, int op, double *v, const uint16_t *name, int n) {
  auto app = reinterpret_cast<App *>(handle);
  if (!app || !app->device.desktop || !v) return 0;
  if (!op) {
    auto displays = gdk_display_get_monitors(gdk_display_get_default());
    auto monitor = GDK_MONITOR(g_list_model_get_item(displays,id));
    if (!monitor) return 0;
    GdkRectangle r{};
    gdk_monitor_get_geometry(monitor,&r);
    for (int i : {0,4}) { v[i]=r.x; v[i+1]=r.y; v[i+2]=r.width; v[i+3]=r.height; }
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
  switch (op) {
    case 1: {
      auto surface = gtk_native_get_surface(GTK_NATIVE(shell));
      std::fill(v,v+14,0.);
      v[2]=win->w/win->scale;
      v[3]=win->h/win->scale;
      v[4]=win->minW;
      v[5]=win->minH;
      v[9]=gtk_window_get_resizable(shell);
      v[10]=gtk_window_is_fullscreen(shell);
      v[11]=surface && (gdk_toplevel_get_state(GDK_TOPLEVEL(surface)) & GDK_TOPLEVEL_STATE_MINIMIZED);
      v[12]=gtk_window_is_maximized(shell);
      return 1;
    }
    case 2: win->title=utf8(name,n); win->updateTitle(); break;
    case 3: win->edited=v[0]!=0; win->updateTitle(); break;
    case 6:
      if (v[2] || v[3] || v[4] || !(v[0]>=0 && v[0]<=1e6 && v[1]>=0 && v[1]<=1e6)) return 0;
      win->minW=std::ceil(v[0]);
      win->minH=std::ceil(v[1]);
      gtk_widget_set_size_request(GTK_WIDGET(win->area),win->initial ? std::max(win->w,win->minW) : win->minW,
                                  win->initial ? std::max(win->h,win->minH) : win->minH);
      break;
    case 7: gtk_window_set_resizable(shell,v[0]!=0); break;
    case 8: (v[0] ? gtk_window_fullscreen : gtk_window_unfullscreen)(shell); break;
    case 9: (v[0] ? gtk_window_minimize : gtk_window_unminimize)(shell); break;
    case 23: return capture.change(win,uint32_t(v[0]),v[1]!=0);
    case 10: (v[0] ? gtk_window_maximize : gtk_window_unmaximize)(shell); break;
    default: return 0;
  }
  return 1;
}

#ifdef NB_LINUX_TEST
unsigned nb_test_mismatches(int64_t handle) { return window(handle)->mismatches; }
unsigned nb_test_iterations(int64_t handle) { return reinterpret_cast<App *>(handle)->ledger.iterations; }
uint32_t nb_test_presented(int64_t handle,int row) { return window(handle)->samples[row]; }
#endif
