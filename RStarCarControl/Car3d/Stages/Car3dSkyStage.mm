// t79：晴空白境（skywhite）— 通透白盒建筑场景
// 源码对齐：D:\RSTAR\javabuild\src\com\doubao\carlight\Car3dSkyStage.java
#import "Car3dStageCommon.h"

#include <cmath>
#include <cstring>
#include <vector>

namespace rstar3d {
namespace stages {
namespace sky {

using filament::LightManager;
using filament::math::float3;

static void blendPixel(uint8_t* buf, int W, int H, int x, int y, uint32_t argb) {
    if (x < 0 || y < 0 || x >= W || y >= H) return;
    float a = ((argb >> 24) & 0xFF) / 255.0f;
    float sr = (float)((argb >> 16) & 0xFF);
    float sg = (float)((argb >> 8) & 0xFF);
    float sb = (float)(argb & 0xFF);
    size_t o = ((size_t)y * W + x) * 4;
    buf[o]     = (uint8_t)(sr * a + buf[o] * (1.0f - a) + 0.5f);
    buf[o + 1] = (uint8_t)(sg * a + buf[o + 1] * (1.0f - a) + 0.5f);
    buf[o + 2] = (uint8_t)(sb * a + buf[o + 2] * (1.0f - a) + 0.5f);
}

static void fillRoundRectCPU(uint8_t* buf, int W, int H, float x0, float y0, float x1, float y1, float rad, uint32_t argb) {
    int ix0 = (int)x0, iy0 = (int)y0, ix1 = (int)x1, iy1 = (int)y1;
    for (int y = iy0; y < iy1; ++y) {
        for (int x = ix0; x < ix1; ++x) {
            float cx = std::max(x0 + rad, std::min(x1 - rad, (float)x));
            float cy = std::max(y0 + rad, std::min(y1 - rad, (float)y));
            float dx = (float)x - cx, dy = (float)y - cy;
            if (dx * dx + dy * dy <= rad * rad) blendPixel(buf, W, H, x, y, argb);
        }
    }
}

/// 复刻 Java makeWindowTexture：512×256 玻璃幕墙渐变 + 高光窗格 + 白色中梃
static Texture* makeWindowTextureLocal(const StageContext& ctx) {
    const int W = 512, H = 256;
    void* raw = malloc((size_t)W * H * 4);
    if (!raw) return nullptr;
    uint8_t* px = (uint8_t*)raw;

    const uint32_t stops[4] = {0x5E90B4, 0x9DCEE8, 0xD3EEFA, 0xE9F8FF};
    for (int y = 0; y < H; ++y) {
        float t = (float)y / (H - 1) * 3.0f;
        int idx = std::min(2, (int)t);
        float f = t - idx;
        uint32_t c0 = stops[idx], c1 = stops[idx + 1];
        for (int x = 0; x < W; ++x) {
            int r = (int)(((c0 >> 16) & 0xFF) * (1 - f) + ((c1 >> 16) & 0xFF) * f);
            int g = (int)(((c0 >> 8) & 0xFF) * (1 - f) + ((c1 >> 8) & 0xFF) * f);
            int b = (int)((c0 & 0xFF) * (1 - f) + (c1 & 0xFF) * f);
            size_t o = ((size_t)y * W + x) * 4;
            px[o] = (uint8_t)r; px[o + 1] = (uint8_t)g; px[o + 2] = (uint8_t)b; px[o + 3] = 255;
        }
    }
    // 圆角高光块
    fillRoundRectCPU(px, W, H, 34, 46, 238, 224, 26, 0x88EAF9FF);
    fillRoundRectCPU(px, W, H, 60, 70, 200, 190, 18, 0x66FFFFFF);
    fillRoundRectCPU(px, W, H, 286, 38, 474, 216, 16, 0x55C9EEFF);
    // 竖向玻璃肋条纹
    for (int x = 16; x < W - 16; x += 26) {
        uint32_t col = (x % 26 == 0) ? 0x40FFFFFF : 0x26FFFFFF;
        for (int dx = 0; dx < 2 && x + dx < W; ++dx) {
            for (int y = 0; y < H; ++y) blendPixel(px, W, H, x + dx, y, col);
        }
    }
    // 中央立柱 250..262 与侧框 0..16, W-16..W
    for (int y = 0; y < H; ++y) {
        for (int x = 236; x < 276; ++x) blendPixel(px, W, H, x, y, 0x33FFFFFF);
        for (int x = 250; x < 262; ++x) blendPixel(px, W, H, x, y, 0xE6FFFFFF);
        for (int x = 0; x < 16; ++x) blendPixel(px, W, H, x, y, 0xFF3E6784);
        for (int x = W - 16; x < W; ++x) blendPixel(px, W, H, x, y, 0xFF3E6784);
    }
    return uploadRgba8Pixels(ctx, W, H, raw, true, true, false);
}

static void configLight(const StageContext& ctx, Entity e, float r, float g, float b,
                        float x, float y, float z, float cd, float falloff) {
    if (e.isNull() || !ctx.engine) return;
    LightManager& lm = ctx.engine->getLightManager();
    LightManager::Instance li = lm.getInstance(e);
    if (!li) return;
    lm.setColor(li, float3(r, g, b));
    lm.setPosition(li, float3(x, y, z));
    lm.setIntensityCandela(li, cd);
    lm.setFalloff(li, falloff);
}

Texture* makeSkyTexture(const StageContext& ctx) {
    // Java makeSkyTexture: horHex=0xdceffa, midHex=0x9ccbe4, topHex=0x4a80aa, hMid=0.06, hTop=0.52
    return makeSkyGradientTexture(ctx, 0xdceffa, 0x9ccbe4, 0x4a80aa, 0.06f, 0.52f, 0.0f);
}

void build(const StageContext& ctx, Registry& reg, StageBundle& b) {
    const float kPi = 3.14159265358979323846f;

    MaterialInstance* pureWhite  = makeUnlitColorMI(ctx, 0xf8fbff, 1.03f, false);
    MaterialInstance* coolWhite  = makeUnlitColorMI(ctx, 0xdfeaf5, 0.94f, false);
    MaterialInstance* paleWhite  = makeUnlitColorMI(ctx, 0xeff5fb, 0.99f, false);
    MaterialInstance* frameWhite = makeUnlitColorMI(ctx, 0xffffff, 1.10f, false);
    MaterialInstance* cyanGlow   = makeUnlitColorMI(ctx, 0xc4ecff, 1.22f, false);
    MaterialInstance* farWhite   = makeUnlitColorMI(ctx, 0xe6f0f8, 0.92f, false);

    Texture* winTex = makeWindowTextureLocal(ctx);
    if (winTex) b.ownedTextures.push_back(winTex);
    MaterialInstance* winMI = makeUnlitTexMI(ctx, winTex, 1.16f, false);

    addQuad(ctx, reg, b, 0, 8.6f, 11.0f, -5.6f, 5.5f, -10.6f, 0, 0, 0, coolWhite, false, 3);
    addQuad(ctx, reg, b, 0, 4.6f, 11.0f, -1.3f, 5.5f, -12.9f, 0, kPi / 2.0f, 0, pureWhite, false, 3);
    addQuad(ctx, reg, b, 0, 4.0f, 7.6f, 0.3f, 3.8f, -10.05f, 0, 0, 0, paleWhite, false, 3);
    addQuad(ctx, reg, b, 0, 2.4f, 7.6f, 2.3f, 3.8f, -11.25f, 0, kPi / 2.0f, 0, coolWhite, false, 3);
    addQuad(ctx, reg, b, 0, 4.4f, 6.4f, 3.4f, 3.2f, -11.0f, 0, 0, 0, coolWhite, false, 3);
    addQuad(ctx, reg, b, 0, 15.6f, 5.6f, 6.6f, 2.8f, -9.6f, 0, 0, 0, paleWhite, false, 3);

    addBox(ctx, reg, b, 0, 14.2f, 0.36f, 0.95f, 6.6f, 4.52f, -9.22f, 0, frameWhite, false, 3);
    addBox(ctx, reg, b, 0, 8.8f, 0.26f, 0.58f, 5.7f, 3.94f, -9.28f, 0, frameWhite, false, 3);
    addQuad(ctx, reg, b, 0, 7.8f, 2.86f, 5.7f, 2.42f, -9.50f, 0, 0, 0, winMI, false, 2);

    addBox(ctx, reg, b, 0, 0.24f, 3.10f, 0.42f, 1.66f, 2.42f, -9.40f, 0, frameWhite, false, 4);
    addBox(ctx, reg, b, 0, 0.24f, 3.10f, 0.42f, 9.74f, 2.42f, -9.40f, 0, frameWhite, false, 4);
    addBox(ctx, reg, b, 0, 8.40f, 0.16f, 0.50f, 5.70f, 0.95f, -9.34f, 0, frameWhite, false, 4);
    addBox(ctx, reg, b, 0, 0.10f, 2.88f, 0.20f, 5.70f, 2.42f, -9.38f, 0, frameWhite, false, 4);
    addBox(ctx, reg, b, 0, 0.05f, 2.80f, 0.12f, 5.82f, 2.42f, -9.35f, 0, cyanGlow, false, 5);

    addBox(ctx, reg, b, 0, 27.0f, 0.18f, 0.85f, 1.0f, 0.09f, -9.30f, 0, paleWhite, false, 4);
    addBox(ctx, reg, b, 0, 3.4f, 1.55f, 2.6f, -4.8f, 0.775f, -8.2f, 0, pureWhite, false, 3);

    // 远景环绕白盒体块
    addBox(ctx, reg, b, 0, 9.0f, 7.5f, 7.0f, -19.0f, 3.75f, -2.0f, 0, farWhite, false, 2);
    addBox(ctx, reg, b, 0, 8.0f, 5.2f, 8.0f, 19.5f, 2.6f, -1.0f, 0, farWhite, false, 2);
    addBox(ctx, reg, b, 0, 10.0f, 8.2f, 6.0f, -9.0f, 4.1f, 15.5f, 0, farWhite, false, 2);
    addBox(ctx, reg, b, 0, 30.0f, 4.0f, 1.0f, 0.0f, 2.0f, 18.0f, 0, farWhite, false, 2);

    // 地面柔光冷调反射
    if (reg.shared.softDiscTex) {
        MaterialInstance* reflMI1 = makeAdditiveTexMI(ctx, reg.shared.softDiscTex, 0.20f, 0.80f, 0.94f, 1.0f);
        addQuad(ctx, reg, b, 0, 7.2f, 7.2f, 5.4f, 0.016f, -4.0f, -kPi / 2.0f, 0, 0, reflMI1, false, 5);
        MaterialInstance* reflMI2 = makeAdditiveTexMI(ctx, reg.shared.softDiscTex, 0.11f, 0.86f, 0.96f, 1.0f);
        addQuad(ctx, reg, b, 0, 10.0f, 5.4f, 3.4f, 0.014f, -3.2f, -kPi / 2.0f, 0, 0, reflMI2, false, 5);
    }

    // 预建 3 盏专属点光（切走时由 Common applyLightsOff 自动归零）
    b.lights.push_back(makePointLight(ctx, 1.00f, 0.98f, 0.95f, -4.6f, 3.6f, 5.6f, 14000.0f, 22.0f));
    b.lights.push_back(makePointLight(ctx, 0.86f, 0.93f, 1.00f, 4.6f, 3.0f, -6.0f, 9000.0f, 20.0f));
    b.lights.push_back(makePointLight(ctx, 0.78f, 0.92f, 1.00f, 6.8f, 2.4f, -8.2f, 8000.0f, 16.0f));
}

void applyGround(MaterialInstance* gmi) {
    if (!gmi) return;
    miClearAllMaps(gmi);
    miSetRGBA(gmi, "baseColorFactor", 0.66f, 0.77f, 0.88f, 1.0f);
    miSetF(gmi, "roughnessFactor", 0.14f);
    miSetF(gmi, "metallicFactor", 0.42f);
    miSetRGB(gmi, "emissiveFactor", 0.03f, 0.045f, 0.06f);
    miSetF(gmi, "emissiveStrength", 1.0f);
}

void applyLights(const StageContext& ctx, StageBundle& b) {
    if (b.lights.size() < 3) return;
    configLight(ctx, b.lights[0], 1.00f, 0.98f, 0.95f, -4.6f, 3.6f, 5.6f, 14000.0f, 22.0f);
    configLight(ctx, b.lights[1], 0.86f, 0.93f, 1.00f, 4.6f, 3.0f, -6.0f, 9000.0f, 20.0f);
    configLight(ctx, b.lights[2], 0.78f, 0.92f, 1.00f, 6.8f, 2.4f, -8.2f, 8000.0f, 16.0f);
}

} // namespace sky
} // namespace stages
} // namespace rstar3d
