#include <mutex>
namespace {
namespace chunks {
#include "../../common/nb_animation.h"
}
using FileBytes = std::vector<uint8_t>;
// GTK's animation iterator still takes a GTimeVal, including on GTK 4.
G_GNUC_BEGIN_IGNORE_DEPRECATIONS
struct Sequence {
#ifdef NB_LINUX_TEST
  int parses=0;
#endif
  std::atomic<unsigned> requested{0};
  std::mutex lock;
  GdkPixbufAnimation *animation=nullptr;
  GdkPixbufAnimationIter *iter=nullptr;
  GTimeVal clock{};
  int side=0,frame=0,w=0,h=0;
  bool indexed=false;
  chunks::Animation index;
  GdkPixbuf *canvas=nullptr,*undo=nullptr;
  unsigned drawn=0;
  ~Sequence() { reset(); }
  void reset() {
    g_clear_object(&canvas);
    g_clear_object(&undo);
    drawn=0;
    g_clear_object(&iter);
    g_clear_object(&animation);
  }
};
G_GNUC_END_IGNORE_DEPRECATIONS
struct Picture {
  std::shared_ptr<Sequence> sequence;
  int64_t kept=0;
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
  // Only of `nb_host_image_shrink`: the pixel limit, and the picture instead of `result.pixels`.
  int64_t most=0;
  GdkPixbuf *made=nullptr;
  bool large=false;

  // The turn in the eXIf chunk of a PNG, which GdkPixbuf leaves out: 0 for none.
  static int turn(const FileBytes &b) {
    if (b.size()<33 || memcmp(b.data(),"\x89PNG",4)) return 0;
    for (size_t at=33;b.size()-at>=12;) {
      size_t n=chunks::be(&b[at]);
      if (n>b.size()-at-12) return 0;
      auto p=&b[at+8];
      if (!memcmp(p-4,"eXIf",4) && n>=8) {
        bool big=*p=='M';
        auto two=[&](size_t i) { return i+2>n ? 0U : big ? p[i]*256U+p[i+1] : p[i+1]*256U+p[i]; };
        if (two(big ? 4 : 6)) return 0;
        size_t dir=two(big ? 6 : 4),count=two(dir);
        for (size_t i=0;i<count && dir+14<=n;++i,dir+=12)
          if (two(dir+2)==0x112) return two(dir+10);
        return 0;
      }
      at+=n+12;
    }
    return 0;
  }

  int parse(Sequence &seq) {
    auto &bytes=*result.file;
    auto b=bytes.data();
    const char *type=bytes.size()<4 ? nullptr :
      !memcmp(b,"\x89PNG",4) ? "png" : b[0]==0xff && b[1]==0xd8 ? "jpeg" :
      !memcmp(b,"GIF8",4) ? "gif" : !memcmp(b,"RIFF",4) ? "webp" :
      bytes.size()>=12 && !memcmp(b+4,"ftyp",4) ? "avif" : nullptr;
    if (!type && !most) return NB_IMAGE_UNSUPPORTED;
    // A BMP, a TIFF or a HEIC too.
    if (most && type && *type=='a') type=nullptr;
    g_autoptr(GError) error=nullptr;
    g_autoptr(GdkPixbufLoader) loader=type ? gdk_pixbuf_loader_new_with_type(type,&error) : gdk_pixbuf_loader_new();
    if (!loader) return NB_IMAGE_UNSUPPORTED;
    g_signal_connect(loader,"size-prepared",G_CALLBACK(+[](GdkPixbufLoader *loader,int w,int h,void *data) {
      auto &job=*static_cast<Decode *>(data);
      job.large=int64_t(w)*h>(job.most ? job.most : 67108864);
      bool bad=w<=0 || h<=0 || (job.large && !job.most);
      if (!bad) {
        job.result.wh[2]=w;
        job.result.wh[3]=h;
      }
      if (bad || job.large) {
        // Some loaders take the whole memory whatever they are told, but none for a size of 0.
        gdk_pixbuf_loader_set_size(loader,!job.most,!job.most);
        return;
      }
      auto scale=[&](int n) {
        int m=std::max(w,h);
        return m<=job.side ? n : std::max(1,int((int64_t(n)*job.side+m/2)/m));
      };
      gdk_pixbuf_loader_set_size(loader,scale(w),scale(h));
    }),this);
    bool ok=gdk_pixbuf_loader_write(loader,b,bytes.size(),&error);
    ok=gdk_pixbuf_loader_close(loader,ok ? &error : nullptr) && ok;
    if (most && large) return NB_IMAGE_TOO_LARGE;
    if (g_error_matches(error,GDK_PIXBUF_ERROR,GDK_PIXBUF_ERROR_UNKNOWN_TYPE)) return NB_IMAGE_UNSUPPORTED;
    if (!ok || !result.wh[2])
      return g_error_matches(error,GDK_PIXBUF_ERROR,GDK_PIXBUF_ERROR_INSUFFICIENT_MEMORY) ?
        NB_IMAGE_OUT_OF_MEMORY : NB_IMAGE_CORRUPT;
    auto anim=gdk_pixbuf_loader_get_animation(loader);
    if (!anim) return NB_IMAGE_CORRUPT;
#ifdef NB_LINUX_TEST
    ++seq.parses;
#endif
    seq.animation=GDK_PIXBUF_ANIMATION(g_object_ref(anim));
    seq.w=result.wh[2];
    seq.h=result.wh[3];
    seq.side=side;
    return NB_IMAGE_READY;
  }

