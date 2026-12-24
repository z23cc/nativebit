#pragma once
#include "nb_visual.h"

// Entries 0..7 are (operation, value, dx, dy), 8..15 are shadow colors.
// In 16: first op, exclusive end, blend mode, pass. 17 holds input bounds,
// 18 the two sample steps and radius, 19..25 the weights.
typedef struct { float p[29][4]; } NbFilter;
typedef struct { NbFilter data; NbEffects path; NbPicturePass picture; int pad, begin, count, blend, source, saved, stage, step; } NbProgram;

static inline NbProgram nb_program(NbEffects all, uint32_t cmd, const void *box, int source, int w, int h) {
  NbProgram p;
  memset(&p,0,sizeof(p));
  p.source=source; p.data.p[18][2]=(float)w; p.data.p[18][3]=(float)h;
  const NbEffects t=nb_effects_at(all,cmd);
  if (box) memcpy(p.data.p[17],box,16);
  for (uint32_t i=0;i<t.n;++i) {
    NbVisual v=nb_effect(t,i);
    if (v.op==4) {if (!p.path.n) p.path.data=t.data+i*sizeof(v); ++p.path.n;}
    if (v.op==7 && box && nb_picture(t,i,&p.picture)) {
      memcpy(p.picture.data+64,box,16);
      p.picture.data[68]=(float)w; p.picture.data[69]=(float)h;
    }
    if (v.op==5) {
      float h3[9];
      if (nb_plane(t,i,h3)) {
        for (int j=0;j<3;j++) memcpy(p.data.p[j+26],h3+3*j,12);
        p.data.p[28][3]=1;
      }
    }
    if (v.op!=3) continue;
    float *q=p.data.p[p.count];
    q[0]=(float)v.start; q[1]=v.sigma; q[2]=v.x; q[3]=v.y;
    for (int j=0;j<4;++j) p.data.p[p.count+8][j]=((v.color>>(8*j))&255)/255.f;
    if (v.start>=9) p.pad+=(int)ceilf(3*v.sigma+fmaxf(fabsf(v.x),fabsf(v.y)))+16;
    p.blend=(int)v.end; ++p.count;
  }
  return p;
}

