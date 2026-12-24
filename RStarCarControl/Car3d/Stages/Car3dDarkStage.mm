// t79：灰凝（whitebox）+ 夜·车库（nightGarage）
// 源码对齐：D:\RSTAR\javabuild\src\com\doubao\carlight\Car3dDarkStage.java
#import "Car3dStageCommon.h"

#include <cmath>
#include <vector>

namespace rstar3d {
namespace stages {
namespace dark {

using filament::LightManager;
using filament::math::float3;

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

static MaterialInstance* makeLitTexWallMI(const StageContext& ctx, Texture* tex, float uvScale, uint32_t hex, float rough, float metal) {
    MaterialInstance* mi = makeStageMI(ctx, false, true, false, tex != nullptr, false, "wb_wall_lit");
    if (!mi) return nullptr;
    float3 lin = hexToLinearRgb(hex);
    miSetRGBA(mi, "baseColorFactor", lin.r, lin.g, lin.b, 1.0f);
    miSetF(mi, "roughnessFactor", rough);
    miSetF(mi, "metallicFactor", metal);
    if (tex) {
        miSetTex(mi, "baseColorMap", tex, TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR,
                                                        TextureSampler::MagFilter::LINEAR,
                                                        TextureSampler::WrapMode::REPEAT));
        miSetUvScale(mi, "baseColorUvMatrix", "baseColorIndex", uvScale, uvScale, true);
    } else {
        miSetI(mi, "baseColorIndex", -1);
    }
    return mi;
}

void buildWhitebox(const StageContext& ctx, Registry& reg, StageBundle& b) {
    const float PI = 3.14159265358979323846f;
    const float hw = 4.2f, hd = 8.4f, hdF = 14.0f, H = 4.05f;
    const float dX0 = 1.10f, dH = 3.05f;
    const float roomLen = hd + hdF;
    const float roomMid = (hdF - hd) * 0.5f;

    MaterialInstance* backMat  = makeLitTexWallMI(ctx, reg.shared.cementTex, 2.2f, 0xd8dcdf, 0.88f, 0.06f);
    MaterialInstance* leftMat  = makeLitColorMI(ctx, 0x7d848d, 0.82f, 0.08f, true);
    MaterialInstance* rightMat = makeLitColorMI(ctx, 0x858c95, 0.82f, 0.08f, false);
    MaterialInstance* ceilMat  = makeUnlitColorMI(ctx, 0x5a6066, 0.62f, false);
    MaterialInstance* bulkMat  = makeUnlitColorMI(ctx, 0x676d74, 0.68f, true);
    MaterialInstance* jambMat  = makeUnlitColorMI(ctx, 0xd7dbde, 1.08f, true);

    addQuad(ctx, reg, b, 0, dX0 + hw, H, (dX0 - hw) * 0.5f, H * 0.5f, -hd, 0, 0, 0, backMat, true, 3);
    addQuad(ctx, reg, b, 0, hw - dX0, H - dH, (dX0 + hw) * 0.5f, (dH + H) * 0.5f, -hd, 0, 0, 0, backMat, false, 3);
    addQuad(ctx, reg, b, 0, roomLen, H, -hw, H * 0.5f, roomMid, 0, PI / 2.0f, 0, leftMat, true, 3);
    addQuad(ctx, reg, b, 0, roomLen, H, hw, H * 0.5f, roomMid, 0, -PI / 2.0f, 0, rightMat, false, 3);
    addQuad(ctx, reg, b, 0, hw * 2.0f, H, 0, H * 0.5f, hdF, 0, PI, 0, rightMat, false, 3);
    addQuad(ctx, reg, b, 0, hw * 2.0f, roomLen, 0, H, roomMid, PI / 2.0f, 0, 0, ceilMat, false, 3);

    addBox(ctx, reg, b, 0, hw - 2.65f, H - 3.15f, 10.0f, (2.65f + hw) * 0.5f, (3.15f + H) * 0.5f, -hd + 5.0f, 0, bulkMat, false, 3);
    addBox(ctx, reg, b, 0, 0.16f, dH, 0.5f, dX0, dH * 0.5f, -hd + 0.25f, 0, jambMat, false, 3);
    addBox(ctx, reg, b, 0, hw - dX0, 0.16f, 0.5f, (dX0 + hw) * 0.5f, dH + 0.08f, -hd + 0.25f, 0, jambMat, false, 3);

    // 门口柔光与斜切光束贴片（用径向柔光贴图叠加，模拟混凝土空间天光）
    if (reg.shared.softDiscTex) {
        MaterialInstance* glowMI = makeAdditiveTexMI(ctx, reg.shared.softDiscTex, 0.28f, 1.0f, 0.96f, 0.88f);
        addQuad(ctx, reg, b, 0, 7.0f, 6.8f, (dX0 + hw) * 0.5f + 0.4f, 3.0f, -hd - 2.6f, 0, 0, 0, glowMI, false, 2);

        MaterialInstance* flBeamMI = makeAdditiveTexMI(ctx, reg.shared.softDiscTex, 0.14f, 1.0f, 0.95f, 0.86f);
        addQuad(ctx, reg, b, 0, 4.8f, 14.5f, 0.6f, 0.022f, -2.6f, -PI / 2.0f, -0.36f, 0, flBeamMI, false, 5);

        MaterialInstance* wallBeamMI = makeAdditiveTexMI(ctx, reg.shared.softDiscTex, 0.11f, 1.0f, 0.96f, 0.90f);
        addQuad(ctx, reg, b, 0, 9.0f, 3.4f, (dX0 - hw) * 0.5f - 0.2f, 2.1f, -hd + 0.06f, 0, 0, -0.26f, wallBeamMI, false, 4);
    }

    // 灰凝专属点光
    b.lights.push_back(makePointLight(ctx, 1.00f, 0.97f, 0.92f, 3.6f, 3.5f, -10.5f, 10000.0f, 22.0f));
    b.lights.push_back(makePointLight(ctx, 0.92f, 0.95f, 1.00f, -2.6f, 3.8f, 5.5f, 6200.0f, 20.0f));
    b.lights.push_back(makePointLight(ctx, 0.85f, 0.90f, 1.00f, 0.0f, 2.2f, 9.5f, 4200.0f, 16.0f));
}

void buildNightGarage(const StageContext& ctx, Registry& reg, StageBundle& b) {
    const float PI = 3.14159265358979323846f;

    MaterialInstance* darkConc = makeLitColorMI(ctx, 0x1e212a, 0.88f, 0.08f, true);
    MaterialInstance* wallMat  = makeLitColorMI(ctx, 0x11131a, 0.90f, 0.06f, false);
    MaterialInstance* ceilMat  = makeUnlitColorMI(ctx, 0x0b0c11, 0.25f, false);
    MaterialInstance* panelMat = makeUnlitColorMI(ctx, 0xfff4de, 2.25f, true);
    MaterialInstance* parkMat  = makeUnlitColorMI(ctx, 0xffcf5e, 0.88f, true);
    MaterialInstance* stripMat = makeUnlitColorMI(ctx, 0xbfd6ff, 0.98f, true);

    // 4 根车库立柱
    const float cols[4][2] = {{-9.0f, -9.0f}, {9.0f, -9.0f}, {-9.0f, 9.0f}, {9.0f, 9.0f}};
    for (int i = 0; i < 4; ++i) {
        addBox(ctx, reg, b, 0, 0.9f, 5.9f, 0.9f, cols[i][0], 2.95f, cols[i][1], 0, darkConc, false, 3);
    }

    // 天花板 + 四面围墙
    addQuad(ctx, reg, b, 0, 20.0f, 20.0f, 0, 5.9f, 0, PI / 2.0f, 0, 0, ceilMat, false, 3);
    addQuad(ctx, reg, b, 0, 20.0f, 5.9f, 0, 2.95f, -10.0f, 0, 0, 0, wallMat, false, 3);
    addQuad(ctx, reg, b, 0, 20.0f, 5.9f, 0, 2.95f, 10.0f, 0, PI, 0, wallMat, false, 3);
    addQuad(ctx, reg, b, 0, 20.0f, 5.9f, -10.0f, 2.95f, 0, 0, PI / 2.0f, 0, wallMat, false, 3);
    addQuad(ctx, reg, b, 0, 20.0f, 5.9f, 10.0f, 2.95f, 0, 0, -PI / 2.0f, 0, wallMat, false, 3);

    // 4 根结构横梁
    addBox(ctx, reg, b, 0, 20.0f, 0.30f, 0.55f, 0, 4.6f, -9.0f, 0, darkConc, false, 3);
    addBox(ctx, reg, b, 0, 20.0f, 0.30f, 0.55f, 0, 4.6f, 9.0f, 0, darkConc, false, 3);
    addBox(ctx, reg, b, 0, 0.55f, 0.30f, 20.0f, -9.0f, 4.6f, 0, 0, darkConc, false, 3);
    addBox(ctx, reg, b, 0, 0.55f, 0.30f, 20.0f, 9.0f, 4.6f, 0, 0, darkConc, false, 3);

    // 6 组顶灯板与地面暖光池
    const float lamps[6][2] = {{-3.0f, -4.0f}, {3.0f, -4.0f}, {-3.0f, -11.0f}, {3.0f, -11.0f}, {-3.0f, 4.0f}, {3.0f, 4.0f}};
    for (int i = 0; i < 6; ++i) {
        addBox(ctx, reg, b, 0, 2.4f, 0.09f, 1.1f, lamps[i][0], 5.35f, lamps[i][1], 0, panelMat, false, 3);
        if (reg.shared.softDiscTex) {
            MaterialInstance* poolMI = makeAdditiveTexMI(ctx, reg.shared.softDiscTex, 0.16f, 1.0f, 0.91f, 0.78f);
            addQuad(ctx, reg, b, 0, 4.2f, 6.2f, lamps[i][0], 0.019f, lamps[i][1] + 0.5f, -PI / 2.0f, 0, 0, poolMI, false, 4);
        }
    }

    // 黄色车位线（左、右、底封边）
    addBox(ctx, reg, b, 0, 0.07f, 0.008f, 10.0f, -2.55f, 0.022f, -1.5f, 0, parkMat, false, 4);
    addBox(ctx, reg, b, 0, 0.07f, 0.008f, 10.0f,  2.55f, 0.022f, -1.5f, 0, parkMat, false, 4);
    addBox(ctx, reg, b, 0, 5.20f, 0.008f, 0.07f, 0.0f, 0.022f, -6.6f, 0, parkMat, false, 4);

    // 侧墙低位冷光灯带
    addBox(ctx, reg, b, 0, 0.05f, 0.05f, 14.0f, -8.94f, 0.55f, 0, 0, stripMat, false, 4);
    addBox(ctx, reg, b, 0, 0.05f, 0.05f, 14.0f,  8.94f, 0.55f, 0, 0, stripMat, false, 4);

    // 预建 5 盏车库补光点光
    b.lights.push_back(makePointLight(ctx, 1.00f, 0.93f, 0.80f, -3.0f, 5.1f, -4.0f, 1900.0f, 10.0f));
    b.lights.push_back(makePointLight(ctx, 1.00f, 0.93f, 0.80f,  3.0f, 5.1f, -4.0f, 1900.0f, 10.0f));
    b.lights.push_back(makePointLight(ctx, 1.00f, 0.93f, 0.80f, -3.0f, 5.1f,  4.0f, 1600.0f, 10.0f));
    b.lights.push_back(makePointLight(ctx, 1.00f, 0.93f, 0.80f,  3.0f, 5.1f,  4.0f, 1600.0f, 10.0f));
    b.lights.push_back(makePointLight(ctx, 0.85f, 0.90f, 1.00f,  0.0f, 2.8f,  6.5f, 2600.0f, 14.0f));
}

void applyWhiteboxGround(MaterialInstance* gmi, Texture* wbTex, const TextureSampler& samp) {
    if (!gmi) return;
    miClearAllMaps(gmi);
    miSetRGBA(gmi, "baseColorFactor", 0.46f, 0.50f, 0.56f, 1.0f);
    miSetF(gmi, "roughnessFactor", 0.62f);
    miSetF(gmi, "metallicFactor", 0.12f);
    if (wbTex) {
        miSetTex(gmi, "baseColorMap", wbTex, samp);
        miSetUvScale(gmi, "baseColorUvMatrix", "baseColorIndex", 7.0f, 7.0f, true);
    } else {
        miSetI(gmi, "baseColorIndex", -1);
    }
}

void applyWhiteboxLights(const StageContext& ctx, StageBundle& b) {
    if (b.lights.size() < 3) return;
    configLight(ctx, b.lights[0], 1.00f, 0.97f, 0.92f, 3.6f, 3.5f, -10.5f, 10000.0f, 22.0f);
    configLight(ctx, b.lights[1], 0.92f, 0.95f, 1.00f, -2.6f, 3.8f, 5.5f, 6200.0f, 20.0f);
    configLight(ctx, b.lights[2], 0.85f, 0.90f, 1.00f, 0.0f, 2.2f, 9.5f, 4200.0f, 16.0f);
}

void applyGarageLights(const StageContext& ctx, StageBundle& b) {
    if (b.lights.size() < 5) return;
    configLight(ctx, b.lights[0], 1.00f, 0.93f, 0.80f, -3.0f, 5.1f, -4.0f, 1900.0f, 10.0f);
    configLight(ctx, b.lights[1], 1.00f, 0.93f, 0.80f,  3.0f, 5.1f, -4.0f, 1900.0f, 10.0f);
    configLight(ctx, b.lights[2], 1.00f, 0.93f, 0.80f, -3.0f, 5.1f,  4.0f, 1600.0f, 10.0f);
    configLight(ctx, b.lights[3], 1.00f, 0.93f, 0.80f,  3.0f, 5.1f,  4.0f, 1600.0f, 10.0f);
    configLight(ctx, b.lights[4], 0.85f, 0.90f, 1.00f,  0.0f, 2.8f,  6.5f, 2600.0f, 14.0f);
}

} // namespace dark
} // namespace stages
} // namespace rstar3d
