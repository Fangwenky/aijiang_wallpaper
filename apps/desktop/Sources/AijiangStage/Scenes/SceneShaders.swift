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
      ("C_WALL_ROSE", p.wallRose), ("C_WALL_ROSE_DEEP", p.wallRoseDeep), ("C_WALL_SHADOW", p.wallShadow),
      ("C_MIST_WARM", p.mistWarm),
      ("C_SKY_TOP", p.skyTop), ("C_SKY_MID", p.skyMid), ("C_SKY_LOW", p.skyLow),
      ("C_SUN_CORE", p.sunCore), ("C_SUN_GLOW", p.sunGlow),
      ("C_SAKURA_FAR", p.sakuraFar), ("C_SAKURA_MID", p.sakuraMid), ("C_SAKURA_DEEP", p.sakuraDeep),
      ("C_ROOF_FAR", p.roofFar),
      ("C_CURTAIN", p.curtain), ("C_CURTAIN_SHADE", p.curtainShade),
      ("C_RUG_CREAM", p.rugCream), ("C_RUG_PEACH", p.rugPeach), ("C_RUG_LAVENDER", p.rugLavender), ("C_RUG_MINT", p.rugMint),
      ("C_LAMP_SHADE", p.lampShade), ("C_LAMP_GLOW", p.lampGlow), ("C_LAMP_WARM", p.lampWarm),
      ("C_FAIRY_LIGHT", p.fairyLight),
      ("C_STAGE_POOL", p.stagePool), ("C_STAGE_PEACH", p.stagePeach), ("C_STAGE_SHADOW", p.stageShadow),
      ("C_STAGE_RIM", p.stageRim), ("C_STAGE_REFL", p.stageRefl), ("C_STAGE_TINT", p.stageTint),
      ("C_SHADOW_TINT", p.shadowTint), ("C_HIGH_TINT", p.highTint),
      ("C_WALL_TINT", p.wallTint),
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
  c += C_SHADOW_TINT * (1.0 - lum) * 0.030;
  c += C_HIGH_TINT * lum * 0.016;
  // dusk grade (18:00–06:00): gently dim + warm the whole room
  float e = U.state0.w;
  c *= mix(float3(1.0), float3(0.94, 0.87, 0.82), e);
  c += float3(0.020, 0.010, 0.004) * e;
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

  // afternoon sky: clear blue → aqua → warm cream horizon, deeper blue upper-right
  float3 col = mix(C_SKY_TOP, C_SKY_MID, smoothstep(0.0, 0.52, wy));
  col = mix(col, C_SKY_LOW, smoothstep(0.50, 0.98, wy));
  col = mix(col, C_SKY_TOP * float3(0.80, 0.90, 1.02), (1.0 - wy) * smoothstep(0.25, 1.0, wx) * 0.45);
  // dusk variant (18:00–06:00): violet top → rose mid → warm apricot horizon
  float3 dusk = mix(float3(0.36, 0.30, 0.60), float3(0.78, 0.46, 0.62), smoothstep(0.0, 0.62, wy));
  dusk = mix(dusk, float3(1.0, 0.68, 0.42), smoothstep(0.55, 1.0, wy));
  col = mix(col, dusk, evening * 0.82);

  // sun: layered halo (upper-left in the afternoon, lower when evening)
  float2 sunPos = float2(0.24, mix(0.22, 0.62, evening));
  float2 sd = (float2(wx, wy) - sunPos) * float2(aspect, 1.0);
  float sdist = length(sd);
  float sunGlow = exp(-sdist * sdist * 38.0) * 0.42 + exp(-sdist * sdist * 7.0) * 0.17;
  float3 sunTint = mix(C_SUN_GLOW, float3(1.0, 0.56, 0.34), evening);
  col += sunTint * sunGlow * (1.0 - 0.25 * evening);
  col = mix(col, mix(C_SUN_CORE, float3(1.0, 0.92, 0.72), evening), (1.0 - smoothstep(0.018, 0.040, sdist)) * mix(0.90, 0.85, evening));

  // shared low-frequency blossom/clump noise (reused for all canopy layers)
  float nSoft = vnoise2(float2(wx * 18.0 + 1.7, wy * 7.0 + 0.4));
  float nFine = vnoise2(float2(wx * 52.0 + 3.0, wy * 34.0));

  // high cirrus streaks (thin, slow)
  float cir = vnoise2(float2(wx * 2.1 - t * 0.010, wy * 9.5 + 0.4));
  float cirrus = smoothstep(0.52, 0.82, cir) * smoothstep(0.02, 0.16, wy) * (1.0 - smoothstep(0.40, 0.62, wy));
  col = mix(col, mix(float3(1.0, 0.99, 0.97), float3(1.0, 0.80, 0.72), evening * 0.8), cirrus * 0.30);

  // puffy clouds: drifting bank with lit tops / blush undersides
  float n1 = fbm2(float2(wx * 3.1 - t * 0.024, wy * 5.6 + 1.2), 2);
  float n2 = vnoise2(float2(wx * 5.0 - t * 0.040 + 4.0, wy * 8.2 + 5.0));
  float band = smoothstep(0.06, 0.24, wy) * (1.0 - smoothstep(0.60, 0.84, wy));
  float cloudA = smoothstep(0.46, 0.70, n1) * band;
  float cloudB = smoothstep(0.60, 0.84, n2) * band * 0.55;
  float cloud = clamp(cloudA + cloudB, 0.0, 1.0);
  float lit = smoothstep(0.44, 0.82, n1);
  float3 cloudLit = mix(float3(1.0, 0.995, 0.985), float3(1.0, 0.88, 0.74), evening * 0.75);
  float3 cloudShade = mix(float3(0.90, 0.88, 0.96), float3(0.88, 0.62, 0.72), evening * 0.8);
  float3 cloudCol = mix(cloudShade, cloudLit, lit);
  col = mix(col, cloudCol, cloud * 0.86);

  // distant ridges (layered atmospheric hills)
  float3 ridgeTint = mix(float3(1.0), float3(0.80, 0.66, 0.84), evening);
  float hill1 = 0.760 + 0.020 * sin(wx * 5.1 + 0.4) + 0.012 * sin(wx * 9.3 + 1.7);
  float3 hillCol1 = mix(C_ROOF_FAR, C_SKY_MID, 0.52) * ridgeTint;
  col = mix(col, hillCol1, smoothstep(hill1 - 0.014, hill1 + 0.014, wy) * 0.88);
  float hill2 = 0.812 + 0.018 * sin(wx * 7.4 + 2.2) + 0.010 * sin(wx * 13.0 + 0.5);
  float3 hillCol2 = mix(C_ROOF_FAR, C_SKY_MID, 0.24) * ridgeTint;
  col = mix(col, hillCol2, smoothstep(hill2 - 0.012, hill2 + 0.012, wy) * 0.92);

  // tiny houses + warm windows + drifting chimney smoke (bbox-trimmed per house)
  if (wy > 0.64) {
    for (int i = 0; i < 3; i++) {
      float hx = (i == 0) ? 0.15 : ((i == 1) ? 0.45 : 0.70);
      float hw = (i == 0) ? 0.062 : ((i == 1) ? 0.048 : 0.056);
      float dxh = abs(wx - hx);
      if (dxh < hw * 1.5) {
        float top = (i == 0) ? 0.705 : ((i == 1) ? 0.726 : 0.712);
        float body = (1.0 - smoothstep(hw * 0.90, hw, dxh))
                   * smoothstep(top + 0.006, top + 0.016, wy) * (1.0 - smoothstep(0.86, 0.90, wy));
        float3 bodyCol = mix(mix(C_CREAM_TOP, C_ROOF_FAR, 0.18), C_WALL_ROSE, 0.26 * (1.0 - evening));
        col = mix(col, bodyCol * ridgeTint, body * 0.94);
        float v = (wy - (top - 0.010)) / 0.020;
        float halfW = max(0.0, (v + 1.0) * 0.5) * hw * 1.42;
        float roof = (1.0 - smoothstep(halfW - 0.004, halfW, dxh))
                   * smoothstep(-1.0, -0.75, v) * (1.0 - smoothstep(0.80, 1.0, v));
        col = mix(col, mix(C_ROOF_FAR, C_WALL_ROSE_DEEP, 0.60) * ridgeTint, roof * 0.95);
        float2 wq = float2((wx - hx) / 0.0110, (wy - (top + 0.058)) / 0.017);
        float win = (1.0 - smoothstep(0.70, 1.0, abs(wq.x))) * (1.0 - smoothstep(0.70, 1.0, abs(wq.y)));
        col = mix(col, mix(C_LAMP_SHADE, float3(1.0, 0.72, 0.40), evening * 0.8), win * 0.92);
        if (i != 1 && wy < top) {
          float cx = hx + hw * 0.42;
          float rise = max(0.0, (top - 0.02) - wy);
          float smokeW = 0.012 + rise * 0.60;
          float sway = 0.018 * sin(t * 0.6 + float(i) * 2.1 + rise * 40.0) * (0.3 + rise * 5.0);
          float sw = (wx - cx - sway) / smokeW;
          float plume = exp(-sw * sw * 1.6) * smoothstep(0.0, 0.010, rise) * (1.0 - smoothstep(0.07, 0.16, rise));
          float drift = 0.55 + 0.45 * sin(t * 0.5 + rise * 26.0 + float(i));
          col = mix(col, mix(C_CREAM_TOP, float3(1.0, 0.84, 0.74), evening * 0.7), plume * 0.46 * drift);
        }
      }
    }
  }

  // mist band above the grove
  float mistX = (wy - 0.842) / 0.048;
  float mist = exp(-mistX * mistX);
  float mistN = 0.70 + 0.30 * sin(wx * 8.0 + t * 0.18) * sin(wx * 3.1 - t * 0.11 + 1.0);
  col = mix(col, mix(C_MIST_WARM, float3(0.96, 0.74, 0.72), evening * 0.55), mist * 0.34 * mistN);

  // cherry grove: three canopy layers with organic edges, blossom clusters & glints
  float3 treeTint = mix(float3(1.0), float3(0.78, 0.66, 0.86), evening);
  float can1 = 0.872 + 0.024 * sin(wx * 11.0 + 0.6) + 0.014 * sin(wx * 19.0 + 2.3) + 0.022 * (nSoft - 0.5);
  float m1 = smoothstep(can1 - 0.006, can1 + 0.006, wy);
  float3 canCol1 = mix(mix(C_SAKURA_FAR, C_SKY_MID, 0.42), C_SAKURA_FAR, smoothstep(0.86, 0.94, wy));
  canCol1 *= 0.90 + 0.16 * nFine;
  col = mix(col, canCol1 * treeTint, m1 * 0.93);

  float can2 = 0.912 + 0.020 * sin(wx * 14.0 + 2.1) + 0.010 * sin(wx * 25.0 + 0.3) + 0.016 * (nSoft - 0.5);
  float m2 = smoothstep(can2 - 0.005, can2 + 0.005, wy);
  float3 canCol2 = mix(mix(C_SAKURA_MID, C_SAKURA_FAR, 0.55), mix(C_SAKURA_MID, C_SAKURA_DEEP, 0.45), smoothstep(0.90, 0.99, wy));
  canCol2 *= 0.78 + 0.32 * nFine;
  canCol2 += C_SUN_GLOW * 0.09 * smoothstep(0.60, 0.92, nFine);
  col = mix(col, canCol2 * treeTint, m2 * 0.95);

  float can3 = 0.952 + 0.014 * sin(wx * 18.0 + 0.9) + 0.010 * sin(wx * 31.0 + 1.9) + 0.012 * (nSoft - 0.5);
  float m3 = smoothstep(can3 - 0.005, can3 + 0.005, wy);
  float3 canCol3 = mix(mix(C_SAKURA_MID, C_SAKURA_DEEP, 0.42), C_SAKURA_DEEP, smoothstep(0.95, 1.0, wy));
  canCol3 *= 0.68 + 0.44 * nFine;
  col = mix(col, canCol3 * treeTint, m3 * 0.96);

  float2 gq = floor(float2(wx * 150.0, wy * 135.0));
  float glint = step(0.972, hash21(gq));
  float glintMask = smoothstep(0.835, 0.88, wy);
  col += mix(float3(1.0, 0.96, 0.98), float3(1.0, 0.80, 0.70), evening * 0.5) * glint * glintMask * 0.20;

  // glass: soft diagonal reflections + inner shading + sun spill bloom
  float gl = smoothstep(0.92, 1.0, sin((wx * 0.55 + wy) * 15.0 + t * 0.10)) * 0.055 * (1.0 - wy * 0.35);
  gl += smoothstep(0.96, 1.0, sin((wx * 0.42 + wy) * 22.0 - t * 0.07 + 1.4)) * 0.035;
  col += float3(1.0, 0.98, 0.94) * gl;
  float edge = smoothstep(0.0, 0.05, wx) * (1.0 - smoothstep(0.95, 1.0, wx)) * smoothstep(0.0, 0.05, wy) * (1.0 - smoothstep(0.95, 1.0, wy));
  col *= 0.86 + 0.14 * edge;
  float spill = max(0.0, 1.0 - length(float2(wx - 0.15, wy - 0.9)) * 1.1);
  col += sunTint * 0.06 * spill * spill * (1.0 - evening * 0.5);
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

  // wall: cream left (window side) → dusty rose right (behind character, calmer/deeper)
  float3 wallCream = mix(C_CREAM_TOP, C_CREAM_MID, smoothstep(0.0, 0.50, uv.y));
  wallCream = mix(wallCream, C_WALL_WARM, smoothstep(0.48, 0.95, uv.y));
  float wdist = length((uv - float2(0.30, 0.30)) * float2(aspect, 1.0));
  float w2 = wdist * wdist;
  float sunFall = 1.0 / (1.0 + 3.0 * w2 + 4.5 * w2 * w2);
  float3 sunDay = mix(C_SUN_GLOW, float3(1.0, 0.60, 0.42), evening);
  wallCream += sunDay * 0.12 * sunFall * mix(1.0, 0.40, evening);
  // plaster micro-texture + linen weave + subtle wallpaper stripes
  float plaster = vnoise1(uv.x * 27.0 + uv.y * 9.0);
  wallCream *= 0.982 + 0.036 * plaster;
  float stripe = abs(fract(uv.x * 30.23944) * 2.0 - 1.0);
  wallCream *= 1.0 - 0.010 * stripe;
  wallCream += C_SUN_GLOW * 0.035 * smoothstep(0.45, 0.72, uv.y) * (1.0 - smoothstep(0.70, 0.78, uv.y));

  float3 wallRose = mix(C_WALL_ROSE, C_WALL_ROSE_DEEP, smoothstep(0.02, 0.78, uv.y));
  wallRose *= 0.958 + 0.056 * vnoise1(uv.x * 13.0 - uv.y * 8.0 + 2.0);
  float roseMix = smoothstep(0.545, 0.715, uv.x + 0.02 * sin(uv.y * 3.2 + 0.4));
  if (roseMix > 0.001) {
    float p1 = abs(fract((uv.x * 120.0 + uv.y * 70.0) * 0.15915494) * 2.0 - 1.0);
    float p2 = abs(fract((uv.x * 120.0 - uv.y * 70.0) * 0.15915494) * 2.0 - 1.0);
    float pat = (1.0 - p1) * (1.0 - p2);
    wallRose *= 1.0 - 0.024 * pat;
    float2 cell = float2(uv.x * 120.0 + uv.y * 70.0, uv.x * 120.0 - uv.y * 70.0) * 0.15915494;
    float2 fr = abs(fract(cell) - 0.5);
    float rosette = 1.0 - smoothstep(0.05, 0.10, length(fr));
    wallRose = mix(wallRose, mix(C_CREAM_TOP, C_WALL_ROSE, 0.35), rosette * 0.13);
  }
  // right wall falls into soft ambient shadow — frames the character, adds depth
  float rightShade = smoothstep(0.60, 1.02, uv.x) * 0.85 + smoothstep(0.30, 0.95, uv.y) * 0.15;
  wallRose = mix(wallRose, C_WALL_SHADOW, clamp(rightShade * 0.42, 0.0, 0.55));

  float3 col = mix(wallCream, wallRose, roseMix);
  col *= 1.0 - 0.055 * (1.0 - smoothstep(0.0, 0.10, uv.y));

  // window opening
  float inWin = smoothstep(0.068, 0.072, uv.x) * (1.0 - smoothstep(0.568, 0.572, uv.x))
              * smoothstep(0.088, 0.092, uv.y) * (1.0 - smoothstep(0.583, 0.587, uv.y));
  // warm light wrap / bloom around the window glass
  float2 wc = (uv - float2(0.32, 0.335)) * float2(aspect, 1.0);
  float winBloom = exp(-dot(wc, wc) * 9.0) * 0.10 + exp(-dot(wc, wc) * 2.6) * 0.045;
  col += sunDay * winBloom * mix(1.0, 0.5, evening);
  if (inWin > 0.001) {
    col = mix(col, windowSky(uv, t, aspect, evening, octScale, work), inWin);
  }

  // sunlight shafts crossing the room from the window (4 soft beams with dust modulation)
  {
    float2 origin = float2(0.31, 0.27);
    float2 dir = normalize(float2(0.58, 0.81));
    float2 nrm = float2(-dir.y, dir.x);
    float2 rel = uv - origin;
    float along = dot(rel, dir);
    float across = dot(rel, nrm);
    if (along > 0.0 && along < 1.08 && inWin < 0.999) {
      float k0 = across - 0.015; float beam = exp(-k0 * k0 / 0.007225) * 1.0;
      float k1 = across + 0.115; beam += exp(-k1 * k1 / 0.002304) * 0.62;
      float k2 = across - 0.150; beam += exp(-k2 * k2 / 0.001600) * 0.48;
      float alongMask = smoothstep(0.0, 0.09, along) * (1.0 - smoothstep(0.66, 1.02, along));
      float dustNoise = 0.74 + 0.26 * vnoise1(across * 42.0 + t * 0.22);
      float shimmer = 0.86 + 0.14 * sin(along * 17.0 - t * 0.45 + across * 12.0) * sin(t * 0.21 + along * 4.0);
      float shaft = beam * alongMask * shimmer * dustNoise * (1.0 - inWin);
      float3 shaftCol = mix(C_SUN_GLOW, float3(1.0, 0.62, 0.44), evening * 0.6);
      col += shaftCol * shaft * (0.155 + 0.022 * work) * mix(1.0, 0.58, evening);
    }
  }

  // warm floor-lamp glow (breathing) — only within the lamp's halo
  {
    float2 lc = float2(0.945, 0.315);
    float2 ld = (uv - lc) * float2(aspect, 1.0);
    float d = length(ld);
    if (d < 0.58) {
      float breath = 1.0 + 0.04 * sin(6.2831853 * t / 5.2 + 0.6);
      float lampGain = breath * mix(1.0, 1.25, evening) * (1.0 + 0.04 * work);
      float g1 = d / 0.048, g2 = d / 0.17, g3 = d / 0.42;
      float glow = exp(-g1 * g1 * 1.6) * 0.60
                 + exp(-g2 * g2 * 1.6) * 0.30
                 + exp(-g3 * g3 * 1.6) * 0.12;
      col += mix(C_LAMP_GLOW, C_LAMP_WARM, 0.28) * glow * lampGain;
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

// ---------- sprite quads (baked textures, optional sway / blink, parallax) ----------
struct SpriteUniforms {
  float4 rect;   // x, y, w, h (uv)
  float4 params; // x depth, y brightness, z unused, w unused
  float4 motion; // x period, y phase, z swayAmpPx@1000H, w mode (0 none, 1 bottom sway, 3 top sway, 5 blink)
};

struct SpriteOut {
  float4 position [[position]];
  float2 uv;
  float flag;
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
  if (S.motion.w > 0.5 && S.motion.w < 4.5) {
    float mask = (S.motion.w > 2.5) ? (1.0 - smoothstep(0.08, 0.86, ly)) : smoothstep(0.10, 0.94, ly);
    float w = sin(6.2831853 * t / period + S.motion.y + ly * 1.7);
    swayX = amp * w * mask;
  }
  float flag = 1.0;
  bool breatheMode = S.motion.w > 5.5;
  if (S.motion.w > 4.5 && S.motion.w < 5.5) {
    // blink overlay: visible only in a short window each cycle
    float ph = fract(t / period + S.motion.y) * period;
    flag = (ph < 0.16) ? 1.0 : 0.0;
  }
  if (breatheMode) {
    // sleeping cat: gentle breathing scale anchored at bottom + slow tail-tip sway near the lower edge
    swayX = amp * 0.6 * sin(6.2831853 * t / (period * 1.9) + S.motion.y + ly * 2.2) * smoothstep(0.30, 1.0, ly);
  }
  float2 local = float2(lx, ly);
  if (breatheMode) {
    float bw = sin(6.2831853 * t / period + S.motion.y);
    local.y = 1.0 - (1.0 - local.y) * (1.0 + 0.024 * bw);
    local.x = 0.5 + (local.x - 0.5) * (1.0 + 0.010 * bw);
  }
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
  out.flag = flag;
  return out;
}

fragment float4 spriteFragment(SpriteOut in [[stage_in]],
                              texture2d<float> tex [[texture(0)]],
                              sampler samp [[sampler(0)]],
                              constant SceneUniforms& U [[buffer(1)]]) {
  if (in.flag < 0.5) {
    return float4(0.0, 0.0, 0.0, 0.0);
  }
  float4 c = tex.sample(samp, in.uv);
  c.rgb *= U.state2.w;
  c.rgb = gradeScene(clamp(c.rgb, 0.0, 1.0), U);
  // illustrated-scene time-of-day tint for overlay sprites (cat): dusk warms, night cools/dims.
  // procedural path passes cam.x = cam.y = 0 so this is a no-op there.
  float wD = clamp(U.cam.x, 0.0, 1.0);
  float wN = clamp(U.cam.y, 0.0, 1.0);
  if (wD + wN > 0.001) {
    float3 tint = mix(float3(1.0), float3(1.0, 0.82, 0.70), min(1.0, wD));
    tint = mix(tint, float3(0.60, 0.54, 0.66), min(1.0, wN));
    c.rgb *= tint;
  }
  return float4(clamp(c.rgb, 0.0, 1.0), c.a);
}

// ---------- stage decals over floor: sun patch / rug / shadow / pool / rim / reflection / steam / ripple ----------
fragment float4 stageDecalStudy(VertexOut in [[stage_in]], constant SceneUniforms& U [[buffer(0)]]) {
  float2 uv = in.uv;
  float t = U.time;
  float aspect = U.aspect;
  float ax = U.anchor.x;
  float ay = U.anchor.y;
  if (uv.y < 0.54) return float4(0.0);

  float dim = U.state2.w;
  float3 rgb = float3(0.0);
  float3 add = float3(0.0);
  float a = 0.0;

  // window-pane sunlight patch on the floor (skewed along the beams, with muntin shadows)
  if (uv.y > 0.70 && uv.x < 0.60) {
    // window-pane sunlight patch on the floor (skewed along the beams, with muntin shadows)
    {
      float py = uv.y - 0.852;
      float px = (uv.x - 0.280) - py * 0.55;
      float box = (1.0 - smoothstep(0.145, 0.175, abs(px))) * (1.0 - smoothstep(0.058, 0.074, abs(py)));
      float barX = 1.0 - smoothstep(0.004, 0.009, abs(px + 0.012));
      float barY = 1.0 - smoothstep(0.003, 0.007, abs(py - 0.002));
      float panes = clamp(box - 0.85 * max(barX * box, barY * box), 0.0, 1.0);
      float dapple = 0.80 + 0.20 * (vnoise1(px * 30.0 + py * 21.0) * vnoise1(px * 17.0 - py * 26.0 + 3.0));
      float shimmer = 0.88 + 0.12 * sin(t * 0.4 + uv.x * 16.0 + uv.y * 9.0);
      float3 patchCol = mix(C_SUN_GLOW, float3(1.0, 0.64, 0.44), U.state0.w * 0.6);
      add += patchCol * panes * dapple * shimmer * 0.30 * mix(1.0, 0.48, U.state0.w) * dim;
      add += patchCol * box * 0.050 * dim;
    }


  }

  if (abs(uv.x - ax) < 0.38) {
    // round pastel rug under the character (cream base, lavender field, mint dots, peach border, scallops)
    float2 rc = float2(ax, ay + 0.008);
    float2 dr = (uv - rc) / float2(0.205, 0.062);
    float rd = length(dr);
    float ang = atan2(dr.y, dr.x);
    float rugMask = 1.0 - smoothstep(0.955, 1.0, rd);
    float shadowO = (1.0 - smoothstep(0.985, 1.11, rd)) * (1.0 - rugMask) * 0.15;
    float shadowO2 = (1.0 - smoothstep(0.97, 1.04, rd)) * (1.0 - rugMask) * 0.10;
    if (shadowO + shadowO2 > 0.001) {
      rgb = C_STAGE_SHADOW;
      a = clamp(shadowO + shadowO2, 0.0, 0.24);
    }
    if (rugMask > 0.001) {
      float3 rug = C_RUG_CREAM;
      float inner = 1.0 - smoothstep(0.54, 0.60, rd);
      float3 lav = mix(mix(C_RUG_LAVENDER, C_RUG_CREAM, 0.30), C_RUG_LAVENDER, smoothstep(0.0, 0.55, rd));
      rug = mix(rug, lav, inner);
      // fine woven rings + radial weave shimmer
      rug *= 1.0 - 0.020 * (0.5 + 0.5 * sin(rd * 58.0)) - 0.010 * (0.5 + 0.5 * sin(ang * 96.0 + rd * 16.0));
      // inner cream dots ring inside lavender field
      float dotIn = smoothstep(0.55, 0.85, cos(ang * 20.0)) * smoothstep(0.40, 0.44, rd) * (1.0 - smoothstep(0.49, 0.53, rd));
      rug = mix(rug, C_RUG_CREAM, dotIn * 0.42);
      float ring = smoothstep(0.56, 0.59, rd) * (1.0 - smoothstep(0.66, 0.69, rd));
      rug = mix(rug, C_RUG_PEACH, ring * 0.55);
      float dots = smoothstep(0.55, 0.85, sin(ang * 16.0) * 0.5 + 0.5);
      float dotBand = smoothstep(0.70, 0.73, rd) * (1.0 - smoothstep(0.80, 0.83, rd));
      rug = mix(rug, C_RUG_MINT, dots * dotBand * 0.55);
      float border = smoothstep(0.855, 0.885, rd) * (1.0 - smoothstep(0.935, 0.96, rd));
      rug = mix(rug, C_RUG_PEACH, border * 0.94);
      // stitched dashes on the border
      float stitch = smoothstep(0.70, 0.95, cos(ang * 60.0)) * smoothstep(0.885, 0.895, rd) * (1.0 - smoothstep(0.915, 0.93, rd));
      rug = mix(rug, C_RUG_CREAM, stitch * 0.55);
      float rimR = smoothstep(0.962, 0.982, rd) * (1.0 - smoothstep(0.992, 1.0, rd));
      rug = mix(rug, C_RUG_CREAM, rimR * 0.85);
      float scallop = smoothstep(0.55, 0.90, cos(ang * 28.0)) * smoothstep(0.895, 0.915, rd) * (1.0 - smoothstep(0.94, 0.955, rd));
      rug = mix(rug, C_RUG_CREAM, scallop * 0.55);
      rug *= 0.95 + 0.07 * (1.0 - smoothstep(0.0, 0.9, rd)) - 0.035 * dr.y;
      rgb = mix(rgb, rug * dim, rugMask);
      a = max(a, rugMask * 0.94);
    }

    // contact shadow + light pool + back rim + foot reflection
    float pulse = 1.0 + 0.35 * U.state0.y * (0.5 - 0.5 * cos(6.2831853 * t / 1.2));
    float poolBreath = 1.0 + 0.12 * sin(6.2831853 * t / 11.0);
    float poolGain = poolBreath * pulse * mix(1.0, 0.88, U.state0.z) * mix(1.0, 1.06, U.state1.w);

    float2 ds = (uv - float2(ax, ay)) / float2(0.095, 0.016);
    float contact = clamp(exp(-dot(ds, ds) * 1.7) * 0.42 + exp(-dot(ds, ds) * 0.6) * 0.10, 0.0, 0.55);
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
    rimG *= (1.0 - smoothstep(0.72, 0.84, uv.y)) * smoothstep(0.54, 0.68, uv.y);
    add += C_STAGE_RIM * rimG;

    if (uv.y > ay - 0.004 && uv.y < ay + 0.075) {
      float ry = clamp((uv.y - ay) / 0.075, 0.0, 1.0);
      float rx = (uv.x - ax) / 0.085;
      float tear = 0.55 + 0.45 * sin(uv.x * 90.0 + t * 1.0) * sin(uv.x * 37.0 - t * 0.6);
      float refl = exp(-rx * rx * 2.4) * (1.0 - ry) * (1.0 - ry) * tear;
      add += C_STAGE_REFL * (0.09 * refl * poolGain * dim);
    }


  }

  // teacup steam (four soft S-curved wisps rising from the cup on the low table) — bbox limited
  if (uv.x > 0.14 && uv.x < 0.27 && uv.y > 0.64 && uv.y < 0.82) {
    for (int i = 0; i < 4; i++) {
      float fi = float(i);
      float rise = fract(t / 6.5 + fi * 0.25);
      float sx = 0.198 + (fi - 1.5) * 0.0055 + 0.0075 * sin(rise * 6.5 + fi * 1.7 + t * 0.30);
      float sy = 0.782 - rise * 0.095;
      float w = 0.0032 + rise * 0.0085;
      float dx = (uv.x - sx) / w;
      float dy = (uv.y - sy) / 0.011;
      float wisp = exp(-dx * dx * 1.5) * exp(-dy * dy * 1.5);
      float env = smoothstep(0.0, 0.10, rise) * pow(max(0.0, 1.0 - rise), 1.35);
      add += mix(C_CURTAIN, C_MIST_WARM, 0.5) * (wisp * env * 0.26 * dim);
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
  float kind;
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
    rot = t * mix(0.35, 0.75, hash11(seed * 9.1)) + phase;
    col = float3(1.0, 0.73, 0.82);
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
  out.kind = kind;
  return out;
}

fragment float4 particleFragment(ParticleOut in [[stage_in]]) {
  float2 p = in.local;
  if (in.rot != 0.0) {
    float c = cos(in.rot);
    float s = sin(in.rot);
    p = float2(p.x * c - p.y * s, p.x * s + p.y * c);
  }
  if (in.kind > 0.5 && in.kind < 1.5) {
    // sakura petal: rounded petal with a soft notch at the tip
    p.x /= 0.62;
    float r = length(p);
    float a = smoothstep(1.0, 0.22, r);
    a *= a;
    float notch = smoothstep(0.52, 0.98, p.y) * (1.0 - smoothstep(0.0, 0.24, abs(p.x)));
    a *= 1.0 - 0.55 * notch;
    float3 petal = mix(in.color.rgb, float3(1.0, 0.94, 0.96), 0.30 * (1.0 - smoothstep(0.0, 0.8, r)));
    return float4(petal * a, in.color.a * a);
  } else if (in.kind > 1.5) {
    // sparkle: soft four-point star
    float2 q = abs(p);
    float diamond = max(0.0, 1.0 - (q.x + q.y) * 1.15);
    float cross = max(0.0, 1.0 - min(q.x, q.y) * 6.0) * max(0.0, 1.0 - (q.x + q.y) * 0.85);
    float a = clamp(diamond * diamond * 1.4 + cross * 0.85, 0.0, 1.0);
    a *= a;
    return float4(in.color.rgb * a, in.color.a * a);
  }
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
  dim += 0.10 * smoothstep(0.40, 0.95, length(dv));
  dim = clamp(dim, 0.0, 0.9);
  float factor = 1.0 - dim;
  // single per-pixel hash drives 8fps-quantized grain (S0 only) and dither
  float tt = floor(U.time * 8.0);
  float n = hash21(in.position.xy + float2(tt * 17.0, 3.1));
  if (U.cam.w > 0.5) {
    factor *= 1.0 + (n - 0.5) * 0.022;
  }
  factor += (n - 0.5) / 255.0;
  factor = clamp(factor, 0.0, 1.1);
  return float4(factor, factor, factor, 1.0);
}

// ---------- illustrated background (AI-painted scene + living light layers) ----------
static inline float2 illustratedUVP(float2 uv, float t) {
  // gentle breathing zoom + slow camera drift; keeps painted detail crisp
  float2 c = float2(0.5, 0.52);
  float zoom = 1.0 + 0.005 * sin(6.2831853 * t / 27.0);
  float2 p = c + (uv - c) / zoom;
  p += float2(0.0030 * sin(6.2831853 * t / 48.0), 0.0022 * sin(6.2831853 * t / 36.0));
  // swaying sheer curtains: local horizontal warp of the painted curtain zones
  float y = uv.y;
  float2 cr = (uv - float2(0.635, 0.42)) / float2(0.105, 0.38);
  float mr = 1.0 - smoothstep(0.55, 1.0, length(cr));
  float2 cl = (uv - float2(0.035, 0.36)) / float2(0.080, 0.36);
  float ml = 1.0 - smoothstep(0.55, 1.0, length(cl));
  float curtainMask = max(mr, ml);
  float hang = smoothstep(0.04, 0.70, y);
  float sway = (0.0052 * sin(6.2831853 * t / 7.4 + y * 5.2) + 0.0022 * sin(6.2831853 * t / 3.9 + y * 9.0 + 1.3)) * curtainMask * hang;
  p.x += sway;
  return clamp(p, float2(0.001), float2(0.999));
}

fragment float4 sceneIllustrated(VertexOut in [[stage_in]],
                                 constant SceneUniforms& U [[buffer(0)]],
                                 texture2d<float> texAfternoon [[texture(0)]],
                                 texture2d<float> texDusk [[texture(1)]],
                                 texture2d<float> texNight [[texture(2)]],
                                 sampler samp [[sampler(0)]]) {
  float2 uv = in.uv;
  float t = U.time;
  float aspect = U.aspect;
  float wD = clamp(U.cam.x, 0.0, 1.0);
  float wN = clamp(U.cam.y, 0.0, 1.0);
  if (wD + wN > 1.0) { float s = 1.0 / (wD + wN); wD *= s; wN *= s; }
  float wA = clamp(1.0 - wD - wN, 0.0, 1.0);

  float2 p = illustratedUVP(uv, t);
  float3 col = texAfternoon.sample(samp, p).rgb * wA
             + texDusk.sample(samp, p).rgb * wD
             + texNight.sample(samp, p).rgb * wN;

  // drifting cloud light inside the window panes (soft moving light/shade)
  {
    float2 wq = float2((uv.x - 0.04) / 0.62, (uv.y - 0.02) / 0.52);
    float winMask = smoothstep(0.0, 0.05, wq.x) * (1.0 - smoothstep(0.93, 1.0, wq.x))
                  * smoothstep(0.0, 0.06, wq.y) * (1.0 - smoothstep(0.86, 1.0, wq.y));
    float drift = 0.5 + 0.5 * sin(6.2831853 * (uv.x * 1.6 - t * 0.014)) * sin(6.2831853 * (uv.y * 2.1 + 0.2));
    col *= 1.0 - 0.055 * winMask * drift * (wA + 0.5 * wD);
    col += float3(1.0, 0.93, 0.82) * 0.035 * winMask * smoothstep(0.35, 0.9, drift) * (wA + 0.6 * wD);
  }

  // sheer curtain light shimmer (fabric catching the sun)
  {
    float2 cr = (uv - float2(0.635, 0.42)) / float2(0.105, 0.38);
    float mr = 1.0 - smoothstep(0.50, 1.0, length(cr));
    float2 cl = (uv - float2(0.035, 0.36)) / float2(0.080, 0.36);
    float ml = 1.0 - smoothstep(0.50, 1.0, length(cl));
    float m = max(mr, ml);
    float shimmer = 0.5 + 0.5 * sin(6.2831853 * t / 6.3 + uv.y * 6.0 - uv.x * 4.0);
    col += float3(1.0, 0.96, 0.90) * (0.045 * m * shimmer * (wA + 0.65 * wD));
  }

  // soft sun shafts from the window sweeping across the room (afternoon & dusk)
  {
    float2 origin = float2(0.30, 0.20);
    float2 dir = normalize(float2(0.70, 0.72));
    float2 nrm = float2(-dir.y, dir.x);
    float2 rel = uv - origin;
    float along = dot(rel, dir);
    float across = dot(rel, nrm);
    float3 shaftCol = mix(float3(1.0, 0.88, 0.64), float3(1.0, 0.62, 0.36), wD * 0.85);
    float gain = wA * 0.105 + wD * 0.115 + wN * 0.030;
    if (along > -0.05 && along < 1.05) {
      float k0 = across - 0.010;
      float beam = exp(-k0 * k0 / 0.010) * 1.0;
      float k1 = across + 0.110;
      beam += exp(-k1 * k1 / 0.0036) * 0.60;
      float k2 = across - 0.135;
      beam += exp(-k2 * k2 / 0.0028) * 0.45;
      float alongMask = smoothstep(0.0, 0.12, along) * (1.0 - smoothstep(0.55, 1.0, along));
      float dust = 0.72 + 0.28 * vnoise1(across * 36.0 + t * 0.20);
      float shimmerS = 0.86 + 0.14 * sin(along * 15.0 - t * 0.42 + across * 11.0) * sin(t * 0.19 + along * 4.0);
      col += shaftCol * beam * alongMask * dust * shimmerS * gain;
    }
  }

  // floor-lamp halo breathing (right side)
  {
    float d = length((uv - float2(0.865, 0.495)) * float2(aspect, 1.0));
    if (d < 0.62) {
      float breath = 1.0 + 0.055 * sin(6.2831853 * t / 5.2 + 0.4);
      float g = exp(-(d * d) / (0.055 * 0.055)) * 0.55
              + exp(-(d * d) / (0.19 * 0.19)) * 0.26
              + exp(-(d * d) / (0.42 * 0.42)) * 0.10;
      float lampGain = breath * (0.10 * wA + 0.34 * wD + 0.42 * wN);
      col += float3(1.0, 0.80, 0.46) * g * lampGain;
    }
  }

  // fairy lights along the wall shelf: individual warm twinkle
  if (uv.x > 0.755 && uv.x < 1.0 && uv.y > 0.225 && uv.y < 0.315) {
    for (int i = 0; i < 7; i++) {
      float fi = float(i);
      float bu = 0.795 + fi * 0.0308;
      float bv = 0.262 - 0.0035 * sin(fi * 0.8 + 0.3) + 0.006 * sin(fi * 2.1);
      float2 bd = (uv - float2(bu, bv)) * float2(aspect, 1.0);
      float r2 = dot(bd, bd);
      float tw = 0.55 + 0.45 * sin(6.2831853 * t / (2.9 + fi * 0.41) + fi * 1.9);
      float glow = exp(-r2 / (0.010 * 0.010)) * tw + exp(-r2 / (0.040 * 0.040)) * 0.30 * tw;
      col += float3(1.0, 0.90, 0.62) * glow * (0.20 * wA + 0.42 * wD + 0.48 * wN);
    }
  }

  // wind-chime glint (tiny breathing sparkle)
  {
    float2 cd = (uv - float2(0.748, 0.345)) * float2(aspect, 1.0);
    float gl = exp(-dot(cd, cd) / (0.030 * 0.030)) * (0.5 + 0.5 * sin(6.2831853 * t / 4.6 + 1.1));
    col += float3(1.0, 0.97, 0.92) * gl * (0.05 * wA + 0.08 * wD + 0.10 * wN);
  }

  col *= U.state2.w;
  col = gradeScene(clamp(col, 0.0, 1.0), U);
  return float4(clamp(col, 0.0, 1.0), 1.0);
}

// ---------- illustrated stage decals: cat shadow / stage pool / floor shimmer / steam / ripple ----------
fragment float4 stageDecalIllustrated(VertexOut in [[stage_in]], constant SceneUniforms& U [[buffer(0)]]) {
  float2 uv = in.uv;
  float t = U.time;
  float aspect = U.aspect;
  float ax = U.anchor.x;
  float ay = U.anchor.y;
  if (uv.y < 0.54) return float4(0.0);
  float dim = U.state2.w;
  float wD = clamp(U.cam.x, 0.0, 1.0);
  float wN = clamp(U.cam.y, 0.0, 1.0);
  float wA = clamp(1.0 - wD - wN, 0.0, 1.0);

  float3 rgb = float3(0.0);
  float3 add = float3(0.0);
  float a = 0.0;

  // sleeping-cat contact shadow on the windowsill cushion (drawn before the cat sprite)
  {
    float2 qs = (uv - float2(0.399, 0.802)) / float2(0.072, 0.0105);
    float cs = exp(-dot(qs, qs) * 1.5) * 0.30;
    rgb = C_STAGE_SHADOW;
    a = cs;
  }

  if (abs(uv.x - ax) < 0.36) {
    float pulse = 1.0 + 0.35 * U.state0.y * (0.5 - 0.5 * cos(6.2831853 * t / 1.2));
    float poolBreath = 1.0 + 0.10 * sin(6.2831853 * t / 11.0);
    float poolGain = poolBreath * pulse * mix(1.0, 0.88, U.state0.z) * mix(1.0, 1.06, U.state1.w)
                   * (0.72 * wA + 0.86 * wD + 0.70 * wN);

    float2 ds = (uv - float2(ax, ay)) / float2(0.085, 0.015);
    float contact = clamp(exp(-dot(ds, ds) * 1.7) * 0.40 + exp(-dot(ds, ds) * 0.6) * 0.10, 0.0, 0.52);
    rgb = mix(rgb, C_STAGE_SHADOW, contact * 0.85);
    a = max(a, contact);

    float2 dp = (uv - float2(ax, ay - 0.008)) / float2(0.19, 0.044);
    float pool = exp(-dot(dp, dp) * 1.7);
    float3 poolCol = mix(float3(1.0, 0.86, 0.58), float3(1.0, 0.68, 0.36), wD * 0.8);
    poolCol = mix(poolCol, float3(0.86, 0.74, 0.66), wN * 0.75);
    add += poolCol * (0.17 * pool * poolGain * dim);
    add += C_STAGE_PEACH * (0.06 * pool * poolGain * dim);
    add += C_STAGE_TINT * (0.10 * U.state0.y * pool * pulse * dim);

    float2 dr2 = (uv - float2(ax, 0.60)) / float2(0.20, 0.30);
    float rimG = exp(-dot(dr2, dr2) * 1.7) * 0.13 * poolGain * dim;
    rimG *= (1.0 - smoothstep(0.72, 0.84, uv.y)) * smoothstep(0.54, 0.68, uv.y);
    add += C_STAGE_RIM * rimG;

    if (uv.y > ay - 0.004 && uv.y < ay + 0.072) {
      float ry = clamp((uv.y - ay) / 0.072, 0.0, 1.0);
      float rx = (uv.x - ax) / 0.082;
      float tear = 0.55 + 0.45 * sin(uv.x * 90.0 + t * 1.0) * sin(uv.x * 37.0 - t * 0.6);
      float refl = exp(-rx * rx * 2.4) * (1.0 - ry) * (1.0 - ry) * tear;
      add += C_STAGE_REFL * (0.075 * refl * poolGain * dim);
    }
  }

  // window sunlight pool on the wooden floor (animated shimmer, lower-left bay)
  if (uv.x > 0.10 && uv.x < 0.72 && uv.y > 0.80) {
    float2 fp = (uv - float2(0.42, 0.925)) / float2(0.28, 0.070);
    float fm = 1.0 - smoothstep(0.55, 1.0, length(fp));
    float sh = 0.72 + 0.28 * sin(t * 0.36 + uv.x * 17.0 + uv.y * 8.0) * sin(t * 0.17 + uv.x * 6.0);
    float3 sunC = mix(float3(1.0, 0.88, 0.62), float3(1.0, 0.62, 0.38), wD * 0.8);
    add += sunC * (fm * sh * 0.050 * (0.85 * wA + 0.8 * wD + 0.10 * wN) * dim);
  }

  // teacup steam rising from the low table (soft S-curved wisps; dusk/night art already has painted steam)
  if (uv.x > 0.045 && uv.x < 0.175 && uv.y > 0.60 && uv.y < 0.815) {
    float steamGain = mix(1.0, 0.45, max(wD, wN));
    for (int i = 0; i < 4; i++) {
      float fi = float(i);
      float rise = fract(t / 6.5 + fi * 0.25);
      float sx = 0.106 + (fi - 1.5) * 0.0048 + 0.0068 * sin(rise * 6.5 + fi * 1.7 + t * 0.30);
      float sy = 0.792 - rise * 0.105;
      float w = 0.0030 + rise * 0.0082;
      float dx = (uv.x - sx) / w;
      float dy = (uv.y - sy) / 0.012;
      float wisp = exp(-dx * dx * 1.5) * exp(-dy * dy * 1.5);
      float env = smoothstep(0.0, 0.10, rise) * pow(max(0.0, 1.0 - rise), 1.35);
      add += mix(C_CURTAIN, C_MIST_WARM, 0.5) * (wisp * env * 0.30 * steamGain * dim);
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
"""#
}
