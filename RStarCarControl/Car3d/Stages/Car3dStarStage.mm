// t79：夜·星河（nightLake）— 银河星夜 + 远山剪影 + 深色泥土路面 + 16000/9200 主辅轮廓灯
// 源码对齐：D:\RSTAR\javabuild\src\com\doubao\carlight\Car3dStarStage.java
#import "Car3dStageCommon.h"

#include <cmath>
#include <cstdlib>
#include <cstring>
#include <vector>

namespace rstar3d {
namespace stages {
namespace star {

using filament::LightManager;
using filament::math::float3;

static float lerpF(float a, float b, float t) { return a + (b - a) * t; }

static float smooth01(float x) {
    if (x < 0.0f) x = 0.0f;
    if (x > 1.0f) x = 1.0f;
    return x * x * (3.0f - 2.0f * x);
}

static uint8_t clamp8F(float v) {
    return (uint8_t)(v < 0.0f ? 0.0f : (v > 255.0f ? 255.0f : v + 0.5f));
}

struct RngJava {
    uint64_t seed;
    explicit RngJava(uint64_t s) : seed((s ^ 0x5DEECE66DULL) & ((1ULL << 48) - 1)) {}
    uint32_t nextBits(int bits) {
        seed = (seed * 0x5DEECE66DULL + 11ULL) & ((1ULL << 48) - 1);
        return (uint32_t)(seed >> (48 - bits));
    }
    float nextFloat() { return (float)nextBits(24) / (float)(1 << 24); }
    int nextInt(int bound) { return bound > 0 ? (int)(nextBits(31) % (uint32_t)bound) : 0; }
};

// 在 RGBA 缓冲（像素第 0 行 = UV.v = 0 = 图片顶部）按线性 alpha over 混合画一个像素
static inline void overPx(uint8_t* buf, int W, int H, int x, int y, float r, float g, float b, float a) {
    if (x < 0 || y < 0 || x >= W || y >= H || a <= 0.001f) return;
    if (a > 1.0f) a = 1.0f;
    size_t o = ((size_t)y * W + x) * 4;
    float inv = 1.0f - a;
    // 当 buf 为不透明背景（alpha=255）时直接线性颜色 over 混合
    buf[o]     = (uint8_t)(r * a + buf[o] * inv + 0.5f);
    buf[o + 1] = (uint8_t)(g * a + buf[o + 1] * inv + 0.5f);
    buf[o + 2] = (uint8_t)(b * a + buf[o + 2] * inv + 0.5f);
}

static void radialGlowCPU(uint8_t* buf, int W, int H, float cx, float cy, float rad,
                          float r0, float g0, float b0, float a0,
                          float r1, float g1, float b1, float a1, float midStop) {
    if (rad <= 0.2f) return;
    int x0 = std::max(0, (int)floorf(cx - rad)), x1 = std::min(W - 1, (int)ceilf(cx + rad));
    int y0 = std::max(0, (int)floorf(cy - rad)), y1 = std::min(H - 1, (int)ceilf(cy + rad));
    float invR = 1.0f / rad;
    for (int y = y0; y <= y1; ++y) {
        float dy = (y + 0.5f) - cy;
        for (int x = x0; x <= x1; ++x) {
            float dx = (x + 0.5f) - cx;
            float t = sqrtf(dx * dx + dy * dy) * invR;
            if (t >= 1.0f) continue;
            float r, g, b, a;
            if (t <= midStop) {
                float f = (midStop > 1e-4f) ? (t / midStop) : 1.0f;
                r = lerpF(r0, r1, f); g = lerpF(g0, g1, f); b = lerpF(b0, b1, f); a = lerpF(a0, a1, f);
            } else {
                float f = (1.0f - midStop) > 1e-4f ? ((t - midStop) / (1.0f - midStop)) : 1.0f;
                r = lerpF(r1, 0.0f, f * 0.0f); g = lerpF(g1, 0.0f, 0.0f); b = lerpF(b1, 0.0f, 0.0f);
                a = lerpF(a1, 0.0f, f);
            }
            overPx(buf, W, H, x, y, r, g, b, a);
        }
    }
}

static float hash2F(int x, int y, int seed) {
    int32_t n = x * 374761393 + y * 668265263 + seed * 1442695041;
    n = (int32_t)((uint32_t)(n ^ (n >> 13)) * 1274126177u);
    n = n ^ (n >> 16);
    return (float)(n & 0xFFFFFF) / (float)0xFFFFFF;
}

static float noise2F(float x, float y, int periodX, int periodY, int seed) {
    int xi = (int)floorf(x), yi = (int)floorf(y);
    float fx = x - xi, fy = y - yi;
    fx = fx * fx * (3.0f - 2.0f * fx);
    fy = fy * fy * (3.0f - 2.0f * fy);
    int x0 = ((xi % periodX) + periodX) % periodX, x1 = (x0 + 1) % periodX;
    int y0 = ((yi % periodY) + periodY) % periodY, y1 = (y0 + 1) % periodY;
    float a = hash2F(x0, y0, seed), b = hash2F(x1, y0, seed);
    float c = hash2F(x0, y1, seed), d = hash2F(x1, y1, seed);
    return lerpF(lerpF(a, b, fx), lerpF(c, d, fx), fy);
}

static Texture* makeSoilTextureLocal(const StageContext& ctx) {
    const int W = 256, H = 256;
    void* raw = malloc((size_t)W * H * 4);
    if (!raw) return nullptr;
    uint8_t* out = (uint8_t*)raw;
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            float n1 = noise2F(x / 64.0f, y / 64.0f, 64, 64, 11);
            float n2 = noise2F(x / 16.0f, y / 16.0f, 16, 16, 23);
            float n3 = noise2F(x / 4.0f, y / 4.0f, 4, 4, 37);
            float h = n1 * 0.50f + n2 * 0.32f + n3 * 0.18f;
            float grain = (float)(((x * 73856093ULL ^ y * 19349663ULL) & 255ULL)) / 255.0f;
            float v = 34.0f + h * 34.0f + grain * 8.0f;
            float r = v * 1.10f, g = v * 0.98f, b = v * 0.86f;
            if (h > 0.78f && grain > 0.55f) {
                r *= 1.45f; g *= 1.42f; b *= 1.36f;
            }
            size_t o = ((size_t)y * W + x) * 4;
            out[o] = clamp8F(r); out[o + 1] = clamp8F(g); out[o + 2] = clamp8F(b); out[o + 3] = 255;
        }
    }
    return uploadRgba8Pixels(ctx, W, H, raw, true, true, false);
}

static void drawRidgeCPU(uint8_t* buf, int W, int H, float baseY, float amp, uint32_t rgb, float phase, float freq) {
    // Java drawRidge 计算每个 x 的山脊顶 y，填充 y..H*0.510f（下方由山脚薄雾覆盖）
    float r = (float)((rgb >> 16) & 0xFF), g = (float)((rgb >> 8) & 0xFF), b = (float)(rgb & 0xFF);
    int bottomY = (int)(H * 0.510f);
    for (int x = 0; x < W; ++x) {
        float u = (float)x / (float)W;
        float ang = u * (float)(3.14159265358979323846 * 4.0);
        float wave = sinf(ang * freq + phase) * 0.50f
                   + sinf(ang * freq * 2.1f + phase * 1.7f) * 0.28f
                   + sinf(ang * freq * 0.45f + 0.8f) * 0.34f;
        float ridge = std::max(0.10f, 0.45f + 0.55f * fabsf(wave));
        int topY = (int)(H * baseY - amp * H * ridge);
        for (int y = std::max(0, topY); y <= std::min(H - 1, bottomY); ++y) {
            overPx(buf, W, H, x, y, r, g, b, 1.0f);
        }
    }
}

Texture* makeNightSkyTexture(const StageContext& ctx) {
    const int W = 2048, H = 1024;
    void* raw = malloc((size_t)W * H * 4);
    if (!raw) return nullptr;
    uint8_t* buf = (uint8_t*)raw;
    memset(buf, 0, (size_t)W * H * 4);

    // 1. 12 色垂直渐变（严格对应 Java stops & positions）
    const uint32_t stops[12] = {
        0x000003, 0x010306, 0x02060C, 0x030B16, 0x061420, 0x172A38,
        0x566B76, 0x8C9CA4, 0x101A22, 0x0C0D0D, 0x080909, 0x050606
    };
    const float pos[12] = {0.0f, 0.10f, 0.22f, 0.32f, 0.40f, 0.455f, 0.485f, 0.496f, 0.500f, 0.53f, 0.72f, 1.0f};
    for (int y = 0; y < H; ++y) {
        float t = ((float)y + 0.5f) / H;
        int seg = 0;
        while (seg < 10 && t > pos[seg + 1]) ++seg;
        float span = pos[seg + 1] - pos[seg];
        float f = span > 1e-6f ? (t - pos[seg]) / span : 0.0f;
        f = std::min(1.0f, std::max(0.0f, f));
        float r = lerpF((float)((stops[seg] >> 16) & 0xFF), (float)((stops[seg + 1] >> 16) & 0xFF), f);
        float g = lerpF((float)((stops[seg] >> 8) & 0xFF), (float)((stops[seg + 1] >> 8) & 0xFF), f);
        float b = lerpF((float)(stops[seg] & 0xFF), (float)(stops[seg + 1] & 0xFF), f);
        for (int x = 0; x < W; ++x) {
            size_t o = ((size_t)y * W + x) * 4;
            buf[o] = clamp8F(r); buf[o + 1] = clamp8F(g); buf[o + 2] = clamp8F(b); buf[o + 3] = 255;
        }
    }

    // 2. 地平线淡淡的冷白天光径向光晕（横向椭圆近似：限 y 在 [0.34H, 0.53H] 区域叠加）
    radialGlowCPU(buf, W, H, W * 0.50f, H * 0.492f, W * 0.32f,
                  169.0f, 180.0f, 188.0f, 0x20 / 255.0f,
                  143.0f, 157.0f, 168.0f, 0x0C / 255.0f, 0.45f);

    RngJava rnd(20261217ULL);

    // 3. 银河光雾 320 团
    const int mistN = 320;
    for (int i = 0; i < mistN; i++) {
        float t = i / (float)(mistN - 1);
        float curve = sinf(t * (float)3.14159265358979323846);
        float x = lerpF(W * 0.83f, W * 0.24f, t) + (rnd.nextFloat() - 0.5f) * W * 0.045f;
        float y = lerpF(H * 0.035f, H * 0.435f, t) - curve * H * 0.042f + (rnd.nextFloat() - 0.5f) * H * 0.040f;
        float rad = (24.0f + rnd.nextFloat() * 44.0f) * (H / 1024.0f);
        float alpha = (float)(5 + rnd.nextInt(12)) / 255.0f;
        int pick = rnd.nextInt(4);
        uint32_t rgb = (pick == 0) ? 0xB9A6D8 : ((pick % 2 == 0) ? 0x9FB6EE : 0xCFDDFF);
        float r = (float)((rgb >> 16) & 0xFF), g = (float)((rgb >> 8) & 0xFF), b = (float)(rgb & 0xFF);
        radialGlowCPU(buf, W, H, x, y, rad, r, g, b, alpha, r, g, b, alpha / 3.0f, 0.5f);
    }

    // 4. 银河核心亮团 5 个
    for (int i = 0; i < 5; i++) {
        float cx = W * (0.60f + i * 0.040f);
        float cy = H * (0.145f - i * 0.016f);
        float rad = (105.0f - i * 15.0f) * (H / 1024.0f);
        radialGlowCPU(buf, W, H, cx, cy, rad, 242.0f, 230.0f, 255.0f, 0x40 / 255.0f, 158.0f, 178.0f, 240.0f, 0x1C / 255.0f, 0.45f);
    }

    // 5. 暗尘带 60 团（深色压暗）
    for (int i = 0; i < 60; i++) {
        float t = i / 60.0f;
        float curve = sinf(t * (float)3.14159265358979323846);
        float x = lerpF(W * 0.80f, W * 0.27f, t) + (rnd.nextFloat() - 0.5f) * W * 0.03f;
        float y = lerpF(H * 0.06f, H * 0.40f, t) - curve * H * 0.030f + H * 0.022f + (rnd.nextFloat() - 0.5f) * H * 0.014f;
        float rad = (22.0f + rnd.nextFloat() * 34.0f) * (H / 1024.0f);
        radialGlowCPU(buf, W, H, x, y, rad, 3.0f, 6.0f, 12.0f, 0x24 / 255.0f, 3.0f, 6.0f, 12.0f, 0x10 / 255.0f, 0.5f);
    }

    // 6. 星点 1250 颗（柔和径向小光晕）
    for (int i = 0; i < 1250; i++) {
        float u = rnd.nextFloat();
        float vv = powf(rnd.nextFloat(), 1.15f) * 0.465f;
        float x = u * W, y = vv * H;
        float depth = vv / 0.465f;
        float fade = 1.0f - depth * 0.50f;
        int tint = rnd.nextInt(5);
        uint32_t rgb = (tint == 0) ? 0xC9DAFF : ((tint == 1) ? 0xE8EFFF : 0xFFFFFF);
        float rad = (0.20f + rnd.nextFloat() * 0.26f) * (W / 2048.0f);
        float al = ((115.0f + rnd.nextFloat() * 140.0f) * fade) / 255.0f;
        if (rnd.nextFloat() < 0.12f) rad *= 1.45f;
        // 放大 4 倍绘制半径以保证在 2048px 宽图上清晰可见，不亚像素丢失
        float drawRad = std::max(2.2f, rad * 4.2f);
        float r = (float)((rgb >> 16) & 0xFF), g = (float)((rgb >> 8) & 0xFF), b = (float)(rgb & 0xFF);
        radialGlowCPU(buf, W, H, x, y, drawRad, r, g, b, al * 0.55f, r, g, b, al * 0.16f, 0.42f);
    }

    // 7. 银河内细碎星团 760 颗
    for (int i = 0; i < 760; i++) {
        float t = rnd.nextFloat();
        float curve = sinf(t * (float)3.14159265358979323846);
        float x = lerpF(W * 0.83f, W * 0.24f, t) + (rnd.nextFloat() - 0.5f) * W * 0.075f;
        float y = lerpF(H * 0.035f, H * 0.435f, t) - curve * H * 0.045f + (rnd.nextFloat() - 0.5f) * H * 0.055f;
        float al = (float)(40 + rnd.nextInt(95)) / 255.0f;
        float rad = (0.16f + rnd.nextFloat() * 0.24f) * (W / 2048.0f);
        int ix = (int)x, iy = (int)y;
        int ir = (int)std::ceil(std::max(1.2f, rad * 2.2f));
        for (int dy = -ir; dy <= ir; ++dy) {
            for (int dx = -ir; dx <= ir; ++dx) {
                float d2 = (float)(dx * dx + dy * dy) / (rad * rad * 4.0f + 0.6f);
                if (d2 < 1.0f) overPx(buf, W, H, ix + dx, iy + dy, 220.0f, 230.0f, 255.0f, al * expf(-d2 * 2.5f));
            }
        }
    }

    // 8. 5 颗带光晕亮星
    const float bstars[5][3] = {{0.36f, 0.27f, 1.0f}, {0.27f, 0.30f, 0.8f}, {0.72f, 0.41f, 0.9f}, {0.51f, 0.482f, 1.0f}, {0.08f, 0.12f, 0.7f}};
    for (int i = 0; i < 5; ++i) {
        float sx = bstars[i][0] * W, sy = bstars[i][1] * H, sc = bstars[i][2] * (W / 2048.0f);
        radialGlowCPU(buf, W, H, sx, sy, 4.0f * sc, 255.0f, 255.0f, 255.0f, 0xCC / 255.0f, 198.0f, 216.0f, 255.0f, 0x30 / 255.0f, 0.30f);
    }

    // 9. 远山剪影两层（严格对应 drawRidge 参数）
    drawRidgeCPU(buf, W, H, 0.4988f, 0.010f,  0x1A3048, 0.7f, 1.0f);
    drawRidgeCPU(buf, W, H, 0.4996f, 0.0062f, 0x0B141F, 2.3f, 2.1f);

    // 10. 山脚薄雾（0.482H ~ 0.510H 线性渐变三段）
    int yA = (int)(H * 0.482f), yB = (int)(H * 0.510f);
    for (int y = yA; y <= yB && y < H; ++y) {
        float t = (yB > yA) ? (float)(y - yA) / (float)(yB - yA) : 0.0f;
        float a1 = (float)0x2C / 255.0f, a2 = (float)0x1C / 255.0f;
        float r, g, b, a;
        if (t < 0.62f) {
            float f = t / 0.62f;
            r = lerpF(12.0f, 12.0f, f); g = lerpF(24.0f, 24.0f, f); b = lerpF(38.0f, 38.0f, f);
            a = lerpF(0.0f, a1, f);
        } else {
            float f = (t - 0.62f) / 0.38f;
            r = lerpF(12.0f, 169.0f, f); g = lerpF(24.0f, 198.0f, f); b = lerpF(38.0f, 222.0f, f);
            a = lerpF(a1, a2, f);
        }
        for (int x = 0; x < W; ++x) overPx(buf, W, H, x, y, r, g, b, a);
    }

    return uploadRgba8Pixels(ctx, W, H, buf, true, true, false);
}

static Texture* makeRadialGlowTexForMist(const StageContext& ctx);
static Texture* g_soilTex = nullptr;

void build(const StageContext& ctx, Registry& reg, StageBundle& b) {
    if (!g_soilTex) {
        g_soilTex = makeSoilTextureLocal(ctx);
        if (g_soilTex) b.ownedTextures.push_back(g_soilTex);
    }
    // 夜·星河地平线低雾贴片（Java 第 86-90 行：mistTex 512×128，alpha=0.075，颜色 0.42/0.58/0.78，尺寸 110×14 @ (0, 0.40, -50)）
    Texture* mistTex = makeRadialGlowTexForMist(ctx);
    if (mistTex) b.ownedTextures.push_back(mistTex);
    MaterialInstance* mistMI = makeAdditiveTexMI(ctx, mistTex, 0.075f * 6.0f, 0.42f, 0.58f, 0.78f);
    // 减淡不透明度以匹配 0.075 柔光强度（baseColorFactor alpha 控制不透明度）
    if (mistMI) {
        miSetRGBA(mistMI, "baseColorFactor", 0.42f, 0.58f, 0.78f, 0.075f);
        miSetRGBA(mistMI, "emissiveFactor", 0.42f, 0.58f, 0.78f, 1.0f);
        miSetF(mistMI, "emissiveStrength", 0.075f * 2.0f);
    }
    addQuad(ctx, reg, b, 0, 110.0f, 14.0f, 0.0f, 0.40f, -50.0f, 0, 0, 0, mistMI, false, 5);

    // 预建 3 盏专属点光（16000 / 9200 / 2800）
    b.lights.push_back(makePointLight(ctx, 0.66f, 0.78f, 1.00f, -4.4f, 5.2f, -6.2f, 16000.0f, 18.0f));
    b.lights.push_back(makePointLight(ctx, 0.48f, 0.62f, 0.92f,  4.6f, 3.2f,  5.4f, 9200.0f, 20.0f));
    b.lights.push_back(makePointLight(ctx, 0.30f, 0.42f, 0.70f,  0.0f, 2.4f,  6.0f, 2800.0f, 18.0f));
}

// 512×128 横向柔和雾带贴图（makeBandTexture 等价）
static Texture* makeRadialGlowTexForMist(const StageContext& ctx) {
    const int W = 512, H = 128;
    void* raw = malloc((size_t)W * H * 4);
    if (!raw) return nullptr;
    uint8_t* out = (uint8_t*)raw;
    for (int y = 0; y < H; ++y) {
        float tv = fabsf((y + 0.5f) / H - 0.5f) * 2.0f;
        float vy = expf(-tv * tv * 4.5f);
        for (int x = 0; x < W; ++x) {
            float tu = (x + 0.5f) / W * 2.0f - 1.0f;
            float vx = std::max(0.0f, 1.0f - tu * tu);
            float a = vy * vx;
            size_t o = ((size_t)y * W + x) * 4;
            out[o] = 255; out[o + 1] = 255; out[o + 2] = 255;
            out[o + 3] = (uint8_t)std::min(255.0f, std::max(0.0f, a * 255.0f));
        }
    }
    return uploadRgba8Pixels(ctx, W, H, raw, false, true, false);
}

void applyGround(MaterialInstance* gmi) {
    if (!gmi) return;
    miClearAllMaps(gmi);
    if (g_soilTex) {
        miSetTex(gmi, "baseColorMap", g_soilTex, TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR,
                                                              TextureSampler::MagFilter::LINEAR,
                                                              TextureSampler::WrapMode::REPEAT));
        miSetUvScale(gmi, "baseColorUvMatrix", "baseColorIndex", 14.0f, 14.0f, true);
        miSetRGBA(gmi, "baseColorFactor", 0.78f, 0.74f, 0.70f, 1.0f);
    } else {
        miSetI(gmi, "baseColorIndex", -1);
        miSetRGBA(gmi, "baseColorFactor", 0.055f, 0.050f, 0.046f, 1.0f);
    }
    miSetF(gmi, "roughnessFactor", 0.87f);
    miSetF(gmi, "metallicFactor", 0.0f);
    miSetF(gmi, "clearCoatFactor", 0.0f);
    miSetRGB(gmi, "emissiveFactor", 0.003f, 0.003f, 0.004f);
    miSetF(gmi, "emissiveStrength", 1.0f);
}

void applyLights(const StageContext& ctx, StageBundle& b) {
    if (b.lights.size() < 3) return;
    LightManager& lm = ctx.engine->getLightManager();
    auto setL = [&](Entity e, float r, float g, float bl, float x, float y, float z, float cd, float falloff) {
        if (e.isNull()) return;
        LightManager::Instance li = lm.getInstance(e);
        if (!li) return;
        lm.setColor(li, float3(r, g, bl));
        lm.setPosition(li, float3(x, y, z));
        lm.setIntensityCandela(li, cd);
        lm.setFalloff(li, falloff);
    };
    // 夜·星河最新高光主辅轮廓灯：16000 / 9200 / 2800
    setL(b.lights[0], 0.66f, 0.78f, 1.00f, -4.4f, 5.2f, -6.2f, 16000.0f, 18.0f);
    setL(b.lights[1], 0.48f, 0.62f, 0.92f,  4.6f, 3.2f,  5.4f,  9200.0f, 20.0f);
    setL(b.lights[2], 0.30f, 0.42f, 0.70f,  0.0f, 2.4f,  6.0f,  2800.0f, 18.0f);
}

} // namespace star
} // namespace stages
} // namespace rstar3d
