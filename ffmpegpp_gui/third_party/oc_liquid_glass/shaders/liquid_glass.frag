/*

Inspired by Apple Liquid Glass.


MIT License

Copyright (c) 2025 Arnold Buchmueller

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

*/

#version 320 es
precision highp float;

#include <flutter/runtime_effect.glsl>

#define PI         3.14159265359
#define BLUR_STEPS 12          // per ring
#define MAX_RECTS  4           // ← now five rectangles
// Native/platform views can sample as transparent in backdrop shaders. Only
// refract pixels that are opaque enough to trust; otherwise use the tint color.
#define BACKDROP_USABLE_ALPHA_THRESHOLD 0.5
// Fallback opacity preserves readability when refraction/blur cannot sample
// native/platform views.
#define BACKDROP_FALLBACK_ALPHA 0.95
// 折射采样位移的缩放系数（纯视觉参数：把 uv 空间的位移乘一个 <1 的系数，
// 避免位移过大时采样越出形状/屏外）。当前折射强度恒为负值（采样指向形状
// 内侧），因此 Dart 侧无需为它外扩 backdrop 裁剪区域。
#define REFRACTION_SAMPLE_SCALE 0.6

/* ── Global uniforms ─────────────────────────────────────────── */
uniform vec2   u_size;             // (w,h)  px
uniform vec4   uBounds;            // [minX,minY,maxX,maxY] px

uniform float  uBlendPx;           // smooth-union width
uniform float  uRefractStrength;
uniform float  uDistortFalloffPx;
uniform float  uDistortExponent;

uniform float  uRadialBlurPx;      // px, 0 = off

uniform float  uSpecAngle;
uniform float  uSpecStrength;
uniform float  uSpecPower;
uniform float  uSpecWidthPx;

uniform float  uLightbandOffsetPx;
uniform float  uLightbandWidthPx;
uniform float  uLightbandStrength;
uniform vec3   uLightbandColor;

uniform float  uAAPx;
uniform float  uRectCount;         // actual rects in use

/* ── Per-rect data (centre.xy , size.zw), corner radii, tints ── */
uniform vec4   uRect0;  uniform float uCorner0;  uniform vec4 uTintColor0;
uniform vec4   uRect1;  uniform float uCorner1;  uniform vec4 uTintColor1;
uniform vec4   uRect2;  uniform float uCorner2;  uniform vec4 uTintColor2;
uniform vec4   uRect3;  uniform float uCorner3;  uniform vec4 uTintColor3;

uniform sampler2D u_texture_input;
out vec4 fragColor;

/* ── Helpers ─────────────────────────────────────────────────── */
#define R u_size
float px(float v) { return v / R.y; }

/* 「按高度归一化像素空间」→ 纹理 uv 的换算矩阵（逐轴，见下）。
   本文件里 SDF / falloff / off 都在「按高度归一化」空间里推导：两轴都除以
   R.y，因此该空间对像素而言是各向同性的（1.0 = R.y 像素）。
   而 uv0 = FlutterFragCoord()/u_size 是纹理 uv：x 按纹理宽、y 按纹理高归一化，
   与上面的空间在 x 向差 R.x/R.y 的尺度。
   把「高度归一化」的位移 off 直接加到 uv 上，水平分量会被解释成 R.x 像素，
   于是水平折射被放大 R.x/R.y 倍：竖屏手机（宽/高 < 1）左右两边被压缩到几乎
   看不见、横屏 PC 上又过冲到采样不到有效内容 —— 这就是用户反馈的
   「只有上下能看到扭曲/折射，左右看不到」的根因。
   逐轴换算 Δuv = Δpx/R 得 UV_PER_PX = vec2(R.y/R.x, 1.0)，乘上它之后折射位移
   在像素空间各向同性，四条边的折射带宽度与强度一致。 */
#define UV_PER_PX vec2(R.y / max(R.x, 1.0), 1.0)
vec4 rawBg(vec2 uv) {
  vec2 sampleUv = clamp(uv, 0.0, 1.0);
// Newer Impeller GLES textures are already top-down; only legacy engines flip.
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  sampleUv.y = 1.0 - sampleUv.y;
#endif
  return texture(u_texture_input, sampleUv);
}
vec4 glassBg(vec2 uv) {
  return rawBg(uv);
}
vec4 premultiply(vec4 color) {
  vec4 clamped = clamp(color, 0.0, 1.0);
  return vec4(clamped.rgb * clamped.a, clamped.a);
}

