// Two processes, one drag. scripts/test_linux_promises.sh moves the pointer.
#include "../nb_linux.h"
#include <gtk/gtk.h>
#include <sys/stat.h>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <string>

extern "C" int64_t nb_offer(int64_t,int32_t,uint32_t,const uint16_t *,int32_t,const uint16_t *,int32_t,int64_t);
extern "C" int32_t nb_promise(int64_t,int32_t,int32_t,int64_t,uint8_t *,int64_t *);
extern "C" int64_t nb_win_window_create_standard(int64_t,const uint8_t *,int,int,int);
extern "C" int nb_host_window_set_file_drop(int64_t,int);
extern "C" void nb_host_file_hover(int64_t,int (*)(int64_t,float,float,int64_t,int));
extern "C" uint32_t nb_host_window_id(int64_t);

template<class F> void wait_for(F condition) {
  auto until=g_get_monotonic_time()+15000000;
  while (!condition()) {
    assert(g_get_monotonic_time()<until);
    g_main_context_iteration(nullptr,FALSE);
    g_usleep(1000);
  }
}

static std::string mode;
static int64_t limit=1000,claimed=0;
static int entered=0,left=0,finished=0;
static bool is(const char *names) { return g_strv_contains(g_strsplit(names," ",0),mode.c_str()); }
static bool there(const char *file) { return !access(file,F_OK); }

// The linker sends these calls of the host here. See scripts/test_linux_promises.sh.
extern "C" void __real_gdk_drop_finish(GdkDrop *,GdkDragAction);
extern "C" void __wrap_gdk_drop_finish(GdkDrop *drop,GdkDragAction action) {
  ++finished;
  __real_gdk_drop_finish(drop,action);
}
// GDK stops asking once a drag is cancelled, so the test asks the content of the drag itself.
static GdkContentProvider *content=nullptr;
extern "C" GdkDrag *__real_gdk_drag_begin(GdkSurface *,GdkDevice *,GdkContentProvider *,GdkDragAction,double,double);
extern "C" GdkDrag *__wrap_gdk_drag_begin(GdkSurface *s,GdkDevice *d,GdkContentProvider *c,GdkDragAction a,double x,double y) {
  if (mode=="stuck" && !content) content=GDK_CONTENT_PROVIDER(g_object_ref(c));
  return __real_gdk_drag_begin(s,d,c,a,x,y);
}
static void ask_late() {
  static bool done=false,served=false;
  auto out=g_memory_output_stream_new_resizable();
  gdk_content_provider_write_mime_type_async(content,"text/uri-list",out,G_PRIORITY_DEFAULT,nullptr,
    [](GObject *c,GAsyncResult *r,void *) {
      served=gdk_content_provider_write_mime_type_finish(GDK_CONTENT_PROVIDER(c),r,nullptr);
      done=true;
    },nullptr);
  wait_for([] { return done; });
  assert(!served && !g_memory_output_stream_get_data_size(G_MEMORY_OUTPUT_STREAM(out)));
  g_object_unref(out);
  g_object_unref(content);
}
// A minute is a second where the other side never answers.
extern "C" guint __real_g_timeout_add_seconds(guint,GSourceFunc,gpointer);
extern "C" guint __wrap_g_timeout_add_seconds(guint seconds,GSourceFunc f,gpointer data) {
  return __real_g_timeout_add_seconds(seconds==60 && is("silent stuck ignore") ? 1 : seconds,f,data);
}
// The description comes when the script says so.
extern "C" void __real_g_input_stream_read_all_async(GInputStream *,void *,gsize,int,GCancellable *,GAsyncReadyCallback,gpointer);
extern "C" void __wrap_g_input_stream_read_all_async(GInputStream *s,void *buf,gsize n,int priority,GCancellable *cancel,
                                                     GAsyncReadyCallback done,gpointer data) {
  struct Held { GAsyncReadyCallback done; gpointer data; GObject *source; GAsyncResult *result; };
  if (!is("late lateplain lateclose silent"))
    return __real_g_input_stream_read_all_async(s,buf,n,priority,cancel,done,data);
  __real_g_input_stream_read_all_async(s,buf,n,priority,cancel,[](GObject *source,GAsyncResult *result,gpointer p) {
    auto held=static_cast<Held *>(p);
    held->source=G_OBJECT(g_object_ref(source));
    held->result=G_ASYNC_RESULT(g_object_ref(result));
    g_timeout_add(5,[](gpointer q)->gboolean {
      if (!there("described")) return G_SOURCE_CONTINUE;
      auto h=static_cast<Held *>(q);
      h->done(h->source,h->result,h->data);
      g_object_unref(h->source);
      g_object_unref(h->result);
      delete h;
      puts("DESCRIBED");
      return G_SOURCE_REMOVE;
    },held);
  },new Held{done,data,nullptr,nullptr});
}

