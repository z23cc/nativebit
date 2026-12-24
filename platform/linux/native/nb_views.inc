namespace {
struct ViewLayer { GtkWidget parent; Views *views; };
struct ViewLayerClass { GtkWidgetClass parent; };
G_DEFINE_TYPE(ViewLayer,nb_view_layer,GTK_TYPE_WIDGET)
static void nb_view_layer_init(ViewLayer *) {}

struct Slot {
  GtkWidget *child;
  uint64_t packed;
  bool retired=false;
  bool active=false,shown=false;
};

static bool tabStop(GtkWidget *widget) {
  if (!gtk_widget_is_sensitive(widget)) return false;
  if (gtk_widget_get_focusable(widget)) return true;
  for (auto child=gtk_widget_get_first_child(widget);child;child=gtk_widget_get_next_sibling(child))
    if (gtk_widget_get_visible(child) && tabStop(child)) return true;
  return false;
}

struct Views {
  Window *owner;
  ViewLayer *layer;
  nb_view::Frame staged{},shown{};
  std::map<uint64_t,Slot> slots;
  std::map<std::string,NbLinuxViewFactory> factories;
  std::set<guint> reserved;
  std::deque<std::pair<float,float>> presses;
  std::deque<uint64_t> failed;
  uint64_t wanted=0;

  explicit Views(Window *w):owner(w) {
    auto area=GTK_WIDGET(w->area);
    // Keep the GL area on top. Its contains() yields only for native input regions.
    auto parent=gtk_widget_get_parent(area);
    g_object_ref(area);
    if (GTK_IS_OVERLAY(parent)) {
      if (gtk_overlay_get_child(GTK_OVERLAY(parent))!=area) {
        layer=reinterpret_cast<ViewLayer *>(gtk_overlay_get_child(GTK_OVERLAY(parent)));
        layer->views=this;
        g_object_unref(area);
        return;
      }
      gtk_overlay_set_child(GTK_OVERLAY(parent),nullptr);
    }
    else {
      gtk_window_set_child(w->shell,nullptr);
      parent=gtk_overlay_new();
      gtk_window_set_child(w->shell,parent);
      g_object_ref(w->keyboard);
      gtk_widget_remove_controller(area,w->keyboard);
      gtk_widget_add_controller(GTK_WIDGET(w->shell),w->keyboard);
    }
    auto base=GTK_WIDGET(g_object_new(nb_view_layer_get_type(),nullptr));
    layer=reinterpret_cast<ViewLayer *>(base);
    layer->views=this;
    gtk_overlay_set_child(GTK_OVERLAY(parent),base);
    gtk_overlay_add_overlay(GTK_OVERLAY(parent),area);
    gtk_overlay_set_measure_overlay(GTK_OVERLAY(parent),area,true);
    g_object_unref(area);
    gtk_widget_realize(area);
    auto click=gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click),0);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click),GTK_PHASE_CAPTURE);
    g_signal_connect(click,"pressed",G_CALLBACK(+[](GtkGestureClick *,int,double x,double y,ViewLayer *l) {
      auto v=l->views;
      if (!v) return;
      if (v->presses.size()<256) v->presses.emplace_back(x,y);
      v->owner->app->ledger.frame=true;
    }),layer);
    gtk_widget_add_controller(base,GTK_EVENT_CONTROLLER(click));
  }
  ~Views() {
    layer->views=nullptr;
    for (auto &[_,s]:slots) release(s.child);
  }

  void release(GtkWidget *child) {
    g_signal_handlers_disconnect_by_data(child,this);
    gtk_widget_unparent(child);
  }

  static void detached(GtkWidget *widget,GParamSpec *,Views *v) {
    if (gtk_widget_get_parent(widget)==GTK_WIDGET(v->layer)) return;
    for (auto it=v->slots.begin();it!=v->slots.end();++it) {
      if (it->second.child!=widget) continue;
      g_signal_handlers_disconnect_by_data(widget,v);
      v->failed.push_back(it->first);
      v->slots.erase(it);
      v->owner->app->ledger.frame=true;
      return;
    }
  }

  uint64_t focused() {
    auto f=gtk_window_get_focus(owner->shell);
    if (f) for (auto &[id,s]:slots)
      if (s.active && (s.child==f || gtk_widget_is_ancestor(f,s.child))) return id;
    return 0;
  }

  void focus(uint64_t id,int action) {
    wanted=id;
    auto it=slots.find(id);
    if (it==slots.end() || !it->second.active) {
      if (focused()) gtk_widget_grab_focus(GTK_WIDGET(owner->area));
      return;
    }
    auto child=it->second.child;
    if (action!=7 || focused()!=id) {
      if (!gtk_widget_child_focus(child,action==5 ? GTK_DIR_TAB_BACKWARD : GTK_DIR_TAB_FORWARD))
        gtk_widget_grab_focus(child);
    }
  }

  bool prepare(const Packet &p,Target &target) {
    auto &h=p.header;
    if (staged.metrics && (staged.id!=h.frame_id || staged.metrics!=owner->generation ||
        std::fabs(staged.scale-h.scale_factor)>1e-4f)) return false;
    unsigned next=0;
    auto &rows=staged.rows;
    rows.erase(std::remove_if(rows.begin(),rows.end(),[&](auto &r) {
      auto it=slots.find(r.id);
      return it==slots.end() || it->second.retired;
    }),rows.end());
    for (auto &r:rows) {
      if (r.command<next || r.command>=h.cmd_count) return false;
      next=r.command+1;
      auto c=record<NbCmdWire>(p.commands,r.command);
      if (c.tag!=NB_CMD_DRAW_QUAD_RANGE || c.w2!=1 || c.w1>=h.quad_count) return false;
      auto q=record<NbQuad>(p.quads,c.w1);
      if (r.x!=q.x || r.y!=q.y || r.w!=q.w || r.h!=q.h) return false;
    }
    target.views=rows.empty() ? nullptr : &rows;
    return true;
  }

  void accept() {
    shown=std::move(staged);
    owner->nativeViews=!shown.rows.empty();
    auto old=focused();
    for (auto &[_,s]:slots) s.shown=s.active=false;
    for (auto &r:shown.rows) {
      auto &s=slots.at(r.id);
      s.shown=true;
      s.active=!r.inert;
      gtk_widget_set_visible(s.child,true);
      gtk_widget_set_can_target(s.child,s.active);
      gtk_accessible_update_state(GTK_ACCESSIBLE(s.child),GTK_ACCESSIBLE_STATE_HIDDEN,r.inert,-1);
    }
    if (old && !focused()) gtk_widget_grab_focus(GTK_WIDGET(owner->area));
    for (auto &[_,s]:slots) if (!s.shown) gtk_widget_set_visible(s.child,false);
    gtk_widget_queue_allocate(GTK_WIDGET(layer));
    if (wanted) focus(wanted,7);
  }

  void allocate() {
    for (auto &r:shown.rows) {
      auto it=slots.find(r.id);
      if (it==slots.end() || !gtk_widget_get_visible(it->second.child)) continue;
      float s=shown.scale;
      graphene_point_t pt{r.x/s,r.y/s};
      auto transform=gsk_transform_scale(gsk_transform_translate(nullptr,&pt),r.zoom,r.zoom);
      gtk_widget_allocate(it->second.child,std::max(1,int(std::lround(r.w/(s*r.zoom)))),
          std::max(1,int(std::lround(r.h/(s*r.zoom)))),-1,transform);
    }
  }
};