// Issue a single shader pass for a color sequence. A blur needs the same
// Gaussian on each axis. Preserve the source until its shadow is under it.
static inline int nb_pass(NbProgram *p, int *read, int *other) {
  int i=p->begin;
  float *flag=p->data.p[16], *step=p->data.p[18];
  *read=p->source; *other=-1;
  while (i<p->count && p->data.p[i][0]<9) ++i;
  flag[0]=(float)p->begin; flag[1]=(float)i; flag[2]=0;
  if (i==p->count) {if (p->path.n) {step[0]=-1; p->pad=0;} flag[2]=(float)p->blend; flag[3]=0; return -1;}
  float sigma=p->data.p[i][1];
  if (!p->stage && i!=p->begin) {
    flag[3]=1; p->begin=i;
  } else if (!p->stage) {
    p->saved=*read; p->step=1;
    while (p->step<16 && sigma>4*p->step) p->step*=2;
    NbBackdropBlur b; NbBlurPass pass;
    b.step=(uint32_t)p->step; b.sigma=sigma;
    if (sigma>0) nb_blur_weights(&b,&pass);
    else {memset(&pass,0,sizeof(pass));pass.weights[0]=1;}
    memcpy(p->data.p[19],pass.weights,sizeof(pass.weights));
    step[0]=(float)p->step; step[1]=(float)pass.radius;
    flag[3]=2; p->stage=3;
  } else {
    flag[3]=(float)p->stage;
    if (++p->stage==6) {
      *other=p->saved; p->begin=i+1; p->stage=0;
    }
  }
  int dst=2;
  while (dst==*read || dst==p->saved) ++dst;
  p->source=dst;
  return dst;
}
typedef struct { int x,y,r,b; } NbFxRect;
static inline NbFxRect nb_local_rect(const NbProgram *p) {
  const float *q=p->data.p[17], *s=p->data.p[18];
  int k=(int)p->data.p[16][3], step=k>=2 && k<=4?p->step:1;
  float d=(float)p->pad;
  NbFxRect a={(int)fmaxf(0,q[0]-d)/step,(int)fmaxf(0,q[1]-d)/step,
    ((int)fminf(s[2],q[0]+q[2]+d)+step-1)/step,((int)fminf(s[3],q[1]+q[3]+d)+step-1)/step};
  return a;
}
static inline NbFxRect nb_fx_rect(const NbProgram *p) {
  if (p->data.p[16][3] || !p->data.p[28][3]) return nb_local_rect(p);
  NbFxRect all={0,0,(int)p->data.p[18][2],(int)p->data.p[18][3]};
  return all;
}
// Supersample vertically, split edge pixels horizontally, then integrate
// the accumulated span differences once per scanline. The final pass
// reads alpha so the same allocation works on sRGB targets and GLES.
typedef struct {float x; int dir;} NbCross;
static int nb_compare_cross(const void *a,const void *b) {
  float d=((const NbCross*)a)->x-((const NbCross*)b)->x;
  return (d>0)-(d<0);
}
static inline int nb_mask_row_bytes(NbFxRect r) {return ((r.r-r.x)*4+255)&~255;}
static inline void nb_raster_path(NbProgram *p,NbFxRect r,uint8_t *out) {
  NbVisual v[512];
  int successor[512],active[512];
  NbCross cuts[512];
  float delta[8192 + 1 + 2]; // A fractional origin may round the far edge up. Keep two span sentinels.
  const float *q=p->data.p[17];
  const int n=(int)p->path.n,w=r.r-r.x;
  for(int i=0;i<n;++i) {
    v[i]=nb_effect(p->path,i);
    v[i].x=v[i].x*q[2]+q[0]-r.x;
    v[i].y=v[i].y*q[3]+q[1];
  }
  for(int i=0,a=0;i<n;++i) {
    if(v[i].start) a=i;
    successor[i]=i+1==n||v[i+1].start?a:i+1;
  }
  for(int y=r.y;y<r.b;++y,out+=nb_mask_row_bytes(r)) {
    uint8_t edges[513]={0};
    memset(delta,0,(w+2)*sizeof(float));
    int count=0;
    for(int i=0;i<n;++i) {
      float a=v[i].y,b=v[successor[i]].y;
      if ((a>y||b>y) && (a<y+1||b<y+1)) active[count++]=i;
    }
    for(int row=0;row<8;++row) {
      float t=y+(row+.5f)/8;
      int m=0;
      for(int id=0;id<count;++id) {
        int i=active[id],j=successor[i];
        if((v[i].y>t)==(v[j].y>t)) continue;
        cuts[m].x=v[i].x+(v[j].x-v[i].x)*((t-v[i].y)/(v[j].y-v[i].y));
        cuts[m++].dir=v[i].y>t?1:-1;
      }
      if(m>2) qsort(cuts,m,sizeof(NbCross),nb_compare_cross);
      else if(m==2&&cuts[0].x>cuts[1].x) {NbCross c=cuts[0];cuts[0]=cuts[1];cuts[1]=c;}
      for(int i=0,inside=0;i<m;++i) {
        int next=v[0].end?!inside:inside+cuts[i].dir;
        if((inside==0)!=(next==0)) {
          float x=fminf((float)w,fmaxf(0,cuts[i].x)), d=next?1.f:-1.f;
          int k=(int)x;
          edges[k/16]=edges[(k+1)/16]=1;
          delta[k]+=d*(1-(x-k)); delta[k+1]+=d*(x-k);
        }
        inside=next;
      }
    }
    float sum=0;
    // A span with no crossings is a constant run, usually most of the row.
    for(int x=0;x<w;++x) {
      if (!(x%16) && !edges[x/16] && w-x>=16) {
        memset(out+4*x,(int)(sum*(255.f/8)+.5f),64);
        x+=15; continue;
      }
      sum+=delta[x];
      uint8_t value=(uint8_t)(sum*(255.f/8)+.5f);
      memset(out+4*x,value,4);
    }
  }
}

