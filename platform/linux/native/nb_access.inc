namespace {
// Wire order, 1..45. The peers participate in GTK accessibility and focus only.
// Rendering and hit testing stay with the GL area.
#define ROLE(r) GTK_ACCESSIBLE_ROLE_##r
constexpr GtkAccessibleRole roles[]={
  ROLE(NONE),ROLE(GROUP),ROLE(BUTTON),ROLE(TEXT_BOX),ROLE(TEXT_BOX),ROLE(LABEL),
  ROLE(LIST),ROLE(LIST_ITEM),ROLE(MENU),ROLE(MENU_ITEM),ROLE(REGION),ROLE(CHECKBOX),
  ROLE(RADIO_GROUP),ROLE(RADIO),ROLE(SWITCH),ROLE(TAB_LIST),ROLE(TAB),ROLE(TAB_PANEL),
  ROLE(COMBO_BOX),ROLE(LIST_BOX),ROLE(OPTION),ROLE(TOOLTIP),ROLE(STATUS),ROLE(DIALOG),
  ROLE(ALERT),ROLE(LINK),ROLE(TOGGLE_BUTTON),ROLE(BUTTON),ROLE(SLIDER),ROLE(PROGRESS_BAR),
  ROLE(SEPARATOR),ROLE(TOOLBAR),ROLE(MENU_BAR),ROLE(IMG),ROLE(HEADING),ROLE(TREE),
  ROLE(TREE_ITEM),ROLE(GRID),ROLE(TABLE),ROLE(ROW),ROLE(COLUMN_HEADER),ROLE(ROW_HEADER),
  ROLE(CELL),ROLE(MENU_ITEM_CHECKBOX),ROLE(MENU_ITEM_RADIO),ROLE(SPIN_BUTTON)
};
#undef ROLE
static_assert(std::size(roles)==NB_AX_ROLE_MAX_V7+1);

struct Readable;
struct Peer {
  uint64_t id;
  unsigned role;
  GtkWidget *children;
  std::unique_ptr<Readable> text{};
};

Peer *peer(GtkWidget *widget) {
  return static_cast<Peer *>(g_object_get_data(G_OBJECT(widget),"nb-peer"));
}

void Window::queueAction(GtkWidget *widget,uint32_t kind,const std::string &value) {
  if (syncing) return;
  auto found=ax.index.find(peer(widget)->id);
  if (found==ax.index.end() || peers[found->second]!=widget) return;
  auto &r=ax.nodes[found->second].record;
  if (!(r.flags&NB_AX_NODE_FLAG_ENABLED)) return;
  if (kind==NB_AX_ACTION_FOCUS && (!gtk_widget_get_focusable(widget) ||
      (r.flags&NB_AX_NODE_FLAG_FOCUSED))) return;
  if (kind==NB_AX_ACTION_PRESS && !(r.flags&NB_AX_NODE_FLAG_PRESS)) return;
  auto &l=app->ledger;
  auto token=l.next++;
  Payload p{{0,NB_DISPATCH_CHAN_AX_ACTION,id,token},{kind,id,ax.revision}};
  p.number=r.packed_id;
  p.bytes=value;
  l.entries.emplace(token,std::move(p));
}

#include "nb_readable.h"

GtkWidget *makePeer(Window *w,const NbAxNodeRecord &r) {
  bool press=r.flags&NB_AX_NODE_FLAG_PRESS;
  auto type=press ? GTK_TYPE_BUTTON : nb_ax_role_is_text(r.role) ? nb_readable_get_type() :
    r.role==NB_AX_ROLE_SLIDER || r.role==NB_AX_ROLE_SPIN_BUTTON || r.role==NB_AX_ROLE_PROGRESS_BAR
    ? nb_range_get_type() : GTK_TYPE_FIXED;
  auto widget=GTK_WIDGET(g_object_new(type,"accessible-role",roles[r.role],nullptr));
  auto p=new Peer{r.packed_id,r.role,press ? nullptr : widget};
  g_object_set_data_full(G_OBJECT(widget),"nb-peer",p,[](void *ptr) { delete static_cast<Peer *>(ptr); });
  if (GTK_IS_ACCESSIBLE_TEXT(widget)) p->text=std::make_unique<Readable>();
  if (press) g_signal_connect(widget,"clicked",G_CALLBACK(+[](GtkWidget *self,Window *win) {
    win->queueAction(self,NB_AX_ACTION_PRESS);
  }),w);
  g_signal_connect(widget,"notify::has-focus",G_CALLBACK(+[](GtkWidget *self,GParamSpec *,Window *win) {
    if (gtk_widget_has_focus(self)) win->queueAction(self,NB_AX_ACTION_FOCUS);
  }),w);
  return widget;
}

void updatePeer(GtkWidget *widget,const AxNode &node) {
  auto &r=node.record;
  auto a=GTK_ACCESSIBLE(widget);
  auto f=r.flags;
  gtk_widget_set_sensitive(widget,f&NB_AX_NODE_FLAG_ENABLED);
  bool legacy=r.role==2 || r.role==3 || r.role==4 || r.role==7 || r.role==9 ||
              (r.flags&(NB_AX_NODE_FLAG_PRESS|NB_AX_NODE_FLAG_SETTABLE));
  gtk_widget_set_focusable(widget,!(f&NB_AX_NODE_NAMED) && (r.role<=NB_AX_ROLE_MAX_V1 ? legacy : bool(f&NB_AX_NODE_FLAG_FOCUSABLE)));
  gtk_widget_set_size_request(widget,int(std::clamp(r.w,1.f,65535.f)),int(std::clamp(r.h,1.f,65535.f)));
  // GTK 4.14 does not export all ARIA relations over AT-SPI. Keep the
  // same context available to clients that can only read Description.
  std::string description=node.hint;
  auto note=[&](std::string s) { if (!description.empty()) description+=", "; description+=s; };
  if (auto current=(f&NB_AX_NODE_CURRENT)>>14) {
    static const char *kinds[]={"","current page","current step","current date","current"};
    note(kinds[current]);
  }
  if (r.role==NB_AX_ROLE_GRID || r.role==NB_AX_ROLE_TABLE) {
    gtk_accessible_update_relation(a,GTK_ACCESSIBLE_RELATION_ROW_COUNT,r.row_index,
      GTK_ACCESSIBLE_RELATION_COL_COUNT,r.row_count,-1);
    note(std::to_string(r.row_index)+" rows, "+std::to_string(r.row_count)+" columns");
  }
  if (r.role==NB_AX_ROLE_TABLE_ROW || node.state.rows) {
    gtk_accessible_update_relation(a,GTK_ACCESSIBLE_RELATION_ROW_INDEX,r.row_index,-1);
    note("row "+std::to_string(r.row_index));
  }
  if (node.state.rows) {
    gtk_accessible_update_relation(a,GTK_ACCESSIBLE_RELATION_COL_INDEX,r.row_count,
      GTK_ACCESSIBLE_RELATION_ROW_SPAN,node.state.rows,GTK_ACCESSIBLE_RELATION_COL_SPAN,node.state.columns,-1);
    note("column "+std::to_string(r.row_count));
    if (node.state.rows>1 || node.state.columns>1)
      note("spans "+std::to_string(node.state.rows)+" by "+std::to_string(node.state.columns));
    if (r.role==NB_AX_ROLE_COLUMN_HEADER) {
      gtk_accessible_update_property(a,GTK_ACCESSIBLE_PROPERTY_SORT,node.state.sort,-1);
      if (node.state.sort) note(node.state.sort==1 ? "ascending" : "descending");
    }
  }
  gtk_accessible_update_property(a,GTK_ACCESSIBLE_PROPERTY_LABEL,node.label.c_str(),
    GTK_ACCESSIBLE_PROPERTY_KEY_SHORTCUTS,node.shortcut.c_str(),
    GTK_ACCESSIBLE_PROPERTY_DESCRIPTION,description.c_str(),-1);
  if (peer(widget)->text) peer(widget)->text->update(widget,node);
  if (GTK_IS_ACCESSIBLE_RANGE(widget)) readRange(a,node);
  if (node.state.position>0 && node.state.size>0)
    gtk_accessible_update_relation(a,GTK_ACCESSIBLE_RELATION_POS_IN_SET,node.state.position,
                                   GTK_ACCESSIBLE_RELATION_SET_SIZE,node.state.size,-1);
  if (r.role==NB_AX_ROLE_HEADING || r.role==NB_AX_ROLE_TREE_ITEM)
    gtk_accessible_update_property(a,GTK_ACCESSIBLE_PROPERTY_LEVEL,r.row_index,-1);
  if (r.role==11 || r.role==13 || r.role==14 || r.role==43 || r.role==44 || r.role==26)
    gtk_accessible_update_state(a,r.role==26 ? GTK_ACCESSIBLE_STATE_PRESSED : GTK_ACCESSIBLE_STATE_CHECKED,
        f&NB_AX_NODE_MIXED ? GTK_ACCESSIBLE_TRISTATE_MIXED :
        f&NB_AX_NODE_FLAG_CHECKED ? GTK_ACCESSIBLE_TRISTATE_TRUE : GTK_ACCESSIBLE_TRISTATE_FALSE,-1);
  if (r.role==7 || r.role==16 || r.role==20 || r.role==36 || r.role==39 || r.role==42)
    gtk_accessible_update_state(a,GTK_ACCESSIBLE_STATE_SELECTED,bool(f&NB_AX_NODE_FLAG_SELECTED),-1);
  if (nb_ax_allows_expand(r.role,f))
    gtk_accessible_update_state(a,GTK_ACCESSIBLE_STATE_EXPANDED,bool(f&NB_AX_NODE_FLAG_EXPANDED),-1);
  if (nb_ax_role_allows_invalid(r.role))
    gtk_accessible_update_state(a,GTK_ACCESSIBLE_STATE_INVALID,
        f&NB_AX_NODE_FLAG_INVALID ? GTK_ACCESSIBLE_INVALID_TRUE : GTK_ACCESSIBLE_INVALID_FALSE,-1);
}

void Window::syncPeers() {
  int modal=-1;
  for (size_t i=0;i<ax.nodes.size();++i)
    if (ax.nodes[i].record.role==NB_AX_ROLE_MODAL_DIALOG) modal=int(i);
  syncing=true;
  struct Guard { bool &value; ~Guard() { value=false; } } guard{syncing};
  std::vector<GtkWidget *> next;
  next.reserve(ax.nodes.size());
  GtkWidget *focus=nullptr;
  for (auto &node:ax.nodes) {
    auto &r=node.record;
    auto parent=access;
    float x=r.x,y=r.y;
    if (r.parent_idx>=0) {
      auto &pr=ax.nodes[r.parent_idx].record;
      x-=pr.x;
      y-=pr.y;
      auto owner=next[r.parent_idx];
      auto p=peer(owner);
      if (!p->children) {
        p->children=gtk_fixed_new();
        gtk_button_set_child(GTK_BUTTON(owner),p->children);
      }
      parent=p->children;
    }
    auto i=next.size();
    auto widget=i<peers.size() ? peers[i] : nullptr;
    if (!widget || peer(widget)->id!=r.packed_id || peer(widget)->role!=r.role ||
        bool(GTK_IS_BUTTON(widget))!=bool(r.flags&NB_AX_NODE_FLAG_PRESS) ||
        gtk_widget_get_parent(widget)!=parent) {
      widget=makePeer(this,r);
      gtk_fixed_put(GTK_FIXED(parent),widget,x,y);
    } else gtk_fixed_move(GTK_FIXED(parent),widget,x,y);
    updatePeer(widget,node);
    if (r.role==NB_AX_ROLE_STATUS && r.row_count>0 && !node.label.empty()) {
      unsigned delta=(unsigned(r.row_count)-announced)&0x7fffffff;
      if (!announced || (delta && delta<0x40000000)) {
        announced=r.row_count;
        auto parentIndex=r.parent_idx;
        while (parentIndex>=0 && parentIndex!=modal) parentIndex=ax.nodes[parentIndex].record.parent_idx;
        if (!peers.empty() && parentIndex==modal)
          gtk_accessible_announce(GTK_ACCESSIBLE(shell),node.label.c_str(),GTK_ACCESSIBLE_ANNOUNCEMENT_PRIORITY_MEDIUM);
      }
    }
    if (r.flags&NB_AX_NODE_FLAG_FOCUSED) focus=widget;
    next.push_back(widget);
  }
  for (size_t i=peers.size();i--;) {
    auto widget=peers[i];
    if (i<next.size() && widget==next[i]) continue;
    g_signal_handlers_disconnect_by_data(widget,this);
    gtk_fixed_remove(GTK_FIXED(gtk_widget_get_parent(widget)),widget);
  }
  peers.swap(next);
  if (nativeFocus()) return;
  if (focus) gtk_widget_grab_focus(focus);
  else if (gtk_window_get_focus(shell)!=GTK_WIDGET(area)) gtk_widget_grab_focus(GTK_WIDGET(area));
}

static void updateStatus(GDBusProxy *proxy,GVariant *,const char **,Window *w) {
  auto enabled=[&](const char *name) {
    auto v=g_dbus_proxy_get_cached_property(proxy,name);
    bool result=v && g_variant_is_of_type(v,G_VARIANT_TYPE_BOOLEAN) && g_variant_get_boolean(v);
    if (v) g_variant_unref(v);
    return result;
  };
  bool active=enabled("IsEnabled") || enabled("ScreenReaderEnabled");
  if (w->axActive==active) return;
  w->axActive=active;
  w->app->ledger.frame=true;
  if (!active) {
    w->axExpired=true;
    w->announced=0;
    w->ax={};
    w->syncPeers();
  }
}

// GTK can have a context even without a client. Avoid building an idle tree
// until the desktop enables accessibility, unless GTK_A11Y explicitly requests it.
void Window::watchAccess() {
  if (!g_strcmp0(g_getenv("GTK_A11Y"),"atspi")) {
    axActive=true;
    return;
  }
  g_dbus_proxy_new_for_bus(G_BUS_TYPE_SESSION,G_DBUS_PROXY_FLAGS_NONE,nullptr,"org.a11y.Bus",
    "/org/a11y/bus","org.a11y.Status",nullptr,[](GObject *,GAsyncResult *r,void *data) {
      auto p=g_dbus_proxy_new_for_bus_finish(r,nullptr);
      auto w=static_cast<Window *>(g_object_get_data(G_OBJECT(data),"nb-window"));
      if (p && w) {
        w->status=p;
        g_signal_connect(p,"g-properties-changed",G_CALLBACK(updateStatus),w);
        updateStatus(p,nullptr,nullptr,w);
      } else g_clear_object(&p);
      g_object_unref(data);
    },g_object_ref(shell));
}
} // namespace

