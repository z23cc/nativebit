namespace linux_launch {
static std::string application_id() {
  auto id=identifier();
  if (id.empty() || !g_ascii_isalnum(id[0]) ||
      id.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-")!=id.npos) return {};
  return id;
}

extern "C" int nb_indicate(int64_t,uint32_t,int op,int n) {
  auto id=application_id();
  if (id.empty()) return -1;
  g_autoptr(GDBusConnection) session=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  if (!session) return -1;
  GVariantBuilder fields;
  g_variant_builder_init(&fields,G_VARIANT_TYPE_VARDICT);
  if (op==0 || op==3) {
    g_variant_builder_add(&fields,"{sv}","count",g_variant_new_int64(n));
    g_variant_builder_add(&fields,"{sv}","count-visible",g_variant_new_boolean(n>0));
  }
  if (op==1 || op==3) {
    g_variant_builder_add(&fields,"{sv}","progress",g_variant_new_double(std::max(n,0)/100.));
    g_variant_builder_add(&fields,"{sv}","progress-visible",g_variant_new_boolean(op==1 && n>=0));
  }
  if (op==2 || op==3) g_variant_builder_add(&fields,"{sv}","urgent",g_variant_new_boolean(n!=0));
  auto uri="application://"+id+".desktop";
  return g_dbus_connection_emit_signal(session,nullptr,"/org/nativebit/Launcher","com.canonical.Unity.LauncherEntry",
    "Update",g_variant_new("(sa{sv})",uri.c_str(),&fields),nullptr) ? 0 : -1;
}

static std::string command() {
  std::error_code error;
  auto exe=std::filesystem::read_symlink("/proc/self/exe",error).filename().string();
  if (exe.empty() || !std::all_of(exe.begin(),exe.end(),[](char c) {
    return g_ascii_isalnum(c) || c=='_' || c=='-' || c=='.';
  })) return {};
  return exe;
}

extern "C" int nb_tasks(int64_t,const uint8_t *menu,int n) {
  auto id=application_id();
  if (id.empty() || !inbox.active) return 0;
  auto path=std::string(g_get_user_data_dir())+"/applications/"+id+".desktop";
  g_autoptr(GKeyFile) file=g_key_file_new();
  const char group[]="Desktop Entry";
  if (g_file_test(path.c_str(),G_FILE_TEST_IS_SYMLINK) ||
      !g_key_file_load_from_file(file,path.c_str(),G_KEY_FILE_KEEP_COMMENTS,nullptr) ||
      !g_key_file_get_boolean(file,group,"X-NativeBit",nullptr)) return 0;
  auto exe=command();
  g_autofree char *entry=g_key_file_get_string(file,group,"Exec",nullptr);
  g_auto(GStrv) args=nullptr;
  if (entry && g_shell_parse_argv(entry,nullptr,&args,nullptr) && g_path_is_absolute(args[0])) {
    exe="\"";
    for (char c:std::string(args[0])) {
      if (strchr("\\\"`$",c)) exe+='\\';
      exe+=c;
    }
    exe+='"';
  }
  if (exe.empty()) return 0;
  std::vector<TrayRow> rows;
  if (!menu_rows(menu,n,rows)) return 0;
  g_auto(GStrv) groups=g_key_file_get_groups(file,nullptr);
  for (int i=0;groups[i];++i) if (g_str_has_prefix(groups[i],"Desktop Action NB"))
    g_key_file_remove_group(file,groups[i],nullptr);
  std::string actions;
  for (auto &r:rows) {
    if (!r.id || r.kind || r.parent || !(r.flags&1)) continue;
    auto number=std::to_string(r.id);
    auto section="Desktop Action NB"+number;
    actions+="NB"+number+";";
    g_key_file_set_string(file,section.c_str(),"Name",r.title.c_str());
    g_key_file_set_string(file,section.c_str(),"Exec",(exe+" --nb-task "+number).c_str());
  }
  if (actions.empty()) g_key_file_remove_key(file,group,"Actions",nullptr);
  else g_key_file_set_string(file,group,"Actions",actions.c_str());
  return g_key_file_save_to_file(file,path.c_str(),nullptr);
}

extern "C" int nb_recent(const uint16_t *path,int n) {
  auto id=application_id();
  if (id.empty()) return 0;
  gboolean enabled=true;
  if (auto settings=gtk_settings_get_default())
    g_object_get(settings,"gtk-recent-files-enabled",&enabled,nullptr);
  if (n && !enabled) return 0;
  g_autofree char *file=g_build_filename(g_get_user_data_dir(),"recently-used.xbel",nullptr);
  g_autoptr(GFile) target=g_file_new_for_path(file);
  g_autoptr(GBookmarkFile) book=g_bookmark_file_new();
  g_autofree char *old=nullptr,*etag=nullptr;
  gsize size;
  g_autoptr(GError) error=nullptr;
  if (g_file_load_contents(target,nullptr,&old,&size,&etag,&error)) {
    if (!g_bookmark_file_load_from_data(book,old,size,nullptr)) return 0;
  } else if (!g_error_matches(error,G_IO_ERROR,G_IO_ERROR_NOT_FOUND)) return 0;
  if (n) {
    auto name=utf8(path,n);
    g_autofree char *uri=g_filename_to_uri(name.c_str(),nullptr,nullptr);
    if (!uri) return 0;
    g_autofree char *type=g_content_type_guess(name.c_str(),nullptr,0,nullptr);
    g_bookmark_file_set_mime_type(book,uri,type);
    g_autofree char *exe=g_file_read_link("/proc/self/exe",nullptr);
    if (!exe) return 0;
    g_autofree char *quoted=g_shell_quote(exe);
    // %f expands without shell quoting, so quote this entry's document too.
    g_autofree char *doc=g_shell_quote(name.c_str());
    std::string line=std::string(quoted)+" --nb-file "+doc;
    for (size_t i=0;(i=line.find('%',i))!=line.npos;i+=2) line.insert(i,"%");
    g_bookmark_file_add_application(book,uri,id.c_str(),line.c_str());
  } else {
    g_auto(GStrv) uris=g_bookmark_file_get_uris(book,nullptr);
    for (int i=0;uris[i];++i) if (g_bookmark_file_remove_application(book,uris[i],id.c_str(),nullptr)) {
      gsize count=0;
      g_auto(GStrv) remaining=g_bookmark_file_get_applications(book,uris[i],&count,nullptr);
      if (!count) g_bookmark_file_remove_item(book,uris[i],nullptr);
    }
  }
  g_autofree char *data=g_bookmark_file_to_data(book,&size,nullptr);
  return data && g_file_replace_contents(target,data,size,etag,false,G_FILE_CREATE_PRIVATE,nullptr,nullptr,nullptr);
}
}