// Filter shader. All samples are premultiplied encoded sRGB. The native
// sRGB samplers decode to linear, so convert on input and output only.
#define NB_FILTER_SHADER NB_SHADER_TEXT(\
float fxEncode(float v) {return v>0.0031308?1.055*pow(v,1.0/2.4)-0.055:v*12.92;} \
float4 fxSrgb(float4 c) {float3 x=clamp(c.rgb/max(c.a,0.000001),0.0,1.0); return float4(fxEncode(x.r),fxEncode(x.g),fxEncode(x.b),1.0)*c.a;} \
float fxChannel(float b,float s,int k) { \
  float h=2.0*b*s, l=b+s-b*s, r=2.0*l-1.0; \
  float value=k==10?abs(b-s):b+s-h; \
  if (k==1) value=b*s; \
  if (k==2) value=l; \
  if (k==3) value=b<=0.5?h:r; \
  if (k==4) value=min(b,s); \
  if (k==5) value=max(b,s); \
  if (k==6) value=b<=0.0?0.0:s>=1.0?1.0:min(1.0,b/(1.0-s)); \
  if (k==7) value=b>=1.0?1.0:s<=0.0?0.0:1.0-min(1.0,(1.0-b)/s); \
  if (k==8) value=s<=0.5?h:r; \
  if (k==9) value=b+(2.0*s-1.0)*(s<=0.5?b*(1.0-b):(b<=0.25?((16.0*b-12.0)*b+4.0)*b:sqrt(b))-b); \
  return value; \
} \
float fxSat(float3 x) {return max(x.r,max(x.g,x.b))-min(x.r,min(x.g,x.b));} \
float3 fxBlend(float3 b,float3 s,int k) { \
  float3 c=k==12||k==14?s:b, weights=float3(0.3,0.59,0.11); \
  if (k<=13) c*=fxSat(k==12?b:s)/max(0.000001,fxSat(c)); \
  float y=dot(weights,k==15?s:b); \
  c+=y-dot(weights,c); \
  float lo=min(c.r,min(c.g,c.b)), hi=max(c.r,max(c.g,c.b)); \
  if (lo<0.0) c=y+(c-y)*y/(y-lo); \
  if (hi>1.0) c=y+(c-y)*(1.0-y)/(hi-y); \
  if (k<12) c=float3(fxChannel(b.r,s.r,k),fxChannel(b.g,s.g,k),fxChannel(b.b,s.b,k)); \
  return c; \
} \
float4 fxColors(float4 c FXPARAM) { \
  float3 x=c.rgb/max(c.a,0.000001); \
  for (int i=int(fx[16].x);i<int(fx[16].y);++i) { \
    int k=int(fx[i].x); float t=fx[i].y,y=dot(x,float3(0.213,0.715,0.072)); \
    if (k==1) c.a*=t; \
    if (k==2) x*=t; \
    if (k==3) x=(x-0.5)*t+0.5; \
    if (k==4) x=y+(x-y)*t; \
    if (k==5) x=x*(1.0-t)+dot(x,float3(0.2126,0.7152,0.0722))*t; \
    if (k==6) x=y+cos(t*0.01745329252)*(x-y)+sin(t*0.01745329252)*float3(x.b-y,dot(x,float3(0.143,0.140,-0.283)),y-x.r); \
    if (k==7) x=x*(1.0-t)+(1.0-x)*t; \
    if (k==8) x=x*(1.0-t)+t*float3(dot(x,float3(0.393,0.769,0.189)),dot(x,float3(0.349,0.686,0.168)),dot(x,float3(0.272,0.534,0.131))); \
    x=clamp(x,0.0,1.0); \
  } \
  return float4(x*c.a,c.a); \
} \
float4 fxPass(float2 pos,float coverage FXPARAM FXTEX) { \
  int stage=int(fx[16].w),modeId=int(fx[16].z); \
  float stride=fx[18].x; \
  float2 p=floor(pos); \
  float4 c=float4(0.0,0.0,0.0,0.0); \
  if (stage<=1) { \
    if (stage==0 && fx[28].w!=0.0) { \
      float2 q=pos; \
      if (fx[28].w<0.0) q.y=fx[18].w-q.y; \
      float3 a=fx[26].xyz-q.x*fx[28].xyz,b=fx[27].xyz-q.y*fx[28].xyz; \
      float3 h=cross(a,b); \
      if (abs(h.z)>0.0000001) { \
        float2 uv=h.xy/h.z; \
        if (min(uv.x,uv.y)>=0.0 && max(uv.x,uv.y)<1.0) { \
          q=fx[17].xy+uv*fx[17].zw; \
          if (fx[28].w<0.0) q.y=fx[18].w-q.y; \
          if (stride<0.0) coverage*=FXPATH(floor(q)); \
          q-=0.5; \
          for (int j=0;j<4;++j) { \
            float2 at=floor(q)+float2(float(j&1),float(j>>1)),wt=1.0-abs(q-at); \
            if (min(at.x,at.y)>=0.0 && at.x<fx[18].z && at.y<fx[18].w) c+=FXREAD(at)*wt.x*wt.y; \
          } \
        } \
      } \
    } else c=FXREAD(p); \
    c=fxColors(c FXARG); \
    if (stage==0 && coverage>=0.0) c*=coverage; \
    if (modeId>0) { \
      float4 b=FXOTHER(p); \
      if (b.a>0.0 && c.a>0.0) c.rgb=c.rgb*(1.0-b.a)+fxBlend(b.rgb/b.a,c.rgb/c.a,modeId)*(b.a*c.a); \
      if (coverage>=0.0) c+=b*(1.0-c.a); \
    } \
  } else if (stage==2) { \
    for (int y=0;y<int(stride);++y) for (int x=0;x<int(stride);++x) { \
      float2 uv=p*stride+float2(float(x),float(y)); \
      if (uv.x<fx[18].z && uv.y<fx[18].w) c+=FXREAD(uv); \
    } \
    c/=stride*stride; \
  } else if (stage<5) { \
    int r=int(fx[18].y); \
    for (int x=-r;x<=r;++x) { \
      float2 uv=p+(stage==3?float2(float(x),0.0):float2(0.0,float(x))); \
      int i=abs(x); \
      if (min(uv.x,uv.y)>=0.0 && uv.x*stride<fx[18].z && uv.y*stride<fx[18].w) c+=FXREAD(uv)*fx[19+(i>>2)][i&3]; \
    } \
  } else { \
    int i=int(fx[16].y); \
    float2 q=(pos-fx[i].zw)/stride-0.5; \
    for(int j=0;j<4;++j) { \
      float2 uv=floor(q)+float2(float(j&1),float(j>>1)),f=1.0-abs(q-uv); \
      if (min(uv.x,uv.y)>=0.0 && uv.x*stride<fx[18].z && uv.y*stride<fx[18].w) c+=FXREAD(uv)*f.x*f.y; \
    } \
    if (fx[i].x==10.0) { \
      float4 top=FXOTHER(p), tint=fx[i+8]; \
      c=top+float4(tint.rgb,1.0)*(tint.a*c.a*(1.0-top.a)); \
    } \
  } \
  return c; \
} \
)
