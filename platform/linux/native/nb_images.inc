namespace {
using FileBytes = std::vector<uint8_t>;
struct Picture {
  std::shared_ptr<const FileBytes> file;
  FileBytes pixels;
  int wh[4]{}, state=NB_IMAGE_PENDING;
  unsigned revision=0;
};

struct Decode {
  std::weak_ptr<Picture> destination;
  Ledger *ledger;
  unsigned revision;
  int frame,side;
  Picture result;

  int load() {
    auto &bytes=*result.file;
    auto b=bytes.data();
    const char *type=bytes.size()<4 ? nullptr :
      !memcmp(b,"\x89PNG",4) ? "png" : b[0]==0xff && b[1]==0xd8 ? "jpeg" :
      !memcmp(b,"GIF8",4) ? "gif" : !memcmp(b,"RIFF",4) ? "webp" :
      bytes.size()>=12 && !memcmp(b+4,"ftyp",4) ? "avif" : nullptr;
    if (!type) return NB_IMAGE_UNSUPPORTED;
    g_autoptr(GError) error=nullptr;
    g_autoptr(GdkPixbufLoader) loader=gdk_pixbuf_loader_new_with_type(type,&error);
    if (!loader) return NB_IMAGE_UNSUPPORTED;
    g_signal_connect(loader,"size-prepared",G_CALLBACK(+[](GdkPixbufLoader *loader,int w,int h,void *data) {
      auto &job=*static_cast<Decode *>(data);
      if (w<=0 || h<=0 || int64_t(w)*h>67108864) {
        gdk_pixbuf_loader_set_size(loader,1,1);
        return;
      }
      job.result.wh[2]=w;
      job.result.wh[3]=h;
      auto scale=[&](int n) {
        int m=std::max(w,h);
        return m<=job.side ? n : std::max(1,int((int64_t(n)*job.side+m/2)/m));
      };
      gdk_pixbuf_loader_set_size(loader,scale(w),scale(h));
    }),this);
    bool ok=gdk_pixbuf_loader_write(loader,b,bytes.size(),&error);
    if (!gdk_pixbuf_loader_close(loader,ok ? &error : nullptr) || !ok || !result.wh[2])
      return g_error_matches(error,GDK_PIXBUF_ERROR,GDK_PIXBUF_ERROR_INSUFFICIENT_MEMORY) ?
        NB_IMAGE_OUT_OF_MEMORY : NB_IMAGE_CORRUPT;
    auto anim=gdk_pixbuf_loader_get_animation(loader);
    if (!anim) return NB_IMAGE_CORRUPT;
    // The installed GIF loader composites partial frames. Its iterator takes GTimeVal.
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    GTimeVal clock{};
    G_GNUC_END_IGNORE_DEPRECATIONS
    g_autoptr(GdkPixbufAnimationIter) iter=gdk_pixbuf_animation_get_iter(anim,&clock);
    for (int i=0;i<frame;++i) {
      int ms=gdk_pixbuf_animation_iter_get_delay_time(iter);
      if (ms<0) return NB_IMAGE_UNSUPPORTED;
      clock.tv_usec+=std::max(1,ms)*1000L;
      clock.tv_sec+=clock.tv_usec/1000000;
      clock.tv_usec%=1000000;
      gdk_pixbuf_animation_iter_advance(iter,&clock);
    }
    auto raw=gdk_pixbuf_animation_iter_get_pixbuf(iter);
    if (!raw) return NB_IMAGE_CORRUPT;
    auto orientation=gdk_pixbuf_get_option(raw,"orientation");
    if (orientation && *orientation>='5' && *orientation<='8') std::swap(result.wh[2],result.wh[3]);
    g_autoptr(GdkPixbuf) upright=gdk_pixbuf_apply_embedded_orientation(raw);
    if (!upright) return NB_IMAGE_OUT_OF_MEMORY;
    int w=result.wh[0]=gdk_pixbuf_get_width(upright), h=result.wh[1]=gdk_pixbuf_get_height(upright);
    if (std::max(w,h)>side || int64_t(w)*h>67108864) return NB_IMAGE_CORRUPT;
    result.pixels.resize(size_t(w)*h*4);
    auto dst=result.pixels.data();
    int channels=gdk_pixbuf_get_n_channels(upright);
    for (int y=0;y<h;++y) {
      auto p=gdk_pixbuf_read_pixels(upright)+size_t(y)*gdk_pixbuf_get_rowstride(upright);
      for (int x=0;x<w;++x,p+=channels) {
        int a=channels==4 ? p[3] : 255;
        for (int c=2;c>=0;--c) *dst++=(p[c]*a+127)/255;
        *dst++=a;
      }
    }
    return NB_IMAGE_READY;
  }
};

static std::shared_ptr<Picture> picture(int64_t h,int ticket) {
  if (!h) return {};
  auto &items=application(h)->images;
  auto it=items.find(ticket);
  return it==items.end() ? nullptr : it->second;
}
} // namespace