int nb_host_window_ax_is_active(int64_t h) { return h && window(h)->axActive; }
int nb_host_window_ax_check_inactivity(int64_t h,uint64_t) {
  if (!h || !window(h)->axExpired) return 0;
  window(h)->axExpired=false;
  return 1;
}

int nb_host_take_ax_action(int64_t h,uint64_t token,uint32_t *meta,uint64_t *id,
                           uint8_t *out,int cap,int *required) {
  if (required) *required=0;
  if (!h || !meta || !id || cap<0) return NB_POLL_ERROR;
  auto app=application(h);
  auto &entries=app->ledger.entries;
  auto it=entries.find(token);
  if (it==entries.end() || it->second.item.channel!=NB_DISPATCH_CHAN_AX_ACTION) return 0;
  auto &p=it->second;
  auto win=app->windows.find(p.item.window_id);
  if (win==app->windows.end() || win->second->ax.revision!=p.words[2]) {
    entries.erase(it);
    return 0;
  }
  int n=p.bytes.size();
  if (required) *required=n;
  if (n>cap) return NB_POLL_BUFFER_TOO_SMALL;
  if (n && out) std::memcpy(out,p.bytes.data(),n);
  std::copy_n(p.words.data(),3,meta);
  *id=p.number;
  entries.erase(it);
  return 1;
}

#ifdef NB_LINUX_TEST
int nb_test_text_extent(int64_t h,uint64_t id) {
  auto w=window(h);
  auto widget=w->peers.at(w->ax.index.at(id));
  auto &t=*peer(widget)->text;
  graphene_rect_t rect{};
  graphene_point_t point{29,3};
  unsigned pos=0;
  return t.extents(1,2,&rect) && rect.origin.x==10 && rect.origin.y==2 && rect.size.width==20 &&
         t.offset(&point,&pos) && pos==1 && !t.select(widget,3,1) && t.select(widget,1,1);
}
#endif
