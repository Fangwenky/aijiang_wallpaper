import Foundation

/// 暖阳书房（sunlit-study）MSL 场景着色器源码（运行时 device.makeLibrary(source:) 编译，无资源文件）。
/// 单 pass 分层渲染：全屏场景（墙面/窗外天空/云/阳光光束/灯晕/彩灯）→ 烘焙贴图平面
/// （窗框/飘窗猫/窗帘/书架/风铃/落地灯/木地板/矮桌茶杯/绿植/前景藤叶）→ 舞台贴花
/// （地毯/光池/接触阴影/背后光晕/倒影/蒸汽/升级波纹）→ GPU 实例粒子（浮尘/花瓣/光点）→
/// 末段乘法 overlay（暗角/暖调/颗粒/dither/可读性 scrim，单次全屏 draw）。
enum SceneShaders {
  static func colorLiteral(_ hex: UInt32) -> String {
    let r = Double((hex >> 16) & 0xff) / 255.0
    let g = Double((hex >> 8) & 0xff) / 255.0
    let b = Double(hex & 0xff) / 255.0
    return String(format: "float3(%.5f, %.5f, %.5f)", r, g, b)
  }

  static func paletteConstants() -> String {
    let p = StudyPalette.self
    let items: [(String, UInt32)] = [
      ("C_CREAM_TOP", p.creamTop), ("C_CREAM_MID", p.creamMid), ("C_WALL_WARM", p.wallWarm),
      ("C_WALL_ROSE", p.wallRose), ("C_WALL_ROSE_DEEP", p.wallRoseDeep),
      ("C_SKY_TOP", p.skyTop), ("C_SKY_MID", p.skyMid), ("C_SKY_LOW", p.skyLow),
      ("C_SUN_CORE", p.sunCore), ("C_SUN_GLOW", p.sunGlow),
      ("C_SAKURA_FAR", p.sakuraFar), ("C_SAKURA_MID", p.sakuraMid), ("C_ROOF_FAR", p.roofFar),
      ("C_CURTAIN", p.curtain), ("C_CURTAIN_SHADE", p.curtainShade),
      ("C_RUG_CREAM", p.rugCream), ("C_RUG_PEACH", p.rugPeach), ("C_RUG_LAVENDER", p.rugLavender), ("C_RUG_MINT", p.rugMint),
      ("C_LAMP_SHADE", p.lampShade), ("C_LAMP_GLOW", p.lampGlow), ("C_LAMP_WARM", p.lampWarm),
      ("C_FAIRY_LIGHT", p.fairyLight),
      ("C_STAGE_POOL", p.stagePool), ("C_STAGE_PEACH", p.stagePeach), ("C_STAGE_SHADOW", p.stageShadow),
      ("C_STAGE_RIM", p.stageRim), ("C_STAGE_REFL", p.stageRefl), ("C_STAGE_TINT", p.stageTint),
      ("C_SHADOW_TINT", p.shadowTint), ("C_HIGH_TINT", p.highTint),
    ]
    var s = "// palette constants (sRGB, generated from StudyPalette)\n"
    for (name, hex) in items {
      s += "constant float3 \(name) = \(colorLiteral(hex));\n"
    }
    return s
  }

  static func source() -> String {
    "#include <metal_stdlib>\nusing namespace metal;\n" + paletteConstants() + body
  }

