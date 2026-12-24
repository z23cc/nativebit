namespace {
constexpr char itemInterface[]="org.kde.StatusNotifierItem";
constexpr char watcher[]="org.kde.StatusNotifierWatcher";
constexpr char menuInterface[]="com.canonical.dbusmenu";
constexpr char trayXml[]=R"xml(<node>
<interface name="org.kde.StatusNotifierItem">
  <property name="Category" type="s" access="read"/>
  <property name="Id" type="s" access="read"/>
  <property name="Title" type="s" access="read"/>
  <property name="Status" type="s" access="read"/>
  <property name="IconPixmap" type="a(iiay)" access="read"/>
  <property name="ToolTip" type="(sa(iiay)ss)" access="read"/>
  <property name="ItemIsMenu" type="b" access="read"/>
  <property name="Menu" type="o" access="read"/>
  <method name="Activate"><arg type="i"/><arg type="i"/></method>
  <method name="SecondaryActivate"><arg type="i"/><arg type="i"/></method>
  <method name="ContextMenu"><arg type="i"/><arg type="i"/></method>
  <signal name="NewTitle"/><signal name="NewIcon"/><signal name="NewToolTip"/>
</interface>
<interface name="com.canonical.dbusmenu">
  <property name="Version" type="u" access="read"/>
  <property name="Status" type="s" access="read"/>
  <property name="TextDirection" type="s" access="read"/>
  <property name="IconThemePath" type="as" access="read"/>
  <method name="GetGroupProperties"><arg type="ai"/><arg type="as"/><arg type="a(ia{sv})" direction="out"/></method>
  <method name="GetProperty"><arg type="i"/><arg type="s"/><arg type="v" direction="out"/></method>
  <method name="EventGroup"><arg type="a(isvu)"/><arg type="ai" direction="out"/></method>
  <method name="AboutToShowGroup"><arg type="ai"/><arg type="ai" direction="out"/><arg type="ai" direction="out"/></method>
  <method name="GetLayout">
    <arg type="i"/><arg type="i"/><arg type="as"/>
    <arg type="u" direction="out"/><arg type="(ia{sv}av)" direction="out"/>
  </method>
  <method name="AboutToShow"><arg type="i"/><arg type="b" direction="out"/></method>
  <method name="Event"><arg type="i"/><arg type="s"/><arg type="v"/><arg type="u"/></method>
  <signal name="LayoutUpdated"><arg type="u"/><arg type="i"/></signal>
</interface></node>)xml";

struct TrayRow {
  unsigned id,parent,kind,flags;
  std::string title;
  bool sub() const { return kind==1 || (kind>=16 && kind<=18); }
};

struct Tray {
  App *app;
  GDBusConnection *bus;
  unsigned registered[2]{},watch=0,revision=0;
  std::string title,tip;
  int side=0;
  std::vector<uint8_t> pixels;
  std::vector<TrayRow> rows;
  struct Event { int kind; double x,y; };
  std::deque<Event> events;

  Tray(App *a,GDBusConnection *b) : app(a),bus(b) {}
  ~Tray() {
    if (watch) g_bus_unwatch_name(watch);
    for (auto id:registered) if (id) g_dbus_connection_unregister_object(bus,id);
    g_dbus_connection_close(bus,nullptr,nullptr,nullptr);
    g_object_unref(bus);
  }

