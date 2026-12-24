#pragma once
// GTK/AT-SPI count Unicode scalar values. The wire, breaks, and line starts
// index UTF-16 units. Keep the map when only selection or layout changes.
struct Readable {
  std::shared_ptr<Units> value;
  std::shared_ptr<AxDocument> doc;
  Words offsets{0};
  float x=0,y=0;
  bool editable=false;
  unsigned caret=0,lo=0,hi=0;

  unsigned size() const { return offsets.size()-1; }
  unsigned at(unsigned unit) const {
    return std::min(size(),unsigned(std::lower_bound(offsets.begin(),offsets.end(),unit)-offsets.begin()));
  }

  GBytes *slice(unsigned a,unsigned b) const {
    b=std::min(b,size());
    if (a>=b || !value) return g_bytes_new("",0);
    auto s=utf8(value->data()+offsets[a],offsets[b]-offsets[a]);
    return g_bytes_new(s.data(),s.size());
  }

  bool boundary(unsigned i,GtkAccessibleTextGranularity granularity) const {
    if (!i || i>=size()) return true;
    unsigned u=offsets[i];
    if (granularity==GTK_ACCESSIBLE_TEXT_GRANULARITY_LINE && doc && !doc->lines.empty())
      return std::binary_search(doc->lines.begin(),doc->lines.end(),int(u));
    if (granularity==GTK_ACCESSIBLE_TEXT_GRANULARITY_CHARACTER) return !doc || (doc->marks[u]&1);
    if (granularity==GTK_ACCESSIBLE_TEXT_GRANULARITY_WORD)
      return doc ? (doc->marks[u]&2) : (*value)[u-1]==' ';
    if (granularity==GTK_ACCESSIBLE_TEXT_GRANULARITY_SENTENCE) {
      auto prev=(*value)[u-1];
      if (prev=='.' || prev=='!' || prev=='?' || prev==0x3002) return true;
    }
    return (*value)[u-1]=='\n';
  }

  bool extents(unsigned start,unsigned end,graphene_rect_t *out) const {
    if (!doc || !out || start>size() || start>end) return false;
    // GTK passes equal offsets for AT-SPI GetCharacterExtents.
    if (end==start && start<size()) ++end;
    int a=offsets[start],z=offsets[std::min(size(),end)];
    bool found=false;
    for (auto &b:doc->boxes) {
      bool caret=a==z;
      if (caret ? b.start!=a : b.end<=a || b.start>=z || b.start==b.end) continue;
      float left=(caret ? b.caret : b.x)-x,top=b.y-y,w=caret ? 1.f : b.w;
      if (!found) *out={{left,top},{w,b.h}};
      else {
        float right=std::max(left+w,out->origin.x+out->size.width);
        float bottom=std::max(top+b.h,out->origin.y+out->size.height);
        out->origin.x=std::min(out->origin.x,left);
        out->origin.y=std::min(out->origin.y,top);
        out->size={right-out->origin.x,bottom-out->origin.y};
      }
      found=true;
    }
    return found;
  }
  bool offset(const graphene_point_t *p,unsigned *out) const {
    if (!doc || !p || !out || doc->boxes.empty()) return false;
    double best=HUGE_VAL;
    for (auto &b:doc->boxes) {
      float py=p->y+y;
      if (p->x+x>=b.x && p->x+x<b.x+b.w && py>=b.y && py<b.y+b.h) {
        *out=at(b.start);
        return true;
      }
      auto d=std::hypot(p->x+x-b.caret,py-std::clamp(py,b.y,b.y+b.h));
      if (d<best) { best=d; *out=at(b.start); }
    }
    return best<HUGE_VAL;
  }
  bool select(GtkWidget *widget,unsigned start,unsigned length) const {
    auto root=gtk_widget_get_root(widget);
    if (!root || !doc || start>size() || length>size()-start) return false;
    auto w=static_cast<Window *>(g_object_get_data(G_OBJECT(root),"nb-window"));
    if (!w || w->syncing) return false;
    auto it=w->ax.index.find(peer(widget)->id);
    if (it==w->ax.index.end() || w->peers[it->second]!=widget ||
        !(w->ax.nodes[it->second].record.flags&NB_AX_NODE_FLAG_ENABLED)) return false;
    char payload[24];
    std::snprintf(payload,sizeof payload,"%07u%07u",offsets[start],offsets[start+length]);
    w->queueAction(widget,9,payload);
    return true;
  }