  private static let body = #"""

struct SceneUniforms {
  float2 resolution;
  float time;
  float aspect;
  float4 state0; // x agentWork, y waitMix, z focusMix, w eveningMix
  float4 state1; // x doneAge, y errorAge, z levelupAge, w breakMix
  float4 state2; // x snowGain, y satMix, z rippleHarm, w globalDim
  float4 cam;    // x camU, y camV, z breath, w grainFlag
  float4 anchor; // x ax, y ay, z poolRx, w poolRy
  float4 misc;   // x octaveScale, y particleMix, z sparkAge, w spare
};

// shared warm grade (shadow/highlight tint + focus/break saturation), applied in-scene
static inline float3 gradeScene(float3 c, constant SceneUniforms& U) {
  float lum = dot(c, float3(0.299, 0.587, 0.114));
  c += C_SHADOW_TINT * (1.0 - lum) * 0.035;
  c += C_HIGH_TINT * lum * 0.015;
  return mix(float3(lum), c, 1.0 + U.state2.y);
}

// ---------- shared noise / helpers ----------
static inline float hash11(float p) {
  p = fract(p * 0.1031);
  p *= p + 33.33;
  p *= p + p;
  return fract(p);
}

static inline float hash21(float2 p) {
  float3 p3 = fract(float3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

static inline float hash31(float3 p3) {
  p3 = fract(p3 * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

static inline float vnoise1(float x) {
  float i = floor(x);
  float f = fract(x);
  float u = f * f * (3.0 - 2.0 * f);
  return mix(hash11(i), hash11(i + 1.0), u);
}

static inline float fbm1(float x, int oct) {
  float sum = 0.0;
  float amp = 0.5;
  float freq = 1.0;
  float norm = 0.0;
  for (int i = 0; i < 4; i++) {
    if (i >= oct) break;
    sum += amp * vnoise1(x * freq + float(i) * 17.3);
    norm += amp;
    freq *= 2.03;
    amp *= 0.5;
  }
  return sum / max(norm, 0.0001);
}

static inline float vnoise2(float2 p) {
  float2 i = floor(p);
  float2 f = fract(p);
  float2 u = f * f * (3.0 - 2.0 * f);
  float a = hash21(i);
  float b = hash21(i + float2(1.0, 0.0));
  float c = hash21(i + float2(0.0, 1.0));
  float d = hash21(i + float2(1.0, 1.0));
  return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static inline float fbm2(float2 p, int oct) {
  float sum = 0.0;
  float amp = 0.5;
  float freq = 1.0;
  float norm = 0.0;
  for (int i = 0; i < 4; i++) {
    if (i >= oct) break;
    sum += amp * vnoise2(p * freq + float(i) * 13.7);
    norm += amp;
    freq *= 2.02;
    amp *= 0.5;
  }
  return sum / max(norm, 0.0001);
}

struct VertexOut {
  float4 position [[position]];
  float2 uv;
};

vertex VertexOut fullscreenVertex(uint vid [[vertex_id]]) {
  float2 pos = float2((vid == 1) ? 3.0 : -1.0, (vid == 2) ? 3.0 : -1.0);
  VertexOut out;
  out.position = float4(pos, 0.0, 1.0);
  out.uv = pos * float2(0.5, -0.5) + 0.5;
  return out;
}

// ---------- window view (afternoon sky / clouds / sakura treeline) ----------
static inline float3 windowSky(float2 uv, float t, float aspect, float evening, float octScale, float work) {
  float wx = clamp((uv.x - 0.07) / 0.50, 0.0, 1.0);
  float wy = clamp((uv.y - 0.09) / 0.495, 0.0, 1.0);
  float3 col = mix(C_SKY_TOP, C_SKY_MID, smoothstep(0.0, 0.55, wy));
  col = mix(col, C_SKY_LOW, smoothstep(0.50, 1.0, wy));
  float3 duskTop = float3(0.50, 0.42, 0.66);
  float3 duskLow = float3(1.0, 0.70, 0.48);
  float3 dusk = mix(duskTop, duskLow, smoothstep(0.10, 1.0, wy));
  col = mix(col, dusk, evening * 0.78);

  // sun glow (upper-left in the afternoon, lower when evening)
  float2 sunPos = float2(0.24, mix(0.22, 0.60, evening));
  float2 sd = float2(wx, wy) - sunPos;
  float sdist = length(sd);
  float sunGlow = exp(-sdist * sdist * 30.0) * 0.50 + exp(-sdist * sdist * 6.0) * 0.16;
  col += mix(C_SUN_GLOW, float3(1.0, 0.60, 0.40), evening) * sunGlow;
  col = mix(col, C_SUN_CORE, (1.0 - smoothstep(0.018, 0.040, sdist)) * mix(0.88, 0.78, evening));

  // two drifting cloud layers
  int oct = octScale > 0.9 ? 3 : 2;
  float n1 = fbm2(float2(wx * 3.4 - t * 0.028, wy * 6.5 + 1.2), oct);
  float n2 = fbm2(float2(wx * 5.2 - t * 0.045 + 4.0, wy * 9.0 + 5.0), 2);
  float cloudBand = smoothstep(0.08, 0.30, wy) * (1.0 - smoothstep(0.62, 0.86, wy));
  float cloud = smoothstep(0.48, 0.74, n1) * 0.58 + smoothstep(0.62, 0.86, n2) * 0.32;
  float3 cloudCol = mix(float3(1.0, 0.99, 0.97), float3(1.0, 0.82, 0.70), evening * 0.7);
  col = mix(col, cloudCol, clamp(cloud * cloudBand, 0.0, 1.0) * 0.88);

  // distant hill + tiny houses with glowing windows + cherry grove canopy (far / near)
  float3 treeTint = mix(float3(1.0), float3(0.82, 0.70, 0.86), evening);
  float hill = 0.842 + 0.022 * sin(wx * 4.5 + 0.7);
  float3 hillCol = mix(C_ROOF_FAR, C_SKY_MID, 0.35) * treeTint;
  col = mix(col, hillCol, smoothstep(hill - 0.012, hill + 0.016, wy) * 0.90);
  for (int i = 0; i < 2; i++) {
    float hx = (i == 0) ? 0.19 : 0.67;
    float hw = (i == 0) ? 0.070 : 0.058;
    float top = (i == 0) ? 0.700 : 0.714;
    float body = (1.0 - smoothstep(hw * 0.90, hw, abs(wx - hx)))
               * smoothstep(top + 0.006, top + 0.014, wy) * (1.0 - smoothstep(0.88, 0.91, wy));
    col = mix(col, mix(C_CREAM_TOP, C_ROOF_FAR, 0.22) * treeTint, body * 0.94);
    float v = (wy - (top - 0.010)) / 0.020;
    float halfW = max(0.0, (v + 1.0) * 0.5) * hw * 1.42;
    float roof = (1.0 - smoothstep(halfW - 0.004, halfW, abs(wx - hx)))
               * smoothstep(-1.0, -0.75, v) * (1.0 - smoothstep(0.80, 1.0, v));
    col = mix(col, mix(C_ROOF_FAR, C_WALL_ROSE_DEEP, 0.55) * treeTint, roof * 0.95);
    float2 wq = float2((wx - hx) / 0.0115, (wy - (top + 0.056)) / 0.018);
    float win = (1.0 - smoothstep(0.72, 1.0, abs(wq.x))) * (1.0 - smoothstep(0.72, 1.0, abs(wq.y)));
    col = mix(col, mix(C_LAMP_SHADE, float3(1.0, 0.70, 0.38), evening * 0.85), win * 0.92);
  }
  float can1 = 0.870 + 0.028 * sin(wx * 12.0 + 0.6) + 0.017 * sin(wx * 21.0 + 2.3) + 0.010 * sin(wx * 33.0 + 4.0);
  float m1 = smoothstep(can1 - 0.006, can1 + 0.006, wy);
  float3 canCol1 = mix(C_SAKURA_FAR, C_SAKURA_MID, smoothstep(0.84, 0.96, wy));
  canCol1 *= 0.86 + 0.14 * fbm2(float2(wx * 42.0, wy * 30.0), 2);
  col = mix(col, canCol1 * treeTint, m1 * 0.95);
  float can2 = 0.938 + 0.022 * sin(wx * 15.0 + 2.1) + 0.012 * sin(wx * 27.0 + 0.3);
  float m2 = smoothstep(can2 - 0.006, can2 + 0.006, wy);
  float3 canCol2 = mix(C_SAKURA_MID, C_SAKURA_FAR * 0.85, smoothstep(0.92, 1.0, wy));
  canCol2 *= 0.88 + 0.12 * fbm2(float2(wx * 56.0 + 3.0, wy * 40.0), 2);
  col = mix(col, canCol2 * treeTint, m2 * 0.96);
  float specks = step(0.988, hash21(floor(float2(wx * 170.0, wy * 170.0))));
  col += float3(1.0, 0.95, 0.97) * specks * smoothstep(0.80, 0.86, wy) * 0.12 * treeTint;
  col *= 1.0 - 0.10 * smoothstep(0.95, 1.0, wy);

  // glass reflection streaks
  float streak = sin((wx * 0.55 + wy) * 16.0 + t * 0.12);
  float gl = smoothstep(0.93, 1.0, streak) * 0.10 * (1.0 - wy * 0.4);
  gl += smoothstep(0.97, 1.0, sin((wx * 0.42 + wy) * 23.0 - t * 0.08 + 1.4)) * 0.06;
  col += float3(1.0, 0.98, 0.94) * gl;

  // inner-window shading
  float edge = smoothstep(0.0, 0.05, wx) * (1.0 - smoothstep(0.95, 1.0, wx)) * smoothstep(0.0, 0.05, wy) * (1.0 - smoothstep(0.95, 1.0, wy));
  col *= 0.88 + 0.12 * edge;
  return col;
}

// ---------- main scene fragment ----------
fragment float4 sceneStudy(VertexOut in [[stage_in]], constant SceneUniforms& U [[buffer(0)]]) {
  float2 uv = in.uv;
  float t = U.time;
  float aspect = U.aspect;
  float work = U.state0.x;
  float evening = U.state0.w;
  float octScale = U.misc.x;

  // wall: cream left (window side) → dusty rose right (behind character, calmer/darker)
  float3 wallCream = mix(C_CREAM_TOP, C_CREAM_MID, smoothstep(0.0, 0.55, uv.y));
  wallCream = mix(wallCream, C_WALL_WARM, smoothstep(0.55, 1.0, uv.y));
  float wdist = length((uv - float2(0.32, 0.33)) * float2(aspect, 1.0));
  float w2 = wdist * wdist;
  float sunFall = 1.0 / (1.0 + 3.0 * w2 + 4.5 * w2 * w2); // rational approx of exp(-3*w^2)
  wallCream += C_SUN_GLOW * 0.10 * sunFall * mix(1.0, 0.35, evening);
  // subtle wallpaper stripes (triangle wave instead of sin)
  float stripe = abs(fract(uv.x * 30.23944) * 2.0 - 1.0);
  wallCream *= 1.0 - 0.012 * stripe;

  float3 wallRose = mix(C_WALL_ROSE, C_WALL_ROSE_DEEP, smoothstep(0.05, 0.75, uv.y));
  float roseMix = smoothstep(0.54, 0.72, uv.x);
  // tiny soft diamond pattern on rose wall (only where the rose wall is visible)
  if (roseMix > 0.001) {
    float p1 = abs(fract((uv.x * 120.0 + uv.y * 70.0) * 0.15915494) * 2.0 - 1.0);
    float p2 = abs(fract((uv.x * 120.0 - uv.y * 70.0) * 0.15915494) * 2.0 - 1.0);
    float pat = (1.0 - p1) * (1.0 - p2);
    wallRose *= 1.0 - 0.035 * pat;
  }
  float3 col = mix(wallCream, wallRose, roseMix);

  // window opening
  float inWin = smoothstep(0.068, 0.072, uv.x) * (1.0 - smoothstep(0.568, 0.572, uv.x))
              * smoothstep(0.088, 0.092, uv.y) * (1.0 - smoothstep(0.583, 0.587, uv.y));
  if (inWin > 0.001) {
    col = mix(col, windowSky(uv, t, aspect, evening, octScale, work), inWin);
  }

  // sunlight shafts crossing the room from the window
  {
    float2 origin = float2(0.33, 0.30);
    float2 dir = normalize(float2(0.58, 0.81));
    float2 nrm = float2(-dir.y, dir.x);
    float2 rel = uv - origin;
    float along = dot(rel, dir);
    float across = dot(rel, nrm);
    // shafts exist only along 0..0.92 from the window; skip exp/sin elsewhere
    if (along > 0.0 && along < 0.92 && inWin < 0.999) {
      float k1 = (across - 0.02) / 0.075;
      float k2 = (across + 0.12) / 0.045;
      float k3 = (across - 0.14) / 0.04;
      float b1 = exp(-k1 * k1);
      float b2 = exp(-k2 * k2) * 0.65;
      float b3 = exp(-k3 * k3) * 0.45;
      float alongMask = smoothstep(0.0, 0.10, along) * (1.0 - smoothstep(0.62, 0.92, along));
      float shimmer = 0.85 + 0.15 * sin(along * 17.0 - t * 0.45 + across * 12.0) * sin(t * 0.21 + along * 4.0);
      float shaft = (b1 + b2 + b3) * alongMask * shimmer * (1.0 - inWin);
      float3 shaftCol = mix(C_SUN_GLOW, float3(1.0, 0.66, 0.48), evening * 0.6);
      col += shaftCol * shaft * (0.13 + 0.02 * work) * mix(1.0, 0.55, evening);
    }
  }

  // warm floor-lamp glow (breathing) — only within the lamp's halo
  {
    float2 lc = float2(0.945, 0.315);
    float2 ld = (uv - lc) * float2(aspect, 1.0);
    float d = length(ld);
    if (d < 0.52) {
      float breath = 1.0 + 0.04 * sin(6.2831853 * t / 5.2 + 0.6);
      float lampGain = breath * mix(1.0, 1.22, evening) * (1.0 + 0.04 * work);
      float g1 = d / 0.045, g2 = d / 0.16, g3 = d / 0.40;
      float glow = exp(-g1 * g1 * 1.6) * 0.62
                 + exp(-g2 * g2 * 1.6) * 0.28
                 + exp(-g3 * g3 * 1.6) * 0.11;
      col += mix(C_LAMP_GLOW, C_LAMP_WARM, 0.25) * glow * lampGain;
    }
  }

  // fairy lights along the shelf edge (gentle individual twinkle) — bbox limited
  if (uv.x > 0.60 && uv.x < 0.86 && uv.y > 0.185 && uv.y < 0.295) {
    for (int i = 0; i < 8; i++) {
      float fi = float(i);
      float bu = 0.635 + fi * 0.027;
      float bv = 0.238 + 0.012 * sin(fi * 1.7 + 0.4);
      float2 bd = (uv - float2(bu, bv)) * float2(aspect, 1.0);
      float bdist2 = dot(bd, bd);
      float tw = 0.55 + 0.45 * sin(6.2831853 * t / (3.1 + fi * 0.37) + fi * 2.3);
      float glow = exp(-bdist2 / (0.012 * 0.012)) * 0.55 * tw + exp(-bdist2 / (0.045 * 0.045)) * 0.16 * tw;
      col += C_FAIRY_LIGHT * glow * mix(1.0, 1.15, evening);
    }
  }

  // global dim (focus / break / error envelope) computed on host
  col *= U.state2.w;
  col = gradeScene(clamp(col, 0.0, 1.0), U);
  return float4(clamp(col, 0.0, 1.0), 1.0);
}

// ---------- sprite quads (baked textures, optional sway, parallax) ----------
struct SpriteUniforms {
  float4 rect;   // x, y, w, h (uv)
  float4 params; // x depth, y brightness, z unused, w unused
  float4 motion; // x period, y phase, z swayAmpPx@1000H, w mode (0 none, 1 bottom sway, 3 top sway)
};

struct SpriteOut {
  float4 position [[position]];
  float2 uv;
};

vertex SpriteOut spriteVertex(uint vid [[vertex_id]],
                              constant SpriteUniforms& S [[buffer(0)]],
                              constant SceneUniforms& U [[buffer(1)]]) {
  uint row = vid / 2;
  float lx = (vid % 2 == 0) ? 0.0 : 1.0;
  float ly = float(row) / 8.0;
  float t = U.time;
  float period = max(0.001, S.motion.x);
  float amp = S.motion.z / 1000.0; // uv-v units
  float swayX = 0.0;
  if (S.motion.w > 0.5) {
    float mask = (S.motion.w > 2.5) ? (1.0 - smoothstep(0.08, 0.86, ly)) : smoothstep(0.10, 0.94, ly);
    float w = sin(6.2831853 * t / period + S.motion.y + ly * 1.7);
    swayX = amp * w * mask;
  }
  float2 local = float2(lx, ly);
  float2 uvPos = S.rect.xy + local * S.rect.zw;
  uvPos.x += swayX / U.aspect;
  // parallax: sample shifts inside texture (clamped by sampler)
  float camU = 0.004375 * sin(6.2831853 * t / 48.0);
  float camV = 0.004 * sin(6.2831853 * t / 36.0);
  float2 texLocal = local + float2(camU, camV) * S.params.x / S.rect.zw;
  SpriteOut out;
  float2 ndc = float2(uvPos.x * 2.0 - 1.0, 1.0 - uvPos.y * 2.0);
  out.position = float4(ndc, 0.0, 1.0);
  out.uv = texLocal;
  return out;
}

fragment float4 spriteFragment(SpriteOut in [[stage_in]],
                              texture2d<float> tex [[texture(0)]],
                              sampler samp [[sampler(0)]],
                              constant SceneUniforms& U [[buffer(1)]]) {
  float4 c = tex.sample(samp, in.uv);
  c.rgb *= U.state2.w;
  c.rgb = gradeScene(clamp(c.rgb, 0.0, 1.0), U);
  return float4(clamp(c.rgb, 0.0, 1.0), c.a);
}

// ---------- stage decals over floor: sun patch / rug / shadow / pool / rim / reflection / steam / ripple ----------
fragment float4 stageDecalStudy(VertexOut in [[stage_in]], constant SceneUniforms& U [[buffer(0)]]) {
  float2 uv = in.uv;
  float t = U.time;
  float aspect = U.aspect;
  float ax = U.anchor.x;
  float ay = U.anchor.y;
  if (uv.y < 0.60) return float4(0.0);

  float dim = U.state2.w;
  float3 rgb = float3(0.0);
  float3 add = float3(0.0);
  float a = 0.0;

  // window sunlight patch on the floor (left-center, skewed along beam direction)
  {
    float py = uv.y - 0.855;
    float px = (uv.x - 0.290) - py * 0.55;
    float patch = (1.0 - smoothstep(0.10, 0.16, abs(px))) * (1.0 - smoothstep(0.05, 0.085, abs(py)));
    float shimmer = 0.86 + 0.14 * sin(t * 0.4 + uv.x * 16.0 + uv.y * 9.0);
    add += C_SUN_GLOW * patch * shimmer * 0.24 * mix(1.0, 0.45, U.state0.w) * dim;
  }

  // round pastel rug under the character (cream base, lavender field, mint dots, peach border, scallops)
  float2 rc = float2(ax, ay + 0.008);
  float2 dr = (uv - rc) / float2(0.205, 0.062);
  float rd = length(dr);
  float ang = atan2(dr.y, dr.x);
  float rugMask = 1.0 - smoothstep(0.955, 1.0, rd);
  float shadowA = (1.0 - smoothstep(0.985, 1.10, rd)) * (1.0 - rugMask) * 0.15;
  if (shadowA > 0.001) {
    rgb = C_STAGE_SHADOW;
    a = shadowA;
  }
  if (rugMask > 0.001) {
    float3 rug = C_RUG_CREAM;
    float inner = 1.0 - smoothstep(0.54, 0.60, rd);
    float3 lav = mix(mix(C_RUG_LAVENDER, C_RUG_CREAM, 0.24), C_RUG_LAVENDER, smoothstep(0.0, 0.5, rd));
    rug = mix(rug, lav, inner);
    rug *= 1.0 - 0.020 * (0.5 + 0.5 * sin(rd * 46.0));
    float ring = smoothstep(0.56, 0.59, rd) * (1.0 - smoothstep(0.66, 0.69, rd));
    rug = mix(rug, C_RUG_PEACH, ring * 0.50);
    float dots = smoothstep(0.55, 0.85, sin(ang * 16.0) * 0.5 + 0.5);
    float dotBand = smoothstep(0.70, 0.73, rd) * (1.0 - smoothstep(0.80, 0.83, rd));
    rug = mix(rug, C_RUG_MINT, dots * dotBand * 0.50);
    float border = smoothstep(0.855, 0.885, rd) * (1.0 - smoothstep(0.935, 0.96, rd));
    rug = mix(rug, C_RUG_PEACH, border * 0.92);
    float rimR = smoothstep(0.962, 0.982, rd) * (1.0 - smoothstep(0.992, 1.0, rd));
    rug = mix(rug, C_RUG_CREAM, rimR * 0.85);
    float scallop = smoothstep(0.55, 0.90, cos(ang * 28.0)) * smoothstep(0.895, 0.915, rd) * (1.0 - smoothstep(0.94, 0.955, rd));
    rug = mix(rug, C_RUG_CREAM, scallop * 0.55);
    rug *= 0.96 + 0.05 * (1.0 - smoothstep(0.0, 0.9, rd));
    rgb = mix(rgb, rug * dim, rugMask);
    a = max(a, rugMask * 0.94);
  }

  // contact shadow + light pool + back rim + foot reflection
  float pulse = 1.0 + 0.35 * U.state0.y * (0.5 - 0.5 * cos(6.2831853 * t / 1.2));
  float poolBreath = 1.0 + 0.12 * sin(6.2831853 * t / 11.0);
  float poolGain = poolBreath * pulse * mix(1.0, 0.88, U.state0.z) * mix(1.0, 1.06, U.state1.w);

  float2 ds = (uv - float2(ax, ay)) / float2(0.088, 0.015);
  float contact = clamp(exp(-dot(ds, ds) * 1.7) * 0.46, 0.0, 0.55);
  if (a < 0.05) {
    rgb = C_STAGE_SHADOW;
    a = contact;
  } else {
    rgb = mix(rgb, C_STAGE_SHADOW, contact * 0.80);
  }

  float2 dp = (uv - float2(ax, ay - 0.008)) / float2(0.20, 0.045);
  float pool = exp(-dot(dp, dp) * 1.7);
  add += C_STAGE_POOL * (0.20 * pool * poolGain * dim);
  add += C_STAGE_PEACH * (0.09 * pool * poolGain * dim);
  add += C_STAGE_TINT * (0.10 * U.state0.y * pool * pulse * dim);

  float2 dr2 = (uv - float2(ax, 0.58)) / float2(0.21, 0.31);
  float rimG = exp(-dot(dr2, dr2) * 1.7) * 0.16 * poolGain * dim;
  rimG *= 1.0 - smoothstep(0.72, 0.84, uv.y);
  add += C_STAGE_RIM * rimG;

  if (uv.y > ay - 0.004 && uv.y < ay + 0.075) {
    float ry = clamp((uv.y - ay) / 0.075, 0.0, 1.0);
    float rx = (uv.x - ax) / 0.085;
    float tear = 0.55 + 0.45 * sin(uv.x * 90.0 + t * 1.0) * sin(uv.x * 37.0 - t * 0.6);
    float refl = exp(-rx * rx * 2.4) * (1.0 - ry) * (1.0 - ry) * tear;
    add += C_STAGE_REFL * (0.09 * refl * poolGain * dim);
  }

  // teacup steam (three soft wisps rising from the cup on the low table) — bbox limited
  if (uv.x > 0.15 && uv.x < 0.255 && uv.y > 0.66 && uv.y < 0.81) {
  for (int i = 0; i < 3; i++) {
    float fi = float(i);
    float rise = fract(t / 5.5 + fi * 0.33);
    float sx = 0.199 + (fi - 1.0) * 0.007 + 0.006 * sin(rise * 7.0 + fi * 1.9 + t * 0.35);
    float sy = 0.781 - rise * 0.085;
    float w = 0.0035 + rise * 0.008;
    float dx = (uv.x - sx) / w;
    float dy = (uv.y - sy) / 0.010;
    float wisp = exp(-dx * dx * 1.6) * exp(-dy * dy * 1.6);
    float env = smoothstep(0.0, 0.12, rise) * pow(max(0.0, 1.0 - rise), 1.4);
    add += C_CURTAIN * (wisp * env * 0.22 * dim);
  }
  }

  // level-up ripple on the rug
  if (U.state1.z >= 0.0 && U.state1.z < 1.4) {
    float pr = U.state1.z / 1.4;
    float r = 0.03 + 0.16 * pr;
    float2 q = uv - float2(ax, 0.90);
    q.x *= aspect;
    float dist = length(q);
    float rk = (dist - r) / 0.008;
    float ring = exp(-rk * rk);
    float env = (1.0 - pr) * (1.0 - pr) * 0.38;
    add += C_STAGE_RIM * (ring * env * dim);
  }

  return float4(clamp(rgb * a + add, 0.0, 1.0), clamp(a, 0.0, 1.0));
}

// ---------- GPU instanced particles (dust motes / petals / sparkles) ----------
struct Particle {
  float4 a; // x baseU, y baseV, z sizePx@1000H, w seed
  float4 b; // x speed, y alpha, z phase, w kind (0 dust, 1 petal, 6 spark)
};

struct ParticleOut {
  float4 position [[position]];
  float2 local;
  float rot;
  float4 color;
};

vertex ParticleOut particleVertex(uint vid [[vertex_id]],
                                  uint iid [[instance_id]],
                                  const device Particle* parts [[buffer(0)]],
                                  constant SceneUniforms& U [[buffer(1)]]) {
  Particle p = parts[iid];
  float kind = p.b.w;
  float t = U.time;
  float aspect = U.aspect;
  float2 uv = p.a.xy;
  float sizePx = p.a.z;
  float alpha = p.b.y;
  float phase = p.b.z;
  float seed = p.a.w;
  float speed = p.b.x;
  float rot = 0.0;
  float3 col = float3(1.0, 0.95, 0.80);
  float camU = 0.004375 * sin(6.2831853 * t / 48.0);
  float camV = 0.004 * sin(6.2831853 * t / 36.0);

  if (kind < 0.5) {
    // dust motes floating in the sunbeams
    float Px = mix(7.0, 13.0, hash11(seed * 3.1));
    float Py = mix(6.0, 11.0, hash11(seed * 5.7 + 1.2));
    uv += float2(0.022 * sin(6.2831853 * t / Px + phase), 0.018 * cos(6.2831853 * t / Py + phase * 1.3));
    uv.y -= 0.004 * sin(6.2831853 * t / (Px * 0.7) + phase);
    uv += float2(camU, camV) * 0.25;
    float tw = 0.45 + 0.55 * (0.5 + 0.5 * sin(6.2831853 * t / mix(2.5, 6.0, hash11(seed * 7.7)) + phase));
    alpha *= tw * (1.0 + 0.15 * U.state0.x);
    col = float3(1.0, 0.95, 0.80);
  } else if (kind < 1.5) {
    // drifting sakura petals
    float spd = speed * (1.0 + 0.12 * U.state0.x) * mix(1.0, 0.62, U.state0.z);
    float2 dir = normalize(float2(0.35, 1.0));
    uv = p.a.xy + dir * (spd * t / 1000.0) * float2(1.0 / aspect, 1.0);
    uv.x += (14.0 / 1000.0 / aspect) * sin(6.2831853 * t / 4.5 + phase);
    uv.x = fract(uv.x + 0.06) - 0.06;
    uv.y = fract(uv.y + 0.06) - 0.06;
    alpha *= 0.75 + 0.25 * sin(6.2831853 * t / 3.7 + phase);
    rot = t * mix(0.5, 1.1, hash11(seed * 9.1)) + phase;
    col = float3(1.0, 0.76, 0.83);
  } else {
    // one-shot sparkles from the stage (agent done / level-up)
    float age = U.misc.z;
    if (age < 0.0 || age > 1.2) {
      alpha = 0.0;
      sizePx = 0.0;
    } else {
      float ang = phase;
      float rad = (0.018 + age * 0.055) * (0.6 + 0.6 * seed);
      uv = U.anchor.xy + float2(cos(ang) * rad / aspect, sin(ang) * rad * 0.55 - age * 0.02);
      float fade = 1.0 - age / 1.2;
      alpha = alpha * fade * fade;
      col = float3(1.0, 0.90, 0.62);
    }
  }

  float sizeV = sizePx / 1000.0;
  float2 halfExt = float2(sizeV / aspect, sizeV) * 0.5 * 2.6;
  float2 corner = float2((vid & 1) == 0 ? -1.0 : 1.0, (vid & 2) == 0 ? -1.0 : 1.0);
  float2 puv = uv + corner * halfExt;
  ParticleOut out;
  out.position = float4(puv.x * 2.0 - 1.0, 1.0 - puv.y * 2.0, 0.0, 1.0);
  out.local = corner;
  out.rot = rot;
  out.color = float4(col * alpha * U.state2.w, alpha);
  return out;
}

fragment float4 particleFragment(ParticleOut in [[stage_in]]) {
  float2 p = in.local;
  if (in.rot != 0.0) {
    float c = cos(in.rot);
    float s = sin(in.rot);
    p = float2(p.x * c - p.y * s, p.x * s + p.y * c);
  }
  // petal: soft ellipse (squashed), others: soft disc
  float r = length(p);
  float a = smoothstep(1.0, 0.15, r);
  a *= a;
  return float4(in.color.rgb * a, in.color.a * a);
}

// ---------- in-pass overlay (multiply scrims + vignette, grain + dither) ----------
fragment float4 overlayStudy(VertexOut in [[stage_in]], constant SceneUniforms& U [[buffer(0)]]) {
  float2 uv = in.uv;
  float dim = 0.0;
  // readability scrims: HUD top-right and bubble zone (tile-friendly early outs)
  if (uv.x > 0.72 && uv.y < 0.12) {
    dim += smoothstep(0.72, 1.0, uv.x) * (1.0 - smoothstep(0.0, 0.12, uv.y)) * 0.16;
  }
  if (uv.x > 0.44 && uv.y > 0.02 && uv.y < 0.42) {
    dim += smoothstep(0.44, 0.64, uv.x) * (1.0 - smoothstep(0.26, 0.42, uv.y)) * smoothstep(0.02, 0.10, uv.y) * 0.09;
  }
  // soft warm vignette
  float2 dv = (uv - 0.5) * float2(U.aspect, 1.0);
  dim += 0.11 * smoothstep(0.40, 0.95, length(dv));
  dim = clamp(dim, 0.0, 0.9);
  float factor = 1.0 - dim;
  // single per-pixel hash drives 8fps-quantized grain (S0 only) and dither
  float tt = floor(U.time * 8.0);
  float n = hash21(in.position.xy + float2(tt * 17.0, 3.1));
  if (U.cam.w > 0.5) {
    factor *= 1.0 + (n - 0.5) * 0.024;
  }
  factor += (n - 0.5) / 255.0;
  factor = clamp(factor, 0.0, 1.1);
  return float4(factor, factor, factor, 1.0);
}
"""#
}
