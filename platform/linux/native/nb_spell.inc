namespace {
struct Dictionaries {
  void *lib=dlopen("libenchant-2.so.2",RTLD_NOW|RTLD_LOCAL);
  template<class T> T sym(const char *name) { return lib ? reinterpret_cast<T>(dlsym(lib,name)) : nullptr; }
  void *(*init)()=sym<decltype(init)>("enchant_broker_init");
  void (*destroy)(void *)=sym<decltype(destroy)>("enchant_broker_free");
  void *(*request)(void *,const char *)=sym<decltype(request)>("enchant_broker_request_dict");
  void (*release)(void *,void *)=sym<decltype(release)>("enchant_broker_free_dict");
  int (*check)(void *,const char *,ssize_t)=sym<decltype(check)>("enchant_dict_check");
  char **(*suggest)(void *,const char *,ssize_t,size_t *)=sym<decltype(suggest)>("enchant_dict_suggest");
  void (*freeList)(void *,char **)=sym<decltype(freeList)>("enchant_dict_free_string_list");
  void (*add)(void *,const char *,ssize_t)=sym<decltype(add)>("enchant_dict_add");
};

struct Spelling {
  int op;
  std::string text,lang;
  Units result;
  std::atomic_bool ready{false};
  std::atomic_int refs{2};

  void run() {
    static Dictionaries e;
    if (!e.init || !e.destroy || !e.request || !e.release || !e.check || !e.suggest || !e.freeList || !e.add) return;
    auto broker=e.init();
    if (!broker) return;
    if (lang.empty()) lang=pango_language_to_string(pango_language_get_default());
    auto dict=e.request(broker,lang.c_str());
    if (dict && op==2) e.add(dict,text.c_str(),-1);
    else if (dict && op==1) {
      size_t count=0;
      auto list=e.suggest(dict,text.c_str(),-1,&count);
      for (size_t i=0;list && i<std::min<size_t>(count,6);++i) {
        auto word=utf16(list[i]);
        if (word.empty() || word.size()+result.size()+1>2048) break;
        if (i) result.push_back('\n');
        result.insert(result.end(),word.begin(),word.end());
      }
      if (list) e.freeList(dict,list);
    } else if (dict) {
      auto p=text.c_str(),start=p;
      int base=0,offset=0;
      std::vector<PangoLogAttr> attrs(g_utf8_strlen(p,-1)+1);
      pango_get_log_attrs(p,-1,-1,pango_language_from_string(lang.c_str()),attrs.data(),attrs.size());
      for (auto &a:attrs) {
        if (a.is_word_end && start<p && e.check(dict,start,p-start)>0) {
          result.push_back(base);
          result.push_back(offset);
          if (result.size()>=2048) break;
        }
        if (a.is_word_start) { start=p; base=offset; }
        if (!*p) break;
        offset+=g_utf8_get_char(p)>0xffff ? 2 : 1;
        p=g_utf8_next_char(p);
      }
    }
    if (dict) e.release(broker,dict);
    e.destroy(broker);
  }
};
}
void nb_spell_drop(int64_t h) {
  auto job=reinterpret_cast<Spelling *>(h);
  if (job && --job->refs==0) delete job;
}
int64_t nb_spell_start(int op,const uint16_t *s,int n,const uint16_t *locale,int m) {
  if (!s || n<=0 || n>32768 || m<0 || m>255 || (m && !locale)) return 0;
  static auto pool=g_thread_pool_new([](void *p,void *) {
    auto job=static_cast<Spelling *>(p);
    job->run();
    job->ready=true;
    nb_spell_drop(reinterpret_cast<int64_t>(job));
  },nullptr,1,false,nullptr);
  if (!pool) return 0;
  auto job=new Spelling{op,utf8(s,n),m ? utf8(locale,m) : "",{}};
  g_thread_pool_push(pool,job,nullptr);
  return reinterpret_cast<int64_t>(job);
}
int nb_spell_poll(int64_t h,void *out) {
  auto job=reinterpret_cast<Spelling *>(h);
  if (!job || !out) return 0;
  if (!job->ready) return -1;
  auto bytes=job->result.size()*2;
  if (bytes) memcpy(out,job->result.data(),bytes);
  return bytes;
}
