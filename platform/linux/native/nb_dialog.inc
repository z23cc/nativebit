namespace {
struct Dialog {
  App *app;
  uint64_t id;
  uint32_t owner,kind;
  bool folder;
  GtkFileDialog *setup;
  GCancellable *cancel=g_cancellable_new();
  uint32_t status=0,count=0;
  std::string packed{};
  ~Dialog() { g_clear_object(&cancel); }

  void add(GFile *file) {
    CString path(g_file_get_path(file),g_free);
    g_object_unref(file);
    if (!path || !g_utf8_validate(path.get(),-1,nullptr) ||
        packed.size()+std::strlen(path.get())+4>clipLimit) {
      status=2;
      return;
    }
    uint32_t n=std::strlen(path.get());
    packed.append(reinterpret_cast<const char *>(&n),4);
    packed+=path.get();
    ++count;
  }

  static void done(GObject *obj,GAsyncResult *result,void *data) {
    auto d=static_cast<Dialog *>(data);
    if (!d->app) return delete d;
    auto dialog=GTK_FILE_DIALOG(obj);
    GError *e=nullptr;
    if (d->kind==2) {
      auto files=(d->folder ? gtk_file_dialog_select_multiple_folders_finish :
                              gtk_file_dialog_open_multiple_finish)(dialog,result,&e);
      if (files) {
        for (unsigned i=0;!d->status && i<g_list_model_get_n_items(files);++i)
          d->add(G_FILE(g_list_model_get_item(files,i)));
        g_object_unref(files);
      }
    } else {
      auto file=(d->kind==3 ? gtk_file_dialog_save_finish : d->folder ?
                 gtk_file_dialog_select_folder_finish : gtk_file_dialog_open_finish)(dialog,result,&e);
      if (file) d->add(file);
    }
    if (g_cancellable_is_cancelled(d->cancel) ||
        g_error_matches(e,GTK_DIALOG_ERROR,GTK_DIALOG_ERROR_DISMISSED) ||
        g_error_matches(e,GTK_DIALOG_ERROR,GTK_DIALOG_ERROR_CANCELLED)) d->status=0;
    else d->status=e || !d->count || d->status ? 2 : 1;
    if (d->status!=1) { d->count=0; d->packed.clear(); }
    g_clear_error(&e);
    completed(d);
  }

  static void completed(Dialog *d) {
    g_clear_object(&d->cancel);
    auto &l=d->app->ledger;
    auto token=l.next++;
    Payload p{{0,NB_DISPATCH_CHAN_HOST_CMD,0,token},{NB_HOST_CMD_DIALOG_COMPLETED,0,d->count,d->status}};
    p.number=d->id;
    l.entries.emplace(token,std::move(p));
  }
};

void App::cancelDialogs(uint32_t window) {
  for (auto &[_,d]:dialogs) {
    if (window && d->owner!=window) continue;
    if (!window) d->app=nullptr;
    if (d->cancel) g_cancellable_cancel(d->cancel);
    else if (!window) delete d;
  }
  if (!window) dialogs.clear();
}

static Dialog *request(int64_t h,uint64_t id) {
  auto app=application(h);
  return app && app->dialogs.count(id) ? app->dialogs.at(id) : nullptr;
}
} // namespace

extern "C" {
uint64_t nb_host_dialog_begin(int64_t h,int64_t win,uint32_t kind,const uint8_t *spec,int n) {
  auto app=application(h);
  auto w=window(win);
  if (!app || !w || w->panel || w->app!=app || kind<1 || kind>3 || !spec || n<16 ||
      read_wire<uint32_t>(spec)!=0x4e424447 || read_wire<uint32_t>(spec+4)!=1) return 0;
  auto flags=read_wire<uint32_t>(spec+8),extensions=read_wire<uint32_t>(spec+12);
  if (flags>1 || extensions>128) return 0;
  for (auto &[_,d]:app->dialogs) if (d->owner==w->id && d->cancel) return 0;
  std::vector<std::string> strings;
  unsigned pos=16;
  for (unsigned i=0;i<4+extensions;++i) {
    if (pos+4>unsigned(n)) return 0;
    auto len=read_wire<uint32_t>(spec+pos);
    pos+=4;
    auto text=reinterpret_cast<const char *>(spec+pos);
    if (len>65536 || pos+len>unsigned(n) || !g_utf8_validate(text,len,nullptr)) return 0;
    strings.emplace_back(text,len);
    pos+=len;
  }
  if (pos!=unsigned(n)) return 0;
  auto dialog=gtk_file_dialog_new();
  if (!strings[0].empty()) gtk_file_dialog_set_title(dialog,strings[0].c_str());
  if (!strings[1].empty()) gtk_file_dialog_set_accept_label(dialog,strings[1].c_str());
  if (!strings[2].empty() && kind==3) gtk_file_dialog_set_initial_name(dialog,strings[2].c_str());
  if (!strings[3].empty()) {
    auto file=g_file_new_for_path(strings[3].c_str());
    gtk_file_dialog_set_initial_folder(dialog,file);
    g_object_unref(file);
  }
  if (extensions) {
    auto filters=g_list_store_new(GTK_TYPE_FILE_FILTER);
    auto filter=gtk_file_filter_new();
    for (unsigned i=4;i<strings.size();++i)
      if (!strings[i].empty()) gtk_file_filter_add_suffix(filter,strings[i].c_str());
    g_list_store_append(filters,filter);
    gtk_file_dialog_set_filters(dialog,G_LIST_MODEL(filters));
    g_object_unref(filter);
    g_object_unref(filters);
  }
  uint64_t id=app->ledger.next++;
  auto d=app->dialogs[id]=new Dialog{app,id,w->id,kind,bool(flags),dialog};
  // GTK 4.14 can destroy a just-created fallback chooser while its initial
  // folder is loading. Resolve same-turn cancellations before creating it.
  g_idle_add([](void *data) {
    auto job=static_cast<Dialog *>(data);
    auto setup=job->setup;
    if (!job->app) delete job;
    else if (g_cancellable_is_cancelled(job->cancel)) Dialog::completed(job);
    else {
      auto start=job->kind==3 ? gtk_file_dialog_save : job->kind==2 ?
        (job->folder ? gtk_file_dialog_select_multiple_folders : gtk_file_dialog_open_multiple) :
        (job->folder ? gtk_file_dialog_select_folder : gtk_file_dialog_open);
      start(setup,job->app->windows.at(job->owner)->shell,job->cancel,Dialog::done,job);
    }
    g_object_unref(setup);
    return G_SOURCE_REMOVE;
  },d);
  return id;
}
int nb_host_dialog_cancel(int64_t h,uint64_t id) {
  auto d=request(h,id);
  if (!d || !d->cancel || g_cancellable_is_cancelled(d->cancel)) return 0;
  g_cancellable_cancel(d->cancel);
  return 1;
}
int nb_host_dialog_read(int64_t h,uint64_t id,uint32_t *status,uint32_t *count,uint8_t *out,int cap,int *needed) {
  auto d=request(h,id);
  if (!d || !status || !count || !needed || cap<0) return -1;
  if (d->cancel) return 0;
  *needed=d->packed.size();
  if (*needed>cap) return NB_POLL_BUFFER_TOO_SMALL;
  if (*needed && out) std::memcpy(out,d->packed.data(),*needed);
  *status=d->status;
  *count=d->count;
  return 1;
}
void nb_host_dialog_release(int64_t h,uint64_t id) {
  auto d=request(h,id);
  if (!d || d->cancel) return;
  d->app->dialogs.erase(id);
  delete d;
}
}