int32_t nb_host_image_open(int64_t h,const uint8_t *data,int len) {
  if (!h || !data || len<=0 || application(h)->nextImage==INT32_MAX) return 0;
  try {
    auto image=std::make_shared<Picture>();
    image->file=std::make_shared<FileBytes>(data,data+len);
    int id=++application(h)->nextImage;
    application(h)->images.emplace(id,image);
    return id;
  } catch (const std::bad_alloc &) { return 0; }
}

void nb_host_image_decode(int64_t h,int ticket,int frame,int side) {
  auto image=picture(h,ticket);
  if (!image) return;
  ++image->revision;
  if (frame<0 || frame>=10000 || side<=0) { image->state=NB_IMAGE_CORRUPT; return; }
  auto work=new (std::nothrow) Decode{image,&application(h)->ledger,image->revision,frame,side,{}};
  if (!work) { image->state=NB_IMAGE_OUT_OF_MEMORY; return; }
  work->result.file=image->file;
  work->result.revision=image->revision;
  image->state=NB_IMAGE_PENDING;
  auto task=g_task_new(nullptr,nullptr,[](GObject *,GAsyncResult *,void *data) {
    std::unique_ptr<Decode> job(static_cast<Decode *>(data));
    // Only the UI thread holds a strong ticket. A closed app or newer decode wins.
    if (auto owner=job->destination.lock(); owner && owner->revision==job->revision) {
      *owner=std::move(job->result);
      job->ledger->frame=true;
    }
  },work);
  g_task_set_task_data(task,work,nullptr);
  g_task_run_in_thread(task,[](GTask *task,gpointer,gpointer data,GCancellable *) {
    auto job=static_cast<Decode *>(data);
    try { job->result.state=job->destination.expired() ? NB_IMAGE_CORRUPT : job->load(); }
    catch (const std::bad_alloc &) { job->result.state=NB_IMAGE_OUT_OF_MEMORY; }
    g_task_return_boolean(task,true);
  });
  g_object_unref(task);
}

int32_t nb_host_image_poll(int64_t h,int ticket,int *wh) {
  auto image=picture(h,ticket);
  if (!image) return NB_IMAGE_CORRUPT;
  if (image->state==NB_IMAGE_READY && wh) std::copy_n(image->wh,4,wh);
  return image->state;
}
int32_t nb_host_image_read(int64_t h,int ticket,uint8_t *out,int len) {
  auto image=picture(h,ticket);
  if (!out || !image || image->state!=NB_IMAGE_READY || image->pixels.size()!=size_t(len)) return 0;
  std::memcpy(out,image->pixels.data(),len);
  return 1;
}
int32_t nb_host_image_place(int64_t h,int ticket,uint32_t id,uint32_t gen) {
  auto image=picture(h,ticket);
  auto s=surface(h,id,gen);
  return s && image && image->state==NB_IMAGE_READY && s->w==image->wh[0] && s->h==image->wh[1] &&
    upload(s,image->pixels.data(),image->pixels.size(),0,s->w*4,{0,0,s->w,s->h},false);
}
void nb_host_image_close(int64_t h,int ticket) { if (h) application(h)->images.erase(ticket); }
int32_t nb_host_image_open_count(int64_t h) { return h ? application(h)->images.size() : 0; }

// No animation canvas survives a decode. The shared cache accounts for file and output.
extern "C" int64_t nb_win_image_kept(int64_t,int) { return 0; }