/* getters keep main tidy */
vec4  getRect(int i){
  return (i==0)?uRect0 :(i==1)?uRect1 :(i==2)?uRect2
       :uRect3;
}
float getCorner(int i){
  return (i==0)?uCorner0 :(i==1)?uCorner1 :(i==2)?uCorner2
       :uCorner3;
}
vec4  getTint(int i){
  return (i==0)?uTintColor0 :(i==1)?uTintColor1 :(i==2)?uTintColor2
       :uTintColor3;
}

/* rounded-rect SDF */
float sdRoundRect(vec2 p, vec2 hsz, float r){
  vec2 q = abs(p) - (hsz - vec2(r));
  return length(max(q,vec2(0.))) + min(max(q.x,q.y),0.) - r;
}
/* iq polynomial smooth-min */
float sminPoly(float a,float b,float k){
  float h = clamp(0.5 + 0.5*(b-a)/k, 0.0, 1.0);
  return mix(b,a,h) - k*h*(1.0-h);
}

float unionDistance(vec2 uvCenter, int cnt, float k){
  float dU = 0.0;
  for(int i=0;i<MAX_RECTS;++i){
    if(i>=cnt) break;
    vec4 r = getRect(i);
    vec2 hsz  = (r.zw*0.5)/R.y;
    vec2 posN = (r.xy - 0.5*R)/R.y;
    float d = sdRoundRect(uvCenter - posN, hsz, getCorner(i)/R.y);
    dU = (i==0)?d:sminPoly(dU,d,k);
  }
  return dU;
}

vec2 unionGradient(vec2 uvCenter, int cnt, float k){
  float eps = px(1.0);
  vec2 dx = vec2(eps,0.0);
  vec2 dy = vec2(0.0,eps);
  return vec2(
    unionDistance(uvCenter + dx, cnt, k) -
      unionDistance(uvCenter - dx, cnt, k),
    unionDistance(uvCenter + dy, cnt, k) -
      unionDistance(uvCenter - dy, cnt, k)
  );
}

/* radial blur */
vec4 radialBlur(vec2 uv,float radiusPx){
  /* 0 = 关闭：直接单次采样短路。radialBlur 每像素要采 1+4*BLUR_STEPS=49 次，
     绝大多数配置 blurRadiusPx=0，短路后单采样直通（移动端转场掉帧的主因之一）。 */
  if(radiusPx<0.5) return glassBg(uv);
  vec4 sum = glassBg(uv);
  float nr = px(radiusPx);
  int cnt  = 1;
  for(int ring=1; ring<=4; ++ring){
    float rad = nr * float(ring)/4.0;
    for(int j=0; j<BLUR_STEPS; ++j){
      float a = float(j)*2.0*PI/float(BLUR_STEPS);
      // 环形采样半径同样要逐轴换算成 uv（否则竖直方向模糊半径被放大 R.x/R.y 倍）
      sum += glassBg(uv + vec2(cos(a),sin(a))*rad*UV_PER_PX);
      cnt++;
    }
  }
  return sum/float(cnt);
}