static std::string text(int64_t key,int op,int64_t *size) {
  static uint8_t buf[32768];
  int n=nb_promise(key,op,0,0,buf,size);
  assert(n>=0);
  return std::string(reinterpret_cast<char *>(buf),n);
}

static int hover(int64_t,float x,float y,int64_t key,int n) {
  if (n>=0) return 1;
  if (is("plain lateplain")) return 0;
  printf("%d at %.0f %.0f\n",n,x,y);
  assert(n==-3 || (x>0 && y>0));
  if (n==-3) {
    ++left;
    puts("LEFT");
    return 1;
  }
  int64_t size;
  assert(nb_promise(key,1,0,0,nullptr,nullptr)==1);
  auto name=text(key,2,&size),type=text(key,3,&size);
  if (mode=="hostile") {
    assert(name==".._.._evil_x" && type.empty() && size==-1);
  } else {
    assert(name=="报告 1.pdf" && type=="application/pdf" && size==7);
  }
  if (!entered++) puts("ENTERED");
  if (n==-2) {
    puts("DROPPED");
    assert(!claimed && nb_promise(key,4,0,limit,nullptr,nullptr)==1);
    claimed=key;
  }
  return 1;
}

// How many ordinary files came.
static int files(int64_t app) {
  NbDispatchEntry e[64];
  int n=nb_host_peek_dispatch(app,0,e,64),count=0;
  for (int i=0;i<n;++i) if (e[i].channel==NB_DISPATCH_CHAN_HOST_CMD) {
    uint32_t meta[4];
    uint64_t number;
    float xy[2];
    uint8_t bytes[4096];
    int size;
    assert(nb_host_take_host_command(app,e[i].payload_handle,meta,&number,xy,bytes,sizeof bytes,&size)==1);
    assert(meta[0]==NB_HOST_CMD_FILES_DROPPED && !meta[2] && meta[3]==1 && xy[0]>0 && xy[1]>0);
    std::string path(reinterpret_cast<char *>(bytes)+4,size-4);
    assert(path.substr(path.rfind('/'))=="/报告 1.pdf");
    ++count;
  }
  return count;
}

static void linger(int ms) {
  auto until=g_get_monotonic_time()+ms*1000;
  wait_for([&] { return g_get_monotonic_time()>until; });
}

// Another program that takes the drop and does not end it.
static int silent(GtkWindow *top) {
  static GdkDrop *drop=nullptr;
  static int reads=0,values=0;
  static auto read=+[] {
    gdk_drop_read_value_async(drop,GDK_TYPE_FILE_LIST,G_PRIORITY_DEFAULT,nullptr,[](GObject *d,GAsyncResult *r,void *) {
      // A closed pipe is an empty list for GTK on Wayland.
      auto v=gdk_drop_read_value_finish(GDK_DROP(d),r,nullptr);
      if (v && gdk_file_list_get_files(static_cast<GdkFileList *>(g_value_get_boxed(v)))) ++values;
      ++reads;
    },nullptr);
  };
  auto target=gtk_drop_target_async_new(gdk_content_formats_new_for_gtype(GDK_TYPE_FILE_LIST),GDK_ACTION_COPY);
  g_signal_connect(target,"drop",G_CALLBACK(+[](GtkDropTargetAsync *,GdkDrop *d,double,double,void *)->gboolean {
    drop=GDK_DROP(g_object_ref(d));
    if (mode=="stuck") read();
    return TRUE;
  }),nullptr);
  gtk_widget_add_controller(GTK_WIDGET(top),GTK_EVENT_CONTROLLER(target));
  puts("READY");
  wait_for([&] { return drop && there("ended"); });
  if (mode=="stuck") {
    // The offer was cancelled, so its file is gone and nobody may get its name.
    assert(reads==1 && values==1);
    read();
    linger(200);
    assert(values==1);
  }
  puts("REFUSED");
  return 0;
}

