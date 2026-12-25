#pragma once
using Units = std::vector<uint16_t>;
static Units utf16(const char *s,int n=-1) {
  glong count=0;
  std::unique_ptr<gunichar2,decltype(&g_free)> data(g_utf8_to_utf16(s,n,nullptr,&count,nullptr),g_free);
  return data ? Units(data.get(),data.get()+count) : Units{};
}

struct Spill {
  int meta[7];
  Units text;
  Words clauses;
};

static uint32_t selector(const Key &key) {
  bool shift = key.mods&NB_MOD_SHIFT, ctrl = key.mods&NB_MOD_CTRL;
  if (key.mods&NB_MOD_META) return 0;
  switch (key.code) {
    case NB_VK_LEFT: return ctrl ? 20 : shift ? 13 : 1;
    case NB_VK_RIGHT: return ctrl ? 21 : shift ? 14 : 2;
    case NB_VK_UP: return shift ? 15 : 3;
    case NB_VK_DOWN: return shift ? 16 : 4;
    case NB_VK_BACKSPACE: return ctrl ? 17 : 5;
    case NB_VK_FORWARD_DELETE: return ctrl ? 18 : 6;
    case NB_VK_RETURN: case NB_VK_KEYPAD_ENTER: return ctrl ? 0 : 7;
    case NB_VK_TAB: return ctrl ? 0 : shift ? 9 : 8;
    case NB_VK_ESCAPE: return 10;
    case NB_VK_HOME: return shift ? 22 : 11;
    case NB_VK_END: return shift ? 23 : 12;
    default: return 0;
  }
}

struct Ime {
  GtkIMContext *context = nullptr;
  Ledger *ledger;
  uint32_t window, session = 0;
  uint64_t sequence = 0;
  bool enabled = false, focused = false, resetting = false;
  Units text;
  int anchor=0, caret=0, mark=-1, length=0;
  std::map<uint64_t,Spill> spills;
  const Key *current = nullptr;
  std::function<void()> typed;

  void reset() {
    resetting=true;
    gtk_im_context_reset(context);
    resetting=false;
    mark=-1;
    length=0;
  }

  void focus(bool active) {
    if (focused==active) return;
    focused=active;
    if (active) gtk_im_context_focus_in(context);
    else {
      reset();
      gtk_im_context_focus_out(context);
    }
  }

  void detach() {
    if (!context) return;
    focus(false);
    gtk_im_context_set_client_widget(context,nullptr);
    g_clear_object(&context);
  }

  // One host key carries synchronous IM callbacks. Later callbacks get a synthetic key.
  void send(const Key *key, const Words &interp, bool changed) {
    Key synthetic{window,NB_KEY_CODE_SYNTHETIC_IME,0,0,0,0,{}};
    auto &k = key ? *key : synthetic;
    unsigned n = !k.plain ? 0 : k.plain<=65535 ? 1 : 2;
    uint32_t flags = (key ? 0 : 2) | (mark>=0 ? 1 : 0);
    uint64_t seq = changed ? ++sequence : 0;
    Words words{k.code,k.mods | k.phase<<16 | flags<<24,n | uint32_t(!interp.empty())<<16,
                enabled && k.phase!=1 ? session : 0,uint32_t(seq),uint32_t(seq>>32)};
    if (n) words.push_back(k.plain);
    words.insert(words.end(),interp.begin(),interp.end());
    ledger->emit(window,3,std::move(words),k.code==NB_VK_TAB && !k.phase);
    current=nullptr;
  }

  void edit(Units value, int cursor=-1, int start=-1, int count=0, Words clauses={}) {
    if (!enabled || resetting) return;
    if (!value.empty() && typed) typed();
    bool composing = cursor>=0;
    int a = start>=0 ? start : mark>=0 ? mark : anchor;
    int b = start>=0 ? start+count : mark>=0 ? mark+length : caret;
    auto n = uint32_t(value.size());
    if (composing && clauses.empty()) clauses={0,n,0};
    uint32_t kind = composing ? 2 : 0;
    Words data;
    if (n+2*clauses.size()>28000) {
      auto token = ledger->next++;
      spills.emplace(token,Spill{{int(kind),start,count,cursor,0,int(n),int(clauses.size()/3)},value,clauses});
      data={4 | (12<<16),uint32_t(token),uint32_t(token>>32)};
    } else {
      data={kind,unsigned(start),unsigned(count)};
      if (composing) data.insert(data.end(),{unsigned(cursor),0});
      data.push_back(n | uint32_t(clauses.size()/3)<<16);
      auto pos = data.size();
      data.resize(pos+(n+1)/2);
      if (n) std::memcpy(data.data()+pos,value.data(),n*2);
      data.insert(data.end(),clauses.begin(),clauses.end());
      data[0] |= unsigned(data.size())<<18;
    }
    send(current,data,true);
    text.erase(text.begin()+a,text.begin()+b);
    text.insert(text.begin()+a,value.begin(),value.end());
    mark = composing ? a : -1;
    length = composing ? int(n) : 0;
    caret = anchor = a + (composing ? cursor : int(n));
  }