  static GVariant *property(GDBusConnection *,const char *,const char *,const char *iface,const char *name,
                            GError **,void *data) {
    auto t=static_cast<Tray *>(data);
    std::string key=name;
    if (!std::strcmp(iface,menuInterface)) {
      if (key=="Version") return g_variant_new_uint32(3);
      if (key=="IconThemePath") return g_variant_new_strv(nullptr,0);
      return g_variant_new_string(key=="Status" ? "normal" : gtk_widget_get_default_direction()==GTK_TEXT_DIR_RTL ? "rtl" : "ltr");
    }
    if (key=="ItemIsMenu") return g_variant_new_boolean(FALSE);
    if (key=="Menu") return g_variant_new_object_path("/Menu");
    if (key=="IconPixmap") {
      auto bytes=g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE,t->pixels.data(),t->pixels.size(),1);
      auto image=g_variant_new("(ii@ay)",t->side,t->side,bytes);
      return g_variant_new_array(nullptr,&image,1);
    }
    if (key=="ToolTip") return g_variant_new("(sa(iiay)ss)","",nullptr,t->title.c_str(),t->tip.c_str());
    return g_variant_new_string(key=="Category" ? "ApplicationStatus" : key=="Status" ? "Active" :
                                key=="Id" ? "nativebit" : t->title.c_str());
  }

  static GVariant *properties(const TrayRow &r,const char **names=nullptr) {
    GVariantBuilder props;
    g_variant_builder_init(&props,G_VARIANT_TYPE_VARDICT);
    auto add=[&](const char *key,GVariant *value) {
      if (!names || !*names || g_strv_contains(names,key)) g_variant_builder_add(&props,"{sv}",key,value);
      else g_variant_unref(value);
    };
    if (r.kind==2) add("type",g_variant_new_string("separator"));
    else {
      add("label",g_variant_new_string(r.title.c_str()));
      add("enabled",g_variant_new_boolean(r.flags&1));
      if (r.flags&2) {
        add("toggle-type",g_variant_new_string("checkmark"));
        add("toggle-state",g_variant_new_int32(1));
      }
      if (r.sub()) add("children-display",g_variant_new_string("submenu"));
    }
    return g_variant_builder_end(&props);
  }

  GVariant *layout(const TrayRow &row,int depth,const char **names) {
    GVariantBuilder children;
    g_variant_builder_init(&children,G_VARIANT_TYPE("av"));
    if (row.sub() && depth>0) for (auto &child:rows)
      if (&child!=&row && child.parent==row.id) g_variant_builder_add(&children,"v",layout(child,depth-1,names));
    return g_variant_new("(i@a{sv}av)",int(row.id),properties(row,names),&children);
  }

  void push(int kind,double x,double y) {
    if (events.size()<256) events.push_back({kind,x,y});
    app->ledger.frame=true;
  }

  void click(const TrayRow &row) {
    if (row.sub() || row.kind==2 || !(row.flags&1)) return;
    push(3,row.id,0);
    auto role=row.kind ? row.kind : row.flags>>4;
    if (role==1) {
      auto &l=app->ledger;
      auto token=l.next++;
      Payload p{{0,NB_DISPATCH_CHAN_HOST_CMD,0,token},{NB_HOST_CMD_APP_QUIT_REQUESTED,0,0,0}};
      p.number=token;
      l.entries.emplace(token,std::move(p));
    } else if (role==2 || role==21) {
      for (auto &[_,w]:app->windows)
        (role==2 ? gtk_window_minimize : gtk_window_unminimize)(w->shell);
    }
  }

  static void method(GDBusConnection *,const char *,const char *,const char *interface,const char *name,
                     GVariant *args,GDBusMethodInvocation *inv,void *data) {
    auto t=static_cast<Tray *>(data);
    std::string op=name;
    GVariant *answer=nullptr;
    if (!std::strcmp(interface,itemInterface)) {
      int x,y;
      g_variant_get(args,"(ii)",&x,&y);
      t->push(op=="Activate" ? 1 : 2,x,y);
    } else if (op=="AboutToShow") answer=g_variant_new("(b)",FALSE);
    else if (op=="AboutToShowGroup") answer=g_variant_new("(aiai)",nullptr,nullptr);
    else {
      bool props=op=="GetGroupProperties",group=props || op=="EventGroup";
      const char **names=nullptr;
      if (props || op=="GetLayout") g_variant_get_child(args,props ? 1 : 2,"^a&s",&names);
      GVariantBuilder results;
      GVariantIter *items=nullptr;
      if (group) {
        g_variant_get_child(args,0,props ? "ai" : "a(isvu)",&items);
        g_variant_builder_init(&results,G_VARIANT_TYPE(props ? "a(ia{sv})" : "ai"));
      }
      int id=0,depth;
      const char *key=nullptr;
      if (!group) g_variant_get_child(args,0,"i",&id);
      while (!group || (props ? g_variant_iter_next(items,"i",&id) : g_variant_iter_next(items,"(i&svu)",&id,&key,nullptr,nullptr))) {
        auto &rows=t->rows;
        auto row=std::find_if(rows.begin(),rows.end(),[&](auto &r){return r.id==unsigned(id);});
        if (row==rows.end()) {
          if (group && !props) g_variant_builder_add(&results,"i",id);
        } else if (props) g_variant_builder_add(&results,"(i@a{sv})",id,properties(*row,names));
        else if (op=="GetLayout") {
          g_variant_get_child(args,1,"i",&depth);
          answer=g_variant_new("(u@(ia{sv}av))",t->revision,t->layout(*row,depth<0 ? 16 : std::min(depth,16),names));
        } else {
          if (!group) g_variant_get_child(args,1,"&s",&key);
          if (op=="GetProperty") {
            auto dict=properties(*row),value=g_variant_lookup_value(dict,key,nullptr);
            if (value) { answer=g_variant_new("(v)",value); g_variant_unref(value); }
            g_variant_unref(dict);
          } else if (!std::strcmp(key,"clicked")) t->click(*row);
        }
        if (!group) break;
      }
      g_free(names);
      if (group) {
        g_variant_iter_free(items);
        answer=g_variant_new(props ? "(a(ia{sv}))" : "(ai)",&results);
      } else if (!answer && op!="Event")
        return g_dbus_method_invocation_return_dbus_error(inv,"com.canonical.dbusmenu.Error","Unknown menu or property");
    }
    g_dbus_method_invocation_return_value(inv,answer);
  }

  bool start() {
    auto owner=g_dbus_connection_call_sync(bus,"org.freedesktop.DBus","/org/freedesktop/DBus",
      "org.freedesktop.DBus","GetNameOwner",g_variant_new("(s)",watcher),G_VARIANT_TYPE("(s)"),
      G_DBUS_CALL_FLAGS_NONE,1000,nullptr,nullptr);
    if (!owner) return false;
    g_variant_unref(owner);
    static auto xml=g_dbus_node_info_new_for_xml(trayXml,nullptr);
    static const GDBusInterfaceVTable callbacks={method,property,nullptr,{}};
    for (int i=0;i<2;++i) {
      registered[i]=g_dbus_connection_register_object(bus,i ? "/Menu" : "/StatusNotifierItem",
        xml->interfaces[i],&callbacks,this,nullptr,nullptr);
      if (!registered[i]) return false;
    }
    watch=g_bus_watch_name_on_connection(bus,watcher,G_BUS_NAME_WATCHER_FLAGS_NONE,
      [](GDBusConnection *c,const char *,const char *,void *) {
        g_dbus_connection_call(c,watcher,"/StatusNotifierWatcher",watcher,"RegisterStatusNotifierItem",
          g_variant_new("(s)","/StatusNotifierItem"),nullptr,G_DBUS_CALL_FLAGS_NONE,3000,nullptr,nullptr,nullptr);
      },nullptr,nullptr,nullptr);
    return true;
  }
};
} // namespace