  int compose(Sequence &seq) {
    auto &a=seq.index;
    if (size_t(frame)>=a.frames.size()) return NB_IMAGE_CORRUPT;
    result.wh[2]=a.w;
    result.wh[3]=a.h;
    if (most && int64_t(a.w)*a.h>most) return NB_IMAGE_TOO_LARGE;
    unsigned first=frame;
    while (first && first!=seq.drawn) {
      auto &p=a.frames[first];
      if (p.w==a.w && p.h==a.h && !p.over && p.disposal!=3) break;
      --first;
    }
    if (!seq.canvas || unsigned(frame)+1<seq.drawn || first>seq.drawn) {
      seq.reset();
      seq.canvas=gdk_pixbuf_new(GDK_COLORSPACE_RGB,true,8,a.w,a.h);
      if (!seq.canvas) return NB_IMAGE_OUT_OF_MEMORY;
      gdk_pixbuf_fill(seq.canvas,0);
      seq.drawn=first;
    }
    auto canvas=seq.canvas;
    for (;seq.drawn<=unsigned(frame);++seq.drawn) {
      if (revision!=seq.requested) return NB_IMAGE_CORRUPT;
      auto &p=a.frames[seq.drawn];
      auto part=chunks::patch(*result.file,a,p);
      if (part.empty()) return NB_IMAGE_CORRUPT;
      g_autoptr(GdkPixbufLoader) loader=gdk_pixbuf_loader_new_with_type(a.png ? "png" : "webp",nullptr);
      if (!loader) return NB_IMAGE_UNSUPPORTED;
      g_signal_connect(loader,"size-prepared",G_CALLBACK(+[](GdkPixbufLoader *l,int w,int h,void *data) {
        auto &patch=*static_cast<chunks::Part *>(data);
        if (w!=int(patch.w) || h!=int(patch.h)) {
          g_object_set_data(G_OBJECT(l),"bad-size",l);
          gdk_pixbuf_loader_set_size(l,1,1);
        }
      }),&p);
      bool ok=gdk_pixbuf_loader_write(loader,part.data(),part.size(),nullptr);
      if (!gdk_pixbuf_loader_close(loader,nullptr) || !ok || g_object_get_data(G_OBJECT(loader),"bad-size"))
        return NB_IMAGE_CORRUPT;
      auto decoded=gdk_pixbuf_loader_get_pixbuf(loader);
      if (!decoded || gdk_pixbuf_get_width(decoded)!=int(p.w) || gdk_pixbuf_get_height(decoded)!=int(p.h))
        return NB_IMAGE_CORRUPT;
      if (seq.drawn) {
        auto &prev=a.frames[seq.drawn-1];
        if (prev.disposal==2) {
          g_autoptr(GdkPixbuf) patch=gdk_pixbuf_new_subpixbuf(canvas,prev.x,prev.y,prev.w,prev.h);
          gdk_pixbuf_fill(patch,0);
        } else if (prev.disposal==3 && seq.undo)
          gdk_pixbuf_copy_area(seq.undo,0,0,prev.w,prev.h,canvas,prev.x,prev.y);
      }
      g_clear_object(&seq.undo);
      if (p.disposal==3) {
        g_autoptr(GdkPixbuf) patch=gdk_pixbuf_new_subpixbuf(canvas,p.x,p.y,p.w,p.h);
        seq.undo=gdk_pixbuf_copy(patch);
        if (!seq.undo) { seq.reset(); return NB_IMAGE_OUT_OF_MEMORY; }
      }
      if (p.over) gdk_pixbuf_composite(decoded,canvas,p.x,p.y,p.w,p.h,p.x,p.y,1,1,GDK_INTERP_NEAREST,255);
      else gdk_pixbuf_copy_area(decoded,0,0,p.w,p.h,canvas,p.x,p.y);
    }
    result.kept=gdk_pixbuf_get_byte_length(canvas)+(seq.undo ? gdk_pixbuf_get_byte_length(seq.undo) : 0)
      +a.shared.capacity()+a.frames.capacity()*sizeof(chunks::Part);
    return convert(canvas);
  }

