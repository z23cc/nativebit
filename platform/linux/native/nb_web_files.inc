// WebKit waits in decide-destination. Never fall through to ~/Downloads.
// A private directory beside the target keeps the final rename atomic even
// when the app chooses a different filesystem from the system temp folder.
struct File {
  Page *page;
  void *download;
  int id;
  string url,name,folder,path,target;
  bool offered=false,done=false,overwrite=false;
  guint timeout=0;

  File(Page *p,void *d):page(p),download(g_object_ref(d)),id(++p->serial) {}
  ~File() {
    if (timeout) g_source_remove(timeout);
    g_signal_handlers_disconnect_by_data(download,this);
    if (!done) kit().webkit_download_cancel(download);
    g_object_unref(download);
    if (!folder.empty()) {
      unlink(path.c_str());
      unlink((path+".wkdownload").c_str());
      rmdir(folder.c_str());
    }
  }
  void offer() {
    if (timeout) g_source_remove(timeout);
    timeout=0;
    offered=true;
    auto headers=kit().webkit_uri_response_get_http_headers(kit().webkit_download_get_response(download));
    auto text=headers?kit().soup_message_headers_get_one(headers,"Content-Length"):nullptr;
    gint64 size=text?g_ascii_strtoll(text,nullptr,10):-1;
    page->post({14,id,int(size),int(size>>32),url,name});
  }
  void decide(const char *suggestion) {
    auto r=kit().webkit_download_get_response(download);
    url=str(kit().webkit_uri_response_get_uri(r));
    auto status=kit().webkit_uri_response_get_status_code(r);
    if (!remote(url) || status<200 || status>=300) {
      page->files.erase(id);
      return;
    }
    name=str(suggestion);
    if (page->requestedFile==url) {
      page->requestedFile.clear();
      offer();
    } else {
      page->post({13,id,2,0,url});
      timeout=g_timeout_add(10000,[](void *data)->gboolean {
        auto f=static_cast<File*>(data);
        f->timeout=0;
        f->page->files.erase(f->id);
        return G_SOURCE_REMOVE;
      },this);
    }
  }
  bool save(const string &dest,bool replace) {
    struct stat st;
    if (!offered || !target.empty() || dest.empty() || dest.front()!='/' || dest.back()=='/') return false;
    if (lstat(dest.c_str(),&st)==0 ? !replace || !S_ISREG(st.st_mode) : errno!=ENOENT) return false;
    auto dir=dest.substr(0,dest.rfind('/')+1)+".nativebit-XXXXXX";
    if (!mkdtemp(dir.data())) return false;
    folder=dir;
    path=dir+"/data.nbpart";
    target=dest;
    overwrite=replace;
    kit().webkit_download_set_destination(download,path.c_str());
    return true;
  }
  void progress(int status) {
    auto size=kit().webkit_download_get_received_data_length(download);
    auto &q=page->events;
    if (!q.empty() && q.back().kind==15 && q.back().id==id) q.pop_back();
    page->post({15,id,int(size),int(size>>32),{},{},{},status});
  }
  bool publish() {
    if (path.empty()) return false;
    if (overwrite) return rename(path.c_str(),target.c_str())==0;
    if (renameat2(AT_FDCWD,path.c_str(),AT_FDCWD,target.c_str(),RENAME_NOREPLACE)==0) return true;
    return (errno==EINVAL || errno==ENOSYS) && link(path.c_str(),target.c_str())==0;
  }
  void finish(bool success) {
    done=true;
    if (offered) progress(success && publish()?0:5);
    page->files.erase(id);
  }
};

void Page::download(void *d) {
  if (!downloads || ended || files.size()>=4) {
    if (!ended) { nav.error=3; changed(); }
    api.webkit_download_cancel(d);
    return;
  }
  auto f=new File(this,d);
  files[f->id].reset(f);
  g_signal_connect(d,"decide-destination",G_CALLBACK(+[](void *,const char *name,File *file)->int {
    file->decide(name);
    return TRUE;
  }),f);
  g_signal_connect(d,"received-data",G_CALLBACK(+[](void *,guint64,File *file) {
    file->progress(-1);
  }),f);
  g_signal_connect(d,"failed",G_CALLBACK(+[](void *,GError *,File *file) {
    file->finish(false);
  }),f);
  g_signal_connect(d,"finished",G_CALLBACK(+[](void *,File *file) {
    file->finish(true);
  }),f);
}

bool Page::fileCommand(int op,int id,const string &text,bool approved) {
  auto it=files.find(id);
  if (it==files.end()) {
    for (auto &e:events) if (op==13 && e.id==id && e.kind==15 && !e.status) return true;
    return false;
  }
  auto &f=*it->second;
  if (op==12) return f.save(text,approved);
  if (op==11 && !f.offered && approved) f.offer();
  else files.erase(it);
  return false;
}