  void update(GtkWidget *widget,const AxNode &node) {
    auto &r=node.record;
    auto a=GTK_ACCESSIBLE_TEXT(widget);
    x=r.x; y=r.y;
    bool secure=r.flags&NB_AX_NODE_SECURE || (node.doc && node.doc->focus<0);
    editable=!secure && (r.flags&NB_AX_NODE_FLAG_SETTABLE);
    auto next=secure ? nullptr : node.value;
    if (next==value) doc=secure ? nullptr : node.doc;
    else {
      unsigned n=next ? next->size() : 0;
      unsigned m=value ? value->size() : 0;
      unsigned start=0,tail=0;
      while (start<std::min(n,m) && (*next)[start]==(*value)[start]) ++start;
      while (tail<std::min(n,m)-start && (*next)[n-1-tail]==(*value)[m-1-tail]) ++tail;
      if (start<m && ((*value)[start]&0xfc00)==0xdc00 && start) --start;
      if (tail && ((*value)[m-tail]&0xfc00)==0xdc00) --tail;
      if (start+tail<m)
        gtk_accessible_text_update_contents(a,GTK_ACCESSIBLE_TEXT_CONTENT_CHANGE_REMOVE,at(start),at(m-tail));
      doc=secure ? nullptr : node.doc;
      value=next;
      offsets.resize(1);
      for (unsigned i=0;i<n;) {
        auto c=(*value)[i++];
        if ((c&0xfc00)==0xd800 && i<n && ((*value)[i]&0xfc00)==0xdc00) ++i;
        offsets.push_back(i);
      }
      if (start+tail<n)
        gtk_accessible_text_update_contents(a,GTK_ACCESSIBLE_TEXT_CONTENT_CHANGE_INSERT,at(start),at(n-tail));
    }
    unsigned begin=at(r.sel_start),end=at(r.sel_start+r.sel_len);
    unsigned focus=doc ? at(doc->focus) : end;
    if (focus!=caret) { caret=focus; gtk_accessible_text_update_caret_position(a); }
    if (lo!=begin || hi!=end) {
      lo=begin;
      hi=end;
      gtk_accessible_text_update_selection_bound(a);
    }
    gtk_accessible_update_property(GTK_ACCESSIBLE(widget),GTK_ACCESSIBLE_PROPERTY_MULTI_LINE,
      r.role==NB_AX_ROLE_TEXT_AREA,GTK_ACCESSIBLE_PROPERTY_PLACEHOLDER,node.hint.c_str(),-1);
  }
};

struct NbReadable { GtkFixed base; };
using NbReadableClass=GtkFixedClass;
static void textInterface(GtkAccessibleTextInterface *iface) {
#if GTK_CHECK_VERSION(4,16,0)
  iface->get_extents=[](GtkAccessibleText *a,unsigned start,unsigned end,graphene_rect_t *out)->gboolean {
    return peer(GTK_WIDGET(a))->text->extents(start,end,out);
  };
  iface->get_offset=[](GtkAccessibleText *a,const graphene_point_t *p,unsigned *out)->gboolean {
    return peer(GTK_WIDGET(a))->text->offset(p,out);
  };
#endif
#if GTK_CHECK_VERSION(4,22,0)
  iface->set_caret_position=[](GtkAccessibleText *a,unsigned start)->gboolean {
    return peer(GTK_WIDGET(a))->text->select(GTK_WIDGET(a),start,0);
  };
  iface->set_selection=[](GtkAccessibleText *a,gsize i,GtkAccessibleTextRange *r)->gboolean {
    auto &t=*peer(GTK_WIDGET(a))->text;
    return !i && t.select(GTK_WIDGET(a),r ? r->start : t.caret,r ? r->length : 0);
  };
#endif
  // GTK 4.14 calls both attribute methods when Orca requests a run with defaults.
  iface->get_default_attributes=[](GtkAccessibleText *,char ***names,char ***values) {
    if (names) *names=g_new0(char *,1);
    if (values) *values=g_new0(char *,1);
  };
  iface->get_attributes=[](GtkAccessibleText *a,unsigned,gsize *count,GtkAccessibleTextRange **ranges,
                           char ***names,char ***values) -> gboolean {
    auto &text=*peer(GTK_WIDGET(a))->text;
    if (count) *count=1;
    if (ranges) {
      *ranges=g_new(GtkAccessibleTextRange,1);
      **ranges={0,text.size()};
    }
    if (names) *names=g_strsplit("editable",",",-1);
    if (values) *values=g_strsplit(text.editable ? "true" : "false",",",-1);
    return TRUE;
  };
  iface->get_contents=[](GtkAccessibleText *a,unsigned from,unsigned end) {
    return peer(GTK_WIDGET(a))->text->slice(from,end);
  };
  iface->get_contents_at=[](GtkAccessibleText *a,unsigned pos,GtkAccessibleTextGranularity g,
                             unsigned *from,unsigned *end) {
    auto &t=*peer(GTK_WIDGET(a))->text;
    auto i=std::min(pos,t.size()),j=i;
    while (i && !t.boundary(i,g)) --i;
    if (j<t.size()) do { ++j; } while (!t.boundary(j,g));
    if (from) *from=i;
    if (end) *end=j;
    return t.slice(i,j);
  };
  iface->get_caret_position=[](GtkAccessibleText *a) { return peer(GTK_WIDGET(a))->text->caret; };
  iface->get_selection=[](GtkAccessibleText *a,gsize *count,GtkAccessibleTextRange **out) -> gboolean {
    auto &t=*peer(GTK_WIDGET(a))->text;
    if (count) *count=t.hi!=t.lo;
    if (out) {
      *out=t.hi!=t.lo ? g_new(GtkAccessibleTextRange,1) : nullptr;
      if (*out) **out={t.lo,t.hi-t.lo};
    }
    return t.hi!=t.lo;
  };
}
G_DEFINE_TYPE_WITH_CODE(NbReadable,nb_readable,GTK_TYPE_FIXED,
                        G_IMPLEMENT_INTERFACE(GTK_TYPE_ACCESSIBLE_TEXT,textInterface))
