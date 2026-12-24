// t79：日·城市（dayCity）— 宋韵·临安 360° 环幕
// 贴图资产：song_floor.webp 与 song_c00.webp .. song_c11.webp（与 Resources/ 逐一对应）
// 源码对齐：D:\RSTAR\javabuild\src\com\doubao\carlight\Car3dCityStage.java
#import "Car3dStageCommon.h"

#include <cmath>
#include <cstdio>

namespace rstar3d {
namespace stages {
namespace city {

void build(const StageContext& ctx, Registry& reg, StageBundle& b) {
    const int NSEG = 12;
    const float PI = 3.14159265358979323846f;
    const float R = 90.0f;
    const float HALF_SPAN = PI / NSEG;
    const float FACE_R = R * cosf(HALF_SPAN);
    const float PANO_W = NSEG * 1024.0f;
    const float PANO_H = 768.0f;
    const float PX_M = (2.0f * PI * R) / PANO_W;
    const float RING_H = PANO_H * PX_M;
    const float RING_W = 2.0f * R * sinf(HALF_SPAN);
    const float RING_LIFT = 0.0f;
    const float RING_Y = RING_H * 0.5f + RING_LIFT;
    const float VIEW_PHI = atan2f(-0.70710678f, -0.70710678f);
    const float PHI_START = VIEW_PHI + 3.5f * (2.0f * PI / NSEG);

    for (int k = 0; k < NSEG; ++k) {
        char name[32];
        snprintf(name, sizeof(name), "song_c%02d.webp", k); // song_c00.webp ... song_c11.webp
        Texture* tex = loadStageTexture(ctx, name, true);
        MaterialInstance* mi = nullptr;
        if (tex) {
            mi = makeUnlitTexMI(ctx, tex, 1.0f, true);
        } else {
            mi = makeUnlitColorMI(ctx, (k % 2 == 0) ? 0xE8E2D6 : 0xD5CBB8, 1.0f, true);
        }
        float phiC = PHI_START - (k + 0.5f) * (2.0f * PI / NSEG);
        float x = FACE_R * sinf(phiC);
        float z = FACE_R * cosf(phiC);
        float ry = phiC + PI;
        addQuad(ctx, reg, b, 0, RING_W, RING_H, x, RING_Y, z, 0.0f, ry, 0.0f, mi, false, 2);
    }
}

void applyGround(MaterialInstance* gmi, Texture* floorTex, const TextureSampler& samp) {
    if (!gmi) return;
    miClearAllMaps(gmi);
    if (floorTex) {
        miSetTex(gmi, "baseColorMap", floorTex, samp);
        miSetUvScale(gmi, "baseColorUvMatrix", "baseColorIndex", 18.0f, 18.0f, true);
        miSetRGBA(gmi, "baseColorFactor", 0.78f, 0.80f, 0.82f, 1.0f);
    } else {
        miSetRGBA(gmi, "baseColorFactor", 0.80f, 0.82f, 0.84f, 1.0f);
    }
    miSetF(gmi, "roughnessFactor", 0.74f);
    miSetF(gmi, "metallicFactor", 0.06f);
    miSetF(gmi, "clearCoatFactor", 0.0f);
    miSetRGB(gmi, "emissiveFactor", 0.97f, 0.95f, 0.94f);
    miSetF(gmi, "emissiveStrength", 0.08f);
}

} // namespace city
} // namespace stages
} // namespace rstar3d