static int receive(int64_t app,int64_t window,GtkWindow *top) {
  if (is("stuck ignore")) return silent(top);
  if (mode=="foreign") {
    static bool read=false;
    auto target=gtk_drop_target_new(GDK_TYPE_FILE_LIST,GDK_ACTION_COPY);
    g_signal_connect(target,"drop",G_CALLBACK(+[](GtkDropTarget *,const GValue *v,double,double,void *)->gboolean {
      auto files=gdk_file_list_get_files(static_cast<GdkFileList *>(g_value_get_boxed(v)));
      g_autofree char *bytes=nullptr;
      g_autofree char *name=g_file_get_basename(G_FILE(files->data));
      assert(!files->next && !strcmp(name,"报告 1.pdf"));
      assert(g_file_load_contents(G_FILE(files->data),nullptr,&bytes,nullptr,nullptr,nullptr) && !strcmp(bytes,"dragged"));
      read=true;
      return TRUE;
    }),nullptr);
    gtk_widget_add_controller(GTK_WIDGET(top),GTK_EVENT_CONTROLLER(target));
    puts("READY");
    wait_for([&] { return read; });
    return 0;
  }
  if (mode=="limit") limit=6;
  assert(nb_host_window_set_file_drop(window,1));
  nb_host_file_hover(window,hover);
  puts("READY");
  if (is("plain lateplain")) {
    // No zone wants the promise, so the app gets a path like from any other file.
    wait_for([&] { return files(app)==1; });
    linger(100);
    assert(!files(app) && finished==(mode=="lateplain"));
    return 0;
  }
  if (mode=="silent") {
    wait_for([] { return finished==1; });
    puts("ENDED");
  }
  if (mode=="lateclose") {
    wait_for([] { return there("close"); });
    assert(!finished);
    nb_host_window_destroy(window);
    assert(finished==1);
    puts("ENDED");
  }
  if (is("silent lateclose")) {
    // The description still comes, to nobody.
    wait_for([] { return there("described"); });
    linger(100);
    assert(finished==1 && !claimed && !files(app));
    return 0;
  }
  wait_for([&] { return claimed!=0; });
  puts("CLAIMED");
  if (mode=="abandon") {
    nb_promise(claimed,6,0,0,nullptr,nullptr);
    return 0;
  }
  static uint8_t path[32768];
  int n=0;
  wait_for([&] { return (n=nb_promise(claimed,5,0,0,path,nullptr))!=0; });
  if (mode=="limit") assert(n==-2);
  else if (mode=="refuse") assert(n==-1);
  else {
    assert(n>0 && entered && left==(mode=="ok"));
    std::string file(reinterpret_cast<char *>(path),n);
    auto folder=file.substr(0,file.rfind('/'));
    struct stat st;
    assert(file.substr(folder.size())==(mode=="hostile" ? "/0-.._.._evil_x" : "/0-报告 1.pdf"));
    assert(!lstat(file.c_str(),&st) && S_ISREG(st.st_mode) && (st.st_mode&0777)==0600);
    assert(!stat(folder.c_str(),&st) && (st.st_mode&0777)==0700);
    g_autofree char *bytes=nullptr;
    assert(g_file_get_contents(file.c_str(),&bytes,nullptr,nullptr) && !strcmp(bytes,"dragged"));
    assert(finished==1);
    if (mode=="late") return 0;
    nb_promise(claimed,6,0,0,nullptr,nullptr);
    assert(!there(folder.c_str()));
    return 0;
  }
  nb_promise(claimed,6,0,0,nullptr,nullptr);
  assert(finished==1);
  return 0;
}

static void press(int64_t app) {
  wait_for([&] {
    NbDispatchEntry events[32];
    int n=nb_host_peek_dispatch(app,0,events,32);
    for (int i=0;i<n;++i) {
      uint32_t words[64];
      int len=nb_host_take_event_group(app,events[i].payload_handle,reinterpret_cast<uint8_t *>(words),sizeof words,nullptr);
      nb_host_consume_dispatch_entry(app,events[i].channel,events[i].payload_handle);
      nb_host_ack_barrier(app,events[i].barrier_serial);
      if (len>0 && (words[0]&65535)==1 && !words[5]) return true;
    }
    return false;
  });
}

// A program that lies about the name and the size of its file.
static void hostile(GtkWindow *top,const char *path) {
  const char marker[]="../../evil\nx\0\xff\0-5";
  auto bytes=g_bytes_new_static(marker,sizeof marker-1);
  auto file=g_file_new_for_path(path);
  auto list=gdk_file_list_new_from_array(&file,1);
  GdkContentProvider *both[]={
    gdk_content_provider_new_for_bytes("application/x-nativebit-file-promise",bytes),
    gdk_content_provider_new_typed(GDK_TYPE_FILE_LIST,list)};
  auto seat=gdk_display_get_default_seat(gdk_display_get_default());
  auto drag=gdk_drag_begin(gtk_native_get_surface(GTK_NATIVE(top)),gdk_seat_get_pointer(seat),
                          gdk_content_provider_new_union(both,2),GDK_ACTION_COPY,0,0);
  assert(drag);
  static bool done=false;
  g_signal_connect(drag,"dnd-finished",G_CALLBACK(+[](GdkDrag *,void *) { done=true; }),nullptr);
  puts("DRAG");
  wait_for([&] { return done; });
}