static bool menu_rows(const uint8_t *menu,int count,std::vector<TrayRow> &rows) {
  if (!menu || count<24 ||
      read_wire<uint32_t>(menu)!=0x4E424D4E || read_wire<uint32_t>(menu+4)!=1) return 0;
  rows.push_back({0,0,1,1,""});
  for (int i=24;i<count;) {
    auto p=menu+i;
    if (count-i<16 || rows.size()>4096) return 0;
    int bytes=read_wire<uint16_t>(p+12),skip=read_wire<uint16_t>(p+14);
    if (count-i-16<bytes+skip) return 0;
    rows.push_back({read_wire<uint32_t>(p),read_wire<uint32_t>(p+4),p[8],p[9],
                    std::string(reinterpret_cast<const char *>(p+16),bytes)});
    i+=16+bytes+skip;
  }
  if (rows.size()!=1ull+read_wire<uint32_t>(menu+20)) return 0;
  return true;
}

extern "C" {
int64_t nb_tray_put(int64_t h,int64_t old,const uint8_t *bgra,int size,int stride,int,
                     const uint16_t *tip,int n,const uint16_t *title,int len,const uint8_t *menu,int count) {
  if (!h || !bgra || size<1 || size>512 || stride<4*size) return 0;
  std::vector<TrayRow> rows;
  if (!menu_rows(menu,count,rows)) return 0;
  auto tray=reinterpret_cast<Tray *>(old);
  if (!tray) {
    // The watcher tracks the item by its unique sender. Closing this private
    // connection removes the icon without dropping other app bus services.
    CString address(g_dbus_address_get_for_bus_sync(G_BUS_TYPE_SESSION,nullptr,nullptr),g_free);
    if (!address) return 0;
    auto bus=g_dbus_connection_new_for_address_sync(address.get(),
      GDBusConnectionFlags(G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT|G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION),
      nullptr,nullptr,nullptr);
    if (!bus) return 0;
    tray=new Tray(application(h),bus);
    if (!tray->start()) { delete tray; return 0; }
  }
  tray->rows=std::move(rows);
  tray->title=utf8(title,len);
  tray->tip=utf8(tip,n);
  tray->side=size;
  tray->pixels.resize(size*size*4);
  for (int y=0;y<size;++y) for (int x=0;x<size;++x) {
    auto p=bgra+size_t(y)*stride+x*4;
    auto out=tray->pixels.data()+4*(y*size+x);
    out[0]=p[3];
    for (int c=1;c<4;++c) out[c]=p[3] ? std::min(255,(p[3-c]*255+p[3]/2)/p[3]) : 0;
  }
  ++tray->revision;
  if (old) {
    for (auto event:{"NewIcon","NewTitle","NewToolTip"})
      g_dbus_connection_emit_signal(tray->bus,nullptr,"/StatusNotifierItem",itemInterface,event,nullptr,nullptr);
    g_dbus_connection_emit_signal(tray->bus,nullptr,"/Menu",menuInterface,"LayoutUpdated",
                                  g_variant_new("(ui)",tray->revision,0),nullptr);
  }
  return reinterpret_cast<int64_t>(tray);
}
void nb_tray_drop(int64_t h) { delete reinterpret_cast<Tray *>(h); }
int nb_tray_take(int64_t h,double *out) {
  auto t=reinterpret_cast<Tray *>(h);
  if (!t || !out || t->events.empty()) return 0;
  auto e=t->events.front();
  t->events.pop_front();
  out[0]=e.x;
  out[1]=e.y;
  out[2]=out[3]=0;
  return e.kind;
}
int nb_tray_accessory(int64_t) { return 0; }
}