  int load() {
    auto &seq=*result.sequence;
    std::lock_guard<std::mutex> hold(seq.lock);
    if (revision!=seq.requested) return NB_IMAGE_CORRUPT;
    if (!seq.indexed) {
      chunks::Animation index;
      if (chunks::index_frames(*result.file,index)) seq.index=std::move(index);
      else if (!index.png) return NB_IMAGE_CORRUPT; // GdkPixbuf can still decode the default PNG.
      seq.indexed=true;
    }
    if (!seq.index.frames.empty()) return compose(seq);
    if (!seq.animation || side!=seq.side) {
      seq.reset();
      int status=parse(seq);
      if (status!=NB_IMAGE_READY) return status;
    }
    result.wh[2]=seq.w;
    result.wh[3]=seq.h;
    if (!seq.iter || frame<seq.frame) {
      g_clear_object(&seq.iter);
      seq.clock={};
      seq.iter=gdk_pixbuf_animation_get_iter(seq.animation,&seq.clock);
      seq.frame=0;
    }
    auto iter=seq.iter;
    auto &clock=seq.clock;
    for (;seq.frame<frame;++seq.frame) {
      int ms=gdk_pixbuf_animation_iter_get_delay_time(iter);
      if (ms<0) { seq.reset(); return NB_IMAGE_UNSUPPORTED; }
      clock.tv_usec+=std::max(1,ms)*1000L;
      clock.tv_sec+=clock.tv_usec/1000000;
      clock.tv_usec%=1000000;
      gdk_pixbuf_animation_iter_advance(iter,&clock);
    }
    auto raw=gdk_pixbuf_animation_iter_get_pixbuf(iter);
    if (!raw) return NB_IMAGE_CORRUPT;
    if (int n=turn(*result.file)) gdk_pixbuf_set_option(raw,"orientation",std::to_string(n).c_str());
    auto orientation=gdk_pixbuf_get_option(raw,"orientation");
    if (orientation && *orientation>='5' && *orientation<='8') std::swap(result.wh[2],result.wh[3]);
    g_autoptr(GdkPixbuf) upright=gdk_pixbuf_apply_embedded_orientation(raw);
    if (gdk_pixbuf_animation_is_static_image(seq.animation)) seq.reset();
    // GdkPixbuf hides its allocations. Charge compressed patches plus canvas and undo.
    else result.kept=int64_t(seq.w)*seq.h*8+int64_t(result.file->size());
    return convert(upright);
  }