static void nb_view_layer_class_init(ViewLayerClass *klass) {
  GTK_WIDGET_CLASS(klass)->size_allocate=[](GtkWidget *widget,int,int,int) {
    auto v=reinterpret_cast<ViewLayer *>(widget)->views;
    if (v) v->allocate();
  };
}

static void nb_scene_area_class_init(NbSceneAreaClass *klass) {
  GTK_WIDGET_CLASS(klass)->contains=[](GtkWidget *area,double x,double y)->gboolean {
    auto w=static_cast<Window *>(g_object_get_data(G_OBJECT(area),"window"));
    if (w && w->views) {
      auto &v=*w->views;
      for (auto &r:v.shown.rows) {
        auto it=v.slots.find(r.id);
        if (it!=v.slots.end() && it->second.active && nb_view::contains(r,x*v.shown.scale,y*v.shown.scale))
          return false;
      }
    }
    return GTK_WIDGET_CLASS(nb_scene_area_parent_class)->contains(area,x,y);
  };
}

bool Window::nativeFocus() { return views && views->focused(); }
bool Window::nativeKey(guint sym,GdkModifierType state) {
  if (!nativeFocus()) return false;
  if (sym==GDK_KEY_Tab || sym==GDK_KEY_ISO_Left_Tab || sym==GDK_KEY_Escape) return false;
  return modifiers(state)!=NB_MOD_CTRL || !views->reserved.count(gdk_keyval_to_lower(sym));
}
}

