#include <fcntl.h>
#include <sys/stat.h>
#include "../../common/nb_panels.h"
namespace {
struct Panel : Service {
  GtkWindow *parent;
  GCancellable *cancel=g_cancellable_new();
  GBytes *pdf=nullptr;

  explicit Panel(const NbPanel *c):Service(c->queue,c->ticket,0),parent(nullptr) {}
  static Panel *start(const NbPanel *c) {
    auto p=new Panel(c);
    auto app=application(c->app);
    if (!app || !app->windows.count(c->window)) { p->finish(-4); return nullptr; }
    auto w=app->windows.at(c->window);
    if (w->panel) { p->finish(-3); return nullptr; }
    for (auto &[_,d]:app->dialogs) if (d->owner==w->id && d->cancel) { p->finish(-3); return nullptr; }
    w->panel=p->cancel;
    p->parent=GTK_WINDOW(g_object_ref(w->shell));
    return p;
  }
  void finish(int code) {
    if (parent) {
      auto w=static_cast<Window *>(g_object_get_data(G_OBJECT(parent),"nb-window"));
      if (w && w->panel==cancel) w->panel=nullptr;
      g_object_unref(parent);
    }
    done(g_cancellable_is_cancelled(cancel) ? -1 : code);
    g_object_unref(cancel);
    g_clear_pointer(&pdf,g_bytes_unref);
    delete this;
  }
  static void printed(GObject *obj,GAsyncResult *result,void *data) {
    auto p=static_cast<Panel *>(data);
    g_autoptr(GError) error=nullptr;
    g_autoptr(GOutputStream) out=gtk_print_dialog_print_finish(GTK_PRINT_DIALOG(obj),result,&error);
    if (!out) return p->finish(g_error_matches(error,GTK_DIALOG_ERROR,GTK_DIALOG_ERROR_DISMISSED) ||
                              g_error_matches(error,GTK_DIALOG_ERROR,GTK_DIALOG_ERROR_CANCELLED) ? -1 : -4);
    g_autoptr(GInputStream) in=g_memory_input_stream_new_from_bytes(p->pdf);
    g_output_stream_splice_async(out,in,G_OUTPUT_STREAM_SPLICE_CLOSE_TARGET,G_PRIORITY_DEFAULT,p->cancel,
      [](GObject *o,GAsyncResult *r,void *p) {
        auto job=static_cast<Panel *>(p);
        auto bytes=g_output_stream_splice_finish(G_OUTPUT_STREAM(o),r,nullptr);
        job->finish(bytes==gssize(g_bytes_get_size(job->pdf)) ? 0 : -6);
      },p);
  }
};
}
extern "C" {
int nb_sound_alert() {
  auto d=gdk_display_get_default();
  if (!d) return 0;
  gdk_display_beep(d);
  return 1;
}
void nb_sample(const NbPanel *c,const uint16_t *) {
  nb_services_hold(c->queue);
  nb_services_done(c->queue,c->ticket,-2);
}
void nb_preview(const NbPanel *c,const uint16_t *s) { nb_sample(c,s); }
void nb_alert(const NbPanel *c,const uint16_t *s) {
  auto p=Panel::start(c);
  if (!p) return;
  auto fields=parts(s,c->length);
  int buttons=fields.size()-5;
  if (buttons<1 || buttons>3) return p->finish(-5);
  int primary=atoi(fields[1].c_str()),cancel=atoi(fields[2].c_str());
  if (primary<0 || cancel<0 || primary>=buttons || cancel>=buttons) return p->finish(-5);
  g_autoptr(GtkAlertDialog) dialog=gtk_alert_dialog_new("%s",fields[3].c_str());
  gtk_alert_dialog_set_detail(dialog,fields[4].c_str());
  const char *labels[4]{};
  for (int i=0;i<buttons;++i) labels[i]=fields[i+5].c_str();
  if (fields[0]=="1" || fields[0]=="2") {
    // GtkAlertDialog has no icon property. Keep severity in the accessible message.
    gtk_alert_dialog_set_message(dialog,((fields[0]=="1" ? "⚠ " : "⛔ ")+fields[3]).c_str());
  }
  gtk_alert_dialog_set_buttons(dialog,labels);
  gtk_alert_dialog_set_cancel_button(dialog,cancel);
  gtk_alert_dialog_set_default_button(dialog,primary);
  gtk_alert_dialog_choose(dialog,p->parent,p->cancel,[](GObject *o,GAsyncResult *r,void *p) {
    static_cast<Panel *>(p)->finish(gtk_alert_dialog_choose_finish(GTK_ALERT_DIALOG(o),r,nullptr));
  },p);
}
void nb_print(const NbPanel *c,const void *bytes) {
  auto p=Panel::start(c);
  if (!p) return;
  if (!bytes || c->length<5 || memcmp(bytes,"%PDF-",5)) return p->finish(-5);
  p->pdf=g_bytes_new(bytes,c->length);
  g_autoptr(GtkPrintDialog) dialog=gtk_print_dialog_new();
  // Prepare first: a portal may accept the PDF stream before the user
  // has responded to its dialog.
  gtk_print_dialog_setup(dialog,p->parent,p->cancel,[](GObject *o,GAsyncResult *r,void *data) {
    auto job=static_cast<Panel *>(data);
    g_autoptr(GError) error=nullptr;
    auto setup=gtk_print_dialog_setup_finish(GTK_PRINT_DIALOG(o),r,&error);
    if (!setup) return job->finish(g_error_matches(error,GTK_DIALOG_ERROR,GTK_DIALOG_ERROR_DISMISSED) ||
        g_error_matches(error,GTK_DIALOG_ERROR,GTK_DIALOG_ERROR_CANCELLED) ||
        g_error_matches(error,G_IO_ERROR,G_IO_ERROR_CANCELLED) ? -1 : -4);
    gtk_print_dialog_print(GTK_PRINT_DIALOG(o),job->parent,setup,job->cancel,Panel::printed,job);
    gtk_print_setup_unref(setup);
  },p);
}

// The email portal opens a draft, never sends a message itself. Files
// cross the sandbox as read-only descriptors, never as host paths.
void nb_share(const NbPanel *c,const uint16_t *s) {
  auto p=Panel::start(c);
  if (!p) return;
  auto f=parts(s,c->length);
  if (f.size()<6 || f.size()>69) return p->finish(-5);
  g_autoptr(GDBusConnection) bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
  if (!bus) return p->finish(-2);
  g_autoptr(GUnixFDList) files=g_unix_fd_list_new();
  g_auto(GVariantBuilder) options;
  g_variant_builder_init(&options,G_VARIANT_TYPE_VARDICT);
  if (f[4]=="f") {
    g_auto(GVariantBuilder) fd;
    g_variant_builder_init(&fd,G_VARIANT_TYPE("ah"));
    for (size_t i=5;i<f.size();++i) {
      if (f[i].empty() || f[i][0]!='/') return p->finish(-5);
      int h=open(f[i].c_str(),O_RDONLY|O_NONBLOCK|O_CLOEXEC);
      if (h<0) return p->finish(-4);
      struct stat st{};
      int index=!fstat(h,&st) && S_ISREG(st.st_mode) ? g_unix_fd_list_append(files,h,nullptr) : -1;
      close(h);
      if (index<0) return p->finish(-4);
      g_variant_builder_add(&fd,"h",index);
    }
    g_variant_builder_add(&options,"{sv}","attachment_fds",g_variant_builder_end(&fd));
  } else if ((f[4]=="u" || f[4]=="t") && f.size()==6)
    g_variant_builder_add(&options,"{sv}","body",g_variant_new_string(f[5].c_str()));
  else return p->finish(-5);
  g_dbus_connection_call_with_unix_fd_list(bus,"org.freedesktop.portal.Desktop",
      "/org/freedesktop/portal/desktop","org.freedesktop.portal.Email","ComposeEmail",
      g_variant_new("(sa{sv})","",&options),G_VARIANT_TYPE("(o)"),G_DBUS_CALL_FLAGS_NONE,3000,
      files,p->cancel,[](GObject *b,GAsyncResult *r,void *p) {
        g_autoptr(GVariant) result=g_dbus_connection_call_with_unix_fd_list_finish(
          G_DBUS_CONNECTION(b),nullptr,r,nullptr);
        static_cast<Panel *>(p)->finish(result ? 0 : -2);
      },p);
}
}
