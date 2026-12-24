uint64_t nb_host_window_ime_edit_seq(int64_t handle) { return window(handle)->ime.sequence; }

void nb_host_window_sync_ime_model(int64_t handle,int active,uint32_t session,uint64_t confirmed,
                                   const uint16_t *s,int n,int start,int len,int mark,int count) {
  auto w=window(handle);
  auto &i=w->ime;
  if (session<i.session || n<0 || (n && !s) || start<0 || start>n || len<0 || len>n-start ||
      mark < -1 || mark>n || count<0 || (mark>=0 && count>n-mark)) return;
  bool next=session!=i.session;
  if (next || (!active && i.enabled)) {
    i.reset();
    i.spills.clear();
    auto &list=w->app->ledger.entries;
    for (auto it=list.begin();it!=list.end();) {
      auto &p=it->second;
      if (p.item.window_id==w->id && p.item.channel==1 && p.words.size()>=10 &&
          (p.words[0]&65535)==3 && p.words[7] && p.words[6]>>16) {
        w->app->ledger.barriers.erase(it->first);
        it=list.erase(it);
      } else ++it;
    }
  }
  i.session=session;
  i.enabled=active && session;
  i.focus(i.enabled && gtk_window_is_active(w->shell));
  if (!next && confirmed<i.sequence) return;
  i.sequence=confirmed;
  i.text.clear();
  if (n) i.text.assign(s,s+n);
  i.anchor=start;
  i.caret=start+len;
  i.mark=mark;
  i.length=count;
}

void nb_host_window_sync_ime_geometry(int64_t handle,uint32_t session,int,float x,float y,float w,float h,int) {
  auto &i=window(handle)->ime;
  if (!i.enabled || session!=i.session || !std::isfinite(x+y+w+h)) return;
  auto coord = [](float v) { return int(std::round(std::clamp(v,-1e7f,1e7f))); };
  GdkRectangle box{coord(x),coord(y),std::max(1,coord(w)),std::max(1,coord(h))};
  gtk_im_context_set_cursor_location(i.context,&box);
}

void nb_host_window_discard_ime(int64_t handle,uint32_t session) {
  auto &i=window(handle)->ime;
  if (!session || session==i.session) i.reset();
}

int nb_host_ime_spill_info(int64_t handle,uint64_t id,int *meta) {
  if (!meta || !handle) return 0;
  for (auto &[_,w] : application(handle)->windows) {
    auto it=w->ime.spills.find(id);
    if (it!=w->ime.spills.end()) {
      std::copy_n(it->second.meta,7,meta);
      return 1;
    }
  }
  return 0;
}

int nb_host_ime_spill_take(int64_t handle,uint64_t id,uint16_t *text,int n,uint32_t *clauses,int count) {
  if (!handle || !text) return 0;
  for (auto &[_,w] : application(handle)->windows) {
    auto it=w->ime.spills.find(id);
    if (it==w->ime.spills.end()) continue;
    auto &s=it->second;
    if (n<s.meta[5] || count<s.meta[6] || (s.meta[6] && !clauses)) return 0;
    std::copy(s.text.begin(),s.text.end(),text);
    if (s.meta[6]) std::copy(s.clauses.begin(),s.clauses.end(),clauses);
    w->ime.spills.erase(it);
    return 1;
  }
  return 0;
}

#ifdef NB_LINUX_TEST
GtkIMContext *nb_test_ime(int64_t h) { return window(h)->ime.context; }
void nb_test_mark(int64_t h,const char *text,int cursor) { window(h)->ime.preedit(text,cursor,nullptr); }
#endif
