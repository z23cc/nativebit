#pragma once
#include "nb_visual.h"

// Entries 0..7 are (operation, value, dx, dy), 8..15 are shadow colors.
// In 16: first op, exclusive end, blend mode, pass. 17 holds input bounds,
// 18 the two sample steps and radius, 19..25 the weights.
typedef struct { float p[26][4]; } NbFilter;
typedef struct { NbFilter data; int pad, begin, count, blend, source, saved, stage, step; } NbProgram;

static inline NbProgram nb_program(NbEffects all, uint32_t cmd, const void *box, int source, int w, int h) {
  NbProgram p;
  memset(&p,0,sizeof(p));
  p.source=source; p.data.p[18][2]=(float)w; p.data.p[18][3]=(float)h;
  const NbEffects t=nb_effects_at(all,cmd);
  if (box) memcpy(p.data.p[17],box,16);
  for (uint32_t i=0;i<t.n;++i) {
    NbVisual v=nb_effect(t,i);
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
  if (i==p->count) {flag[2]=(float)p->blend; flag[3]=0; return -1;}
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
static inline NbFxRect nb_fx_rect(const NbProgram *p) {
  const float *q=p->data.p[17], *s=p->data.p[18];
  int k=(int)p->data.p[16][3], step=k>=2 && k<=4?p->step:1;
  float d=(float)p->pad;
  NbFxRect a={(int)fmaxf(0,q[0]-d)/step,(int)fmaxf(0,q[1]-d)/step,
    ((int)fminf(s[2],q[0]+q[2]+d)+step-1)/step,((int)fminf(s[3],q[1]+q[3]+d)+step-1)/step};
  return a;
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
    c=fxColors(FXREAD(p) FXARG); \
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