extern "C" {
int nb_views_enable(int64_t handle) {
  auto w=window(handle);
  if (!w || w->views || w->holes || w->blur || gtk_widget_get_mapped(GTK_WIDGET(w->shell))) return 0;
  w->views=std::make_shared<Views>(w);
  return 1;
}
void nb_views_disable(int64_t handle) { window(handle)->views.reset(); }
int nb_linux_register_view(int64_t app,uint32_t id,const char *name,NbLinuxViewFactory make) {
  auto host=reinterpret_cast<App *>(app);
  if (!host || !host->windows.count(id)) return 0;
  auto &v=host->windows.at(id)->views;
  return v && name && *name && make && v->factories.emplace(name,make).second;
}
int nb_views_create(int64_t handle,uint64_t id,uint64_t packed,const uint8_t *name,int len,uint32_t style) {
  auto w=window(handle);
  auto &v=w->views;
  if (!v || !id || !name || len<=0 || len>255 || v->slots.count(id)) return -1;
  std::string key(reinterpret_cast<const char *>(name),len);
  GtkWidget *child=nullptr;
  if (v->factories.count(key)) child=v->factories.at(key)(w->id,packed,id,style);
  else if (key=="GtkEntry") child=gtk_entry_new();
  else if (key=="GtkTextView") child=gtk_text_view_new();
  if (!child || gtk_widget_get_parent(child)) return -1;
  gtk_widget_set_visible(child,false);
  gtk_widget_set_parent(child,GTK_WIDGET(v->layer));
  v->slots.emplace(id,Slot{child,packed});
  g_signal_connect(child,"notify::parent",G_CALLBACK(Views::detached),v.get());
  return tabStop(child);
}
int nb_views_reserve(int64_t handle,const uint8_t *name,int len) {
  if (len!=1 || !name || *name<32 || *name>126) return 0;
  window(handle)->views->reserved.insert(g_ascii_tolower(*name));
  return 1;
}
void nb_views_begin(int64_t handle,uint32_t frame,uint32_t metrics,float scale) {
  window(handle)->views->staged={frame,metrics,scale,{}};
}
int nb_views_place(int64_t handle,uint64_t id,uint64_t packed,uint32_t command,int inert,const float *a,int n) {
  auto &v=*window(handle)->views;
  auto it=v.slots.find(id);
  if (it==v.slots.end()) return 3;
  if (it->second.packed!=packed || !a || n<15 || !(v.staged.scale>0) ||
      !std::isfinite(v.staged.scale) || !(a[8]>0 && a[8]<=1 && a[9]>0) ||
      !std::all_of(a,a+n,[](float x){return std::isfinite(x);})) return 0;
  v.staged.rows.push_back({id,command,inert!=0,a[0],a[1],a[2],a[3],a[4],a[5],a[6],a[7],a[8],a[9],{a+10,a+n}});
  return it->second.retired ? 3 : tabStop(it->second.child) ? 2 : 1;
}
uint64_t nb_views_failed(int64_t handle) {
  auto &v=*window(handle)->views;
  if (v.failed.empty()) return 0;
  auto id=v.failed.front();
  v.failed.pop_front();
  return id;
}
uint64_t nb_views_focused(int64_t handle) { return window(handle)->views->focused(); }
int nb_views_press(int64_t handle,float *xy) {
  auto &q=window(handle)->views->presses;
  if (q.empty()) return 0;
  xy[0]=q.front().first; xy[1]=q.front().second;
  q.pop_front();
  return 1;
}
void nb_views_action(int64_t handle,uint64_t id,int op) {
  auto &v=*window(handle)->views;
  if (op==4 || op==5 || op==7) return v.focus(id,op);
  auto it=v.slots.find(id);
  if (it==v.slots.end()) return;
  auto &s=it->second;
  if (op!=3 && v.wanted==id) v.wanted=0;
  if (op!=3 && v.focused()==id) gtk_widget_grab_focus(GTK_WIDGET(v.owner->area));
  if (!op) {
    v.release(s.child);
    v.slots.erase(it);
  } else if (op==1 || op==2) {
    s.retired|=op==1;
    s.active=false;
    gtk_widget_set_visible(s.child,false);
  }
}
}