  void preedit(const char *s, int position, PangoAttrList *attrs) {
    if (!*s) {
      if (mark>=0) edit({});
      return;
    }
    int chars = g_utf8_strlen(s,-1);
    auto p = g_utf8_offset_to_pointer(s,std::clamp(position,0,chars));
    Words clauses;
    if (attrs) {
      auto it = pango_attr_list_get_iterator(attrs);
      int bytes = std::strlen(s);
      unsigned at=0;
      do {
        int lo,hi;
        pango_attr_iterator_range(it,&lo,&hi);
        if (lo>=bytes) break;
        auto style = pango_attr_iterator_get(it,PANGO_ATTR_UNDERLINE);
        bool selected = pango_attr_iterator_get(it,PANGO_ATTR_BACKGROUND) ||
                        (style && reinterpret_cast<PangoAttrInt *>(style)->value==PANGO_UNDERLINE_DOUBLE);
        unsigned size = utf16(s+lo,std::min(bytes,hi)-lo).size();
        if (size) clauses.insert(clauses.end(),{at,size,unsigned(selected)});
        at+=size;
      } while (pango_attr_iterator_next(it));
      pango_attr_iterator_destroy(it);
    }
    edit(utf16(s),utf16(s,p-s).size(),-1,0,std::move(clauses));
  }

  void key(const Key &k) {
    if (enabled && focused && k.event) {
      current=&k;
      bool handled = gtk_im_context_filter_keypress(context,k.event.get());
      bool emitted = !current;
      current=nullptr;
      if (emitted || handled) return;
    }
    if (enabled && k.phase!=1) {
      if (auto code=selector(k)) return send(&k,{1 | (8<<16),code},false);
      if (!(k.mods&(NB_MOD_CTRL|NB_MOD_META|NB_MOD_ALT)) && printable(k.symbol)) {
        char bytes[6];
        int len=g_unichar_to_utf8(gdk_keyval_to_unicode(k.symbol),bytes);
        current=&k;
        edit(utf16(bytes,len));
        return;
      }
    }
    send(&k,{},false);
  }

  int offset(int chars) const {
    int i=caret, end=text.size();
    while (chars>0 && i<end) {
      if (text[i]>=0xd800 && text[i]<=0xdbff && i+1<end) ++i;
      ++i;
      --chars;
    }
    while (chars<0 && i>0) {
      --i;
      if (text[i]>=0xdc00 && text[i]<=0xdfff && i>0) --i;
      ++chars;
    }
    return i;
  }

  void attach(GtkWidget *widget,Ledger &l,uint32_t id) {
    ledger=&l;
    window=id;
    context=gtk_im_multicontext_new();
    gtk_im_context_set_client_widget(context,widget);
    g_signal_connect(context,"commit",G_CALLBACK(+[](GtkIMContext *,const char *s,Ime *i) {
      i->edit(utf16(s));
    }),this);
    g_signal_connect(context,"preedit-changed",G_CALLBACK(+[](GtkIMContext *c,Ime *i) {
      char *text=nullptr;
      int pos=0;
      PangoAttrList *attrs=nullptr;
      gtk_im_context_get_preedit_string(c,&text,&attrs,&pos);
      if (text) i->preedit(text,pos,attrs);
      if (attrs) pango_attr_list_unref(attrs);
      g_free(text);
    }),this);
    g_signal_connect(context,"retrieve-surrounding",G_CALLBACK(+[](GtkIMContext *c,Ime *i) -> gboolean {
      if (!i->enabled) return FALSE;
      auto s=utf8(i->text.data(),i->text.size());
      gtk_im_context_set_surrounding_with_selection(c,s.c_str(),s.size(),
          utf8(i->text.data(),i->caret).size(),utf8(i->text.data(),i->anchor).size());
      return TRUE;
    }),this);
    g_signal_connect(context,"delete-surrounding",G_CALLBACK(+[](GtkIMContext *,int off,int count,Ime *i) -> gboolean {
      if (!i->enabled || count<0 || int64_t(off)+count>INT_MAX) return FALSE;
      int a=i->offset(off); int b=i->offset(off+count);
      if (a<b) i->edit({},-1,a,b-a);
      return TRUE;
    }),this);
  }
};