  int convert(GdkPixbuf *upright) {
    if (!upright) return NB_IMAGE_OUT_OF_MEMORY;
    int w=gdk_pixbuf_get_width(upright), h=gdk_pixbuf_get_height(upright), longest=std::max(w,h);
    // Also after a loader that does not heed the size it was given.
    if (longest>side) {
      auto fit=[&](int x) { return std::max(1,int((int64_t(x)*side+longest/2)/longest)); };
      g_autoptr(GdkPixbuf) small=gdk_pixbuf_scale_simple(upright,fit(w),fit(h),GDK_INTERP_BILINEAR);
      return convert(small);
    }
    if (most) {
      made=GDK_PIXBUF(g_object_ref(upright));
      return NB_IMAGE_READY;
    }
    result.wh[0]=w;
    result.wh[1]=h;
    if ( int64_t(w)*h>67108864) return NB_IMAGE_CORRUPT;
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
    image->sequence=std::make_shared<Sequence>();
    image->file=std::make_shared<FileBytes>(data,data+len);
    int id=++application(h)->nextImage;
    application(h)->images.emplace(id,image);
    return id;
  } catch (const std::bad_alloc &) { return 0; }
}

void nb_host_image_decode(int64_t h,int ticket,int frame,int side) {
  auto image=picture(h,ticket);
  if (!image) return;
  image->sequence->requested=++image->revision;
  if (frame<0 || frame>=10000 || side<=0) { image->state=NB_IMAGE_CORRUPT; return; }
  auto work=new (std::nothrow) Decode{image,&application(h)->ledger,image->revision,frame,side,{}};
  if (!work) { image->state=NB_IMAGE_OUT_OF_MEMORY; return; }
  work->result.sequence=image->sequence;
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

extern "C" int64_t nb_win_image_kept(int64_t h,int ticket) {
  auto image=picture(h,ticket);
  return image ? image->kept : 0;
}

int32_t nb_host_image_shrink(const uint8_t *bytes,int32_t len,int32_t side,int32_t quality,int64_t most,
                             uint8_t **out,int32_t *info) {
  g_autoptr(GdkPixbuf) picture=nullptr;
  try {
    Decode job{{},nullptr,0,0,side,{}};
    job.most=std::max<int64_t>(1,most);
    job.result.sequence=std::make_shared<Sequence>();
    job.result.file=std::make_shared<FileBytes>(bytes,bytes+len);
    int code=job.load();
    picture=job.made;
    std::copy_n(job.result.wh+2,2,info+1);
    if (code!=NB_IMAGE_READY) return code;
  } catch (const std::bad_alloc &) { return NB_IMAGE_OUT_OF_MEMORY; }
  if (quality && gdk_pixbuf_get_has_alpha(picture)) {
    auto white=gdk_pixbuf_composite_color_simple(picture,gdk_pixbuf_get_width(picture),
      gdk_pixbuf_get_height(picture),GDK_INTERP_NEAREST,255,8,
      0xffffff,0xffffff);
    g_object_unref(picture);
    picture=white;
  }
  if (!picture) return NB_IMAGE_OUT_OF_MEMORY;
  char *file=nullptr;
  gsize size=0;
  auto number=std::to_string(quality);
  bool ok=quality ? gdk_pixbuf_save_to_buffer(picture,&file,&size,"jpeg",nullptr,"quality",number.c_str(),nullptr)
             : gdk_pixbuf_save_to_buffer(picture,&file,&size,"png",nullptr,nullptr);
  if (!ok || size>INT32_MAX) {
    g_free(file);
    return NB_IMAGE_OUT_OF_MEMORY;
  }
  *out=reinterpret_cast<uint8_t *>(file);
  info[0]=int32_t(size);
  return NB_IMAGE_READY;
}
void nb_host_image_shrink_free(uint8_t *out) { g_free(out); }
#ifdef NB_LINUX_TEST
int nb_test_image_parses(int64_t h,int ticket) {
  auto image=picture(h,ticket);
  std::lock_guard<std::mutex> hold(image->sequence->lock);
  return image->sequence->parses;
}
#endif
