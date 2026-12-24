#pragma once
using Words = std::vector<uint32_t>;
static uint32_t bits(float value) { return read_wire<uint32_t>(&value); }

struct Payload {
  NbDispatchEntry item{};
  Words words;
  bool consumed = false;
  std::string bytes{};
  uint64_t number=0;
  float x=0,y=0;
};

struct Key {
  uint32_t window, code, mods, phase, symbol, plain;
  std::shared_ptr<GdkEvent> event;
};

struct Ledger {
  uint64_t next = 1, blocked = 0;
  uint32_t sequence = 0;
  std::map<uint64_t,Payload> entries;
  std::map<uint64_t,uint32_t> barriers;
  std::deque<Key> deferred;
  bool frame = false;
  std::atomic_bool services{false};
#ifdef NB_LINUX_TEST
  unsigned iterations = 0;
#endif

  void emit(uint32_t id, int kind, Words data, bool barrier = false) {
    auto now = nb_host_now_ns();
    data.insert(data.begin(), {uint32_t(kind) | (uint32_t(data.size()+4)<<18), id,
                               uint32_t(now), uint32_t(now>>32)});
    auto token = next++;
    if (barrier) barriers[token] = id;
    entries.emplace(token, Payload{{barrier ? token : 0,NB_DISPATCH_CHAN_EVENT_RING,id,token},std::move(data)});
  }

  void signal(uint32_t id, uint32_t type, uint32_t arg = 0, float height = 0, float scale = 0) {
    emit(id,4,{type,arg,bits(height),bits(scale)},type==5 && arg!=0);
  }

  void close(uint32_t id) {
    for (auto it=entries.begin(); it!=entries.end();)
      it = it->second.item.window_id == id ? entries.erase(it) : std::next(it);
    for (auto it=barriers.begin(); it!=barriers.end();)
      it = it->second == id ? barriers.erase(it) : std::next(it);
    deferred.erase(std::remove_if(deferred.begin(),deferred.end(),[id](auto &k) {
      return k.window==id;
    }),deferred.end());
  }

  bool ready() const {
    for (auto &[token,p] : entries) {
      if (blocked && token>=blocked) break;
      if (!p.consumed) return true;
    }
    return frame || services.load();
  }

  // The caller owns the run loop. A negative wait adds no timeout to the GLib context.
  void pump(int ms) {
    bool expired = false;
    GSource *timer = nullptr;
    if (ms > 0 && !ready()) {
      timer = g_timeout_source_new(ms);
      g_source_set_callback(timer,[](void *data) {
        *static_cast<bool *>(data) = true;
        return G_SOURCE_REMOVE;
      },&expired,nullptr);
      g_source_attach(timer,nullptr);
    }
    while (ms && !expired && !ready()) {
      g_main_context_iteration(nullptr,TRUE);
#ifdef NB_LINUX_TEST
      ++iterations;
#endif
    }
    if (timer) {
      g_source_destroy(timer);
      g_source_unref(timer);
    }
    for (int i=0; i<32 && g_main_context_pending(nullptr); ++i)
      g_main_context_iteration(nullptr,FALSE);
    services.store(false);
    frame = false;
  }
};

static uint32_t modifiers(GdkModifierType flags) {
  return (flags & GDK_SHIFT_MASK ? NB_MOD_SHIFT : 0) | (flags & GDK_CONTROL_MASK ? NB_MOD_CTRL : 0) |
         (flags & GDK_ALT_MASK ? NB_MOD_ALT : 0) | (flags & (GDK_META_MASK|GDK_SUPER_MASK) ? NB_MOD_META : 0);
}

static uint32_t virtualKey(guint key) {
  static const uint8_t letters[] = {0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6};
  static const uint8_t digits[] = {29,18,19,20,21,23,22,26,28,25};
  static const uint8_t functions[] = {122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90};
  if (key>='a' && key<='z') return letters[key-'a'];
  if (key>='0' && key<='9') return digits[key-'0'];
  if (key>=GDK_KEY_F1 && key<=GDK_KEY_F20) return functions[key-GDK_KEY_F1];
  if (key>=GDK_KEY_KP_0 && key<=GDK_KEY_KP_9) return 82 + key-GDK_KEY_KP_0 + (key>=GDK_KEY_KP_8);
  switch (key) {
    case GDK_KEY_Left: return NB_VK_LEFT;
    case GDK_KEY_Right: return NB_VK_RIGHT;
    case GDK_KEY_Up: return NB_VK_UP;
    case GDK_KEY_Down: return NB_VK_DOWN;
    case GDK_KEY_BackSpace: return NB_VK_BACKSPACE;
    case GDK_KEY_Delete: return NB_VK_FORWARD_DELETE;
    case GDK_KEY_Return: return NB_VK_RETURN;
    case GDK_KEY_KP_Enter: return NB_VK_KEYPAD_ENTER;
    case GDK_KEY_ISO_Left_Tab: case GDK_KEY_Tab: return NB_VK_TAB;
    case GDK_KEY_Escape: return NB_VK_ESCAPE;
    case GDK_KEY_Home: return NB_VK_HOME;
    case GDK_KEY_End: return NB_VK_END;
    case GDK_KEY_Page_Up: return NB_VK_PAGE_UP;
    case GDK_KEY_Page_Down: return NB_VK_PAGE_DOWN;
    case GDK_KEY_space: return NB_VK_SPACE;
    case '=': return 24;
    case '-': return 27;
    case '[': return 33;
    case ']': return 30;
    case GDK_KEY_backslash: return 42;
    case ';': return 41;
    case GDK_KEY_apostrophe: return 39;
    case ',': return 43;
    case '.': return 47;
    case '/': return 44;
    case GDK_KEY_grave: return 50;
    default: return 0x80000000u | key;
  }
}

static uint32_t printable(guint key) {
  auto c = gdk_keyval_to_unicode(key);
  if (!g_unichar_isprint(c)) return 0;
  if (c < 65536) return c;
  c -= 65536;
  return (0xd800 + (c>>10)) | ((0xdc00 + (c&1023))<<16);
}
