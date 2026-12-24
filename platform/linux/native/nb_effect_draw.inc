extern "C" {
uint32_t nb_host_effect_open(int64_t app,const uint8_t *src,int n) {
  auto d=device(app);
  if (!d || !src || n<=0 || !d->current() || !eglGetCurrentContext()) return 0;
  auto &e=d->effects;
  if (!e.compiler) e.compiler=g_thread_pool_new(Effects::compile,nullptr,1,true,nullptr);
  if (!e.compiler || e.next==UINT32_MAX) return 0;
  auto p=std::make_shared<Effects::Program>();
  p->wake=&application(app)->ledger.services;
  p->display=eglGetCurrentDisplay();
  p->share=eglGetCurrentContext();
  p->source=R"(#version 300 es
precision highp float;
precision highp int;
#define float4 vec4
#define atan2(y,x) atan(y,x)
#define SHADE_INPUTS
uniform vec4 i[16];
out vec4 color;
)"+std::string(reinterpret_cast<const char *>(src),n)+R"(
void main() {
  vec4 c=clamp(shade(gl_FragCoord.x/i[0].x,gl_FragCoord.y/i[0].y),0.,1.);
  color=vec4(mix(pow((c.rgb+0.055)/1.055,vec3(2.4)),c.rgb/12.92,lessThanEqual(c.rgb,vec3(0.04045))),c.a);
}
)";
  auto id=++e.next;
  e.items.emplace(id,p);
  g_thread_pool_push(e.compiler,new Effects::Ref(p),nullptr);
  return id;
}
int nb_host_effect_state(int64_t app,uint32_t id,uint8_t *reason,int cap) {
  auto d=device(app);
  if (!d) return -1;
  auto it=d->effects.items.find(id);
  if (it==d->effects.items.end()) return -1;
  auto &p=*it->second;
  std::lock_guard<std::mutex> guard(p.lock);
  if (!p.ready) return 0;
  if (p.shader) return 1;
  auto n=reason && cap>0 ? std::min(int(p.reason.size()),cap) : 0;
  if (n) memcpy(reason,p.reason.data(),n);
  return -1-n;
}
void nb_host_effect_close(int64_t app,uint32_t id) {
  auto d=device(app);
  if (d && d->current()) d->effects.close(id);
}
int nb_host_effect_draw(int64_t app,uint32_t id,uint32_t target,uint32_t gen,const float *block,int n) {
  auto s=surface(app,target,gen);
  if (!s || !s->privateStorage || !block || n<4 || n>64 || nb_host_effect_state(app,id,nullptr,0)!=1) return 0;
  auto &p=*device(app)->effects.items.at(id);
  GLuint fb;
  glGenFramebuffers(1,&fb);
  glBindFramebuffer(GL_FRAMEBUFFER,fb);
  glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,s->texture,0);
  glViewport(0,0,s->w,s->h);
  glDisable(GL_BLEND);
  glDisable(GL_SCISSOR_TEST);
  glUseProgram(p.shader);
  float values[64]{};
  std::copy_n(block,n,values);
  glUniform4fv(p.uniform,16,values);
  glDrawArrays(GL_TRIANGLES,0,3);
  glDeleteFramebuffers(1,&fb);
  if (glGetError()!=GL_NO_ERROR) return 0;
  ++s->revision;
  return 1;
}
}