/* ── Main ────────────────────────────────────────────────────── */
void main(){
  vec2 fragPx = FlutterFragCoord().xy;

  /* passthrough */
  if(fragPx.x<uBounds.x||fragPx.x>uBounds.z||
     fragPx.y<uBounds.y||fragPx.y>uBounds.w){
    fragColor = vec4(0.0);
    return;
  }

  vec2 uv0      = fragPx/R;
  vec2 uvCenter = (fragPx - 0.5*R) / R.y;

  /* union SDF + store individual distances */
  float k   = px(uBlendPx);
  int   cnt = int(uRectCount);
  float dU  = 0.0;
  float d[MAX_RECTS];

  for(int i=0;i<MAX_RECTS;++i){
    if(i>=cnt){ d[i]=1e5; continue; }
    vec4 r = getRect(i);
    vec2 hsz  = (r.zw*0.5)/R.y;
    vec2 posN = (r.xy - 0.5*R)/R.y;
    d[i]  = sdRoundRect(uvCenter - posN, hsz, getCorner(i)/R.y);
    dU    = (i==0)?d[i]:sminPoly(dU,d[i],k);
  }

  float mask = smoothstep(px(uAAPx),-px(uAAPx),dU);

  vec2 grad = unionGradient(uvCenter,cnt,k);
  grad = normalize(grad+1e-6);

  /* 薄形状（药丸/窄条）中线处的折射方向翻转修复。
     SDF 梯度在中线两侧方向相反（上半部分向上折射、下半部分向下折射），
     若折射衰减距离 uDistortFalloffPx 超过形状内切半径，中线处两个方向的
     采样偏移直接相撞，形成一条明显的「上下分层」界线。
     这里把有效衰减距离钳制到最小形状半宽/半高以内：折射强度在到达中线前
     平滑衰减到 0，分界随之消失。高卡片（半高 > falloff）不受影响。 */
  float minHalf = 1e5;
  for(int i=0;i<MAX_RECTS;++i){
    if(i>=cnt) break;
    vec2 hsz = (getRect(i).zw*0.5)/R.y;
    minHalf = min(minHalf, min(hsz.x, hsz.y));
  }
  float falloff = min(px(uDistortFalloffPx), minHalf*0.92);

  // Optical depth belongs to the shape, not the screen. Previously the offset
  // was a fraction of R.y, making identical pills warp differently per viewport.
  // 2*minHalf is the local short side in normalized SDF space.
  float opticalDepth = min(minHalf * 2.0, px(uDistortFalloffPx) * 2.0);
  vec2 off = grad * pow(smoothstep(-falloff,0.0,dU),
                        uDistortExponent) * uRefractStrength * opticalDepth
                        * 2.4 * mask;

  /* 折射采样：off 是在「按高度归一化」空间里算出来的位移（1.0 = R.y 像素），
     必须乘 UV_PER_PX 换算回纹理 uv（逐轴 Δuv = Δpx/R），否则水平折射被放大
     R.x/R.y 倍 —— 竖屏手机左右两边几乎看不到折射、横屏 PC 上过冲，正是
     「只有上下能看到扭曲」的根因，改完后四条边一致。
     uRefractStrength 恒为负（设置范围 -0.30~0.0）→ off 指向形状内侧，
     采样点始终落在纹理范围内，rawBg 的 clamp 不会介入，无需扩大 backdrop 层。 */
  vec4 glassBase = radialBlur(uv0 + off * UV_PER_PX * REFRACTION_SAMPLE_SCALE,
                              uRadialBlurPx);

  /* tint blend (soft-max) */
  vec3  accum = vec3(0.0);
  float alphaAccum = 0.0;
  float wSum  = 0.0;
  for(int i=0;i<MAX_RECTS;++i){
    if(i>=cnt) break;
    float w = exp(-d[i]/k);
    vec4 tint = getTint(i);          // rgb + strength (a)
    bool backdropIsUsable = glassBase.a >= BACKDROP_USABLE_ALPHA_THRESHOLD;
    vec3 shapeColor = backdropIsUsable
        ? mix(glassBase.rgb, tint.rgb, tint.a)
        : tint.rgb;
    float shapeAlpha = backdropIsUsable
        ? 1.0
        : max(tint.a, BACKDROP_FALLBACK_ALPHA);
    accum += shapeColor * w;
    alphaAccum += shapeAlpha * w;
    wSum  += w;
  }
  vec4 glass = vec4(accum / wSum, alphaAccum / wSum);

  /* specular rim */
  vec3 N3 = normalize(vec3(grad,0.6));
  vec3 L1 = normalize(vec3(cos(uSpecAngle), sin(uSpecAngle), 0.5));
  vec3 L2 = normalize(vec3(-cos(uSpecAngle),-sin(uSpecAngle),0.5));
  float rim = smoothstep(px(-uSpecWidthPx),0.0,dU);
  glass.rgb += (pow(max(dot(N3,L1),0.0),uSpecPower) +
            pow(max(dot(N3,L2),0.0),uSpecPower)) * uSpecStrength * rim;

  /* light band */
  float lb = smoothstep(0.0,px(uLightbandWidthPx),dU+px(uLightbandOffsetPx));
  glass.rgb += uLightbandColor * lb * uLightbandStrength;

  fragColor = premultiply(vec4(glass.rgb, glass.a * mask));
}