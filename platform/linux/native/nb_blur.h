#pragma once
constexpr const char *blurVertex = R"glsl(#version 300 es
void main() {
  gl_Position = vec4(gl_VertexID == 1 ? 3.0 : -1.0, gl_VertexID == 2 ? 3.0 : -1.0, 0, 1);
}
)glsl";

constexpr const char *blurFragment = R"glsl(#version 300 es
precision highp float;
precision highp int;
uniform highp sampler2D image;
uniform ivec4 region, kernel;
uniform float weights[28];
out vec4 pixel;
vec3 tap(ivec2 p) {
  vec3 c = texelFetch(image, region.xy + clamp(p,ivec2(0),region.zw-1),0).rgb;
  // The first pass reads the linear target. The remaining passes average encoded samples.
  if (kernel.w != 0) return mix(1.055*pow(c,vec3(1.0/2.4))-0.055,12.92*c,lessThanEqual(c,vec3(0.0031308)));
  return c;
}
void main() {
  ivec2 p = ivec2(gl_FragCoord.xy);
  vec3 sum;
  if (kernel.xy == ivec2(0)) {
    ivec2 a = 2*p, b = a+1, last = region.zw-1;
    vec2 wt = vec2(b.x < last.x ? 1.0 : b.x == last.x ? weights[0] : 0.0,
                   b.y < last.y ? 1.0 : b.y == last.y ? weights[1] : 0.0);
    sum = tap(a) + tap(ivec2(b.x,a.y))*wt.x + (tap(ivec2(a.x,b.y)) + tap(b)*wt.x)*wt.y;
    sum /= (1.0+wt.x)*(1.0+wt.y);
  } else {
    sum = tap(p)*weights[0];
    for (int i=1; i<=kernel.z; ++i)
      sum += (tap(p-kernel.xy*i)+tap(p+kernel.xy*i))*weights[i];
  }
  pixel = vec4(sum,1);
}
)glsl";

struct BlurProgram {
  GLuint id = 0;
  GLint region, kernel, weights;

  bool use() {
    if (!id) {
      id = program(blurVertex,blurFragment);
      if (!id) return false;
      region = glGetUniformLocation(id,"region");
      kernel = glGetUniformLocation(id,"kernel");
      weights = glGetUniformLocation(id,"weights");
    }
    glUseProgram(id);
    return true;
  }
};

struct Blur {
  NbBackdropBlur previous{};
  Buffer passes[6]{}; // At most four halvings and two Gaussian passes.
  bool valid = false;

  void release() {
    for (auto &b : passes) b.release();
    valid = false;
  }

  GLuint render(const NbBackdropBlur &b, BlurProgram &shader, GLuint source) {
    auto n = b.halvings;
    if (valid && nb_same_blur(&b,&previous)) return passes[n+1].texture;
    valid = false;
    if (previous.w != b.w || previous.h != b.h || previous.step != b.step) release();
    previous = b;
    if (!shader.use()) return 0;
    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_BLEND);
    for (unsigned i=0; i<n+2; ++i) {
      auto &out = passes[i];
      unsigned level = std::min(n,i+1);
      int w = nb_blur_texels(b.w,level), h = nb_blur_texels(b.h,level);
      if (!out.fbo && !out.allocate(w,h,GL_RGB10_A2)) return 0;
      NbBlurPass p{};
      nb_blur_halving(&b,std::min(i,n),&p);
      if (i >= n) {
        nb_blur_weights(&b,&p);
        p.along[i-n] = 1;
      }
      glUniform4i(shader.region, i ? 0 : b.x, i ? 0 : b.y, p.size[0], p.size[1]);
      glUniform4i(shader.kernel,p.along[0],p.along[1],p.radius,i==0);
      glUniform1fv(shader.weights,28,p.weights);
      glBindFramebuffer(GL_FRAMEBUFFER,out.fbo);
      glViewport(0,0,w,h);
      glBindTexture(GL_TEXTURE_2D,source);
      glDrawArrays(GL_TRIANGLES,0,3);
      source = out.texture;
    }
    valid = glGetError() == GL_NO_ERROR;
    return valid ? source : 0;
  }
};