static int send(int64_t app,int64_t window,GtkWindow *top,const char *path) {
  auto name=reinterpret_cast<const uint16_t *>(u"报告 1.pdf");
  auto type=reinterpret_cast<const uint16_t *>(u"application/pdf");
  auto bad=reinterpret_cast<const uint16_t *>(u"a/b");
  auto wid=nb_host_window_id(window);
  assert(!nb_offer(app,2,wid,name,8,type,15,7));
  puts("READY");
  press(app);
  if (mode=="hostile") {
    hostile(top,path);
    return 0;
  }
  assert(!nb_offer(app,2,wid,bad,3,type,15,7));
  auto key=nb_offer(app,2,wid,name,8,type,15,7);
  assert(key && !nb_offer(app,2,wid,name,8,type,15,7));
  puts("DRAG");
  if (mode=="withdraw") {
    // The script makes this file while the pointer is over the other window.
    wait_for([] { return there("withdraw"); });
    assert(!nb_offer(key,0,0,nullptr,0,nullptr,0,-1));
    nb_offer(key,-1,0,nullptr,0,nullptr,0,-1);
    puts("WITHDRAWN");
    press(app);
    key=nb_offer(app,2,wid,name,8,type,15,7);
    assert(key);
    nb_offer(key,-1,0,nullptr,0,nullptr,0,-1);
    return 0;
  }
  int state=0;
  wait_for([&] { return (state=nb_offer(key,0,0,nullptr,0,nullptr,0,-1))!=0; });
  if (is("cancel ignore")) {
    assert(state==-2);
  } else {
    assert(state==1);
    puts("WANTED");
    if (!is("refuse abandon lateclose silent")) {
      auto units=g_utf8_to_utf16(path,-1,nullptr,nullptr,nullptr);
      int n=0;
      while (units[n]) ++n;
      assert(nb_offer(key,1,0,units,n,nullptr,0,-1)>=0);
      g_free(units);
    }
    if (mode=="quit") {
      // The copy is made, and its answer waits for a turn that never comes.
      g_usleep(150000);
      nb_offer(key,-1,0,nullptr,0,nullptr,0,-1);
      return 0;
    }
    if (mode!="refuse") {
      wait_for([&] { return (state=nb_offer(key,0,0,nullptr,0,nullptr,0,-1))!=0 && state!=1; });
      // GDK does not pass on that an X11 target turned the content down after it read it.
      bool x11=!strcmp(g_getenv("GDK_BACKEND"),"x11");
      assert(state==(is("abandon lateclose silent stuck") || (mode=="limit" && !x11) ? -2 : 2));
    }
  }
  if (mode=="late") return 0;
  if (mode=="stuck") ask_late();
  nb_offer(key,-1,0,nullptr,0,nullptr,0,-1);
  if (is("stuck ignore")) {
    puts("ENDED");
    press(app);
    key=nb_offer(app,2,wid,name,8,type,15,7);
    assert(key);
    nb_offer(key,-1,0,nullptr,0,nullptr,0,-1);
  }
  return 0;
}

int main(int argc,char **argv) {
  assert(argc==4);
  setbuf(stdout,nullptr);
  std::string side=argv[1];
  mode=argv[2];
  auto app=nb_host_app_create();
  auto window=nb_win_window_create_standard(app,reinterpret_cast<const uint8_t *>(argv[1]),side.size(),400,300);
  assert(window);
  auto top=GTK_WINDOW(g_list_model_get_item(gtk_window_get_toplevels(),0));
  gtk_window_set_decorated(top,false);
  nb_host_window_show(window);
  wait_for([&] { return gtk_widget_get_mapped(GTK_WIDGET(top)) && gtk_widget_get_width(GTK_WIDGET(top))>0; });
  int code=side=="sender" ? send(app,window,top,argv[3]) : receive(app,window,top);
  // The last answer to the other side leaves through the main loop. In these two modes both
  // sides end at once, without a release of the file.
  if (!is("quit late")) linger(150);
  gdk_display_flush(gdk_display_get_default());
  puts("PASS");
  g_object_unref(top);
  nb_host_app_destroy(app);
  return code;
}