static void nb_readable_class_init(NbReadableClass *) {}
static void nb_readable_init(NbReadable *) {}

struct NbRange { GtkFixed base; };
using NbRangeClass=GtkFixedClass;
static void rangeInterface(GtkAccessibleRangeInterface *iface) {
  iface->set_current_value=[](GtkAccessibleRange *a,double value) -> gboolean {
    auto widget=GTK_WIDGET(a);
    auto root=gtk_widget_get_root(widget);
    if (!root || !std::isfinite(value)) return FALSE;
    auto w=static_cast<Window *>(g_object_get_data(G_OBJECT(root),"nb-window"));
    if (!w || w->syncing) return FALSE;
    auto it=w->ax.index.find(peer(widget)->id);
    if (it==w->ax.index.end() || w->peers[it->second]!=widget) return FALSE;
    auto &n=w->ax.nodes[it->second];
    auto &r=n.record;
    if (nb_ax_allows_set_range(r.role,r.flags) && value>=0 && value<=100)
      w->queueAction(widget,NB_AX_ACTION_SET_RANGE,std::to_string(std::lround(value*100)));
    else if (r.role==NB_AX_ROLE_SPIN_BUTTON && r.flags&NB_AX_NODE_FLAG_SETTABLE &&
             value>=n.state.min && value<=n.state.max) {
      char num[G_ASCII_DTOSTR_BUF_SIZE];
      w->queueAction(widget,NB_AX_ACTION_SET_VALUE,g_ascii_dtostr(num,sizeof(num),value));
    } else return FALSE;
    return TRUE;
  };
}
G_DEFINE_TYPE_WITH_CODE(NbRange,nb_range,GTK_TYPE_FIXED,
                        G_IMPLEMENT_INTERFACE(GTK_TYPE_ACCESSIBLE_RANGE,rangeInterface))
static void nb_range_class_init(NbRangeClass *) {}
static void nb_range_init(NbRange *) {}

void readRange(GtkAccessible *a,const AxNode &n) {
  auto &r=n.record;
  bool spin=r.role==NB_AX_ROLE_SPIN_BUTTON;
  gtk_accessible_update_property(a,GTK_ACCESSIBLE_PROPERTY_VALUE_MIN,spin ? n.state.min : 0.,
    GTK_ACCESSIBLE_PROPERTY_VALUE_MAX,spin ? n.state.max : 100.,-1);
  if (!spin && r.row_index<0) gtk_accessible_reset_property(a,GTK_ACCESSIBLE_PROPERTY_VALUE_NOW);
  else gtk_accessible_update_property(a,GTK_ACCESSIBLE_PROPERTY_VALUE_NOW,
                                      spin ? n.state.value : r.row_index/100.,-1);
  std::string text;
  if (n.value) text=utf8(n.value->data(),n.value->size());
  if (text.empty() && (spin || r.row_index>=0)) {
    char num[G_ASCII_DTOSTR_BUF_SIZE];
    text=g_ascii_formatd(num,sizeof(num),"%.15g",spin ? n.state.value : r.row_index/100.);
    if (!spin) text+='%';
  }
  gtk_accessible_update_property(a,GTK_ACCESSIBLE_PROPERTY_VALUE_TEXT,text.c_str(),-1);
}
