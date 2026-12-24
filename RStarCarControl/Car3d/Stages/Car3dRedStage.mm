// t79：红墙（redwall）— 极简白+陶土红 360° 环幕
// 贴图资产：rw6_floor.webp 与 rw6_c00.webp .. rw6_c11.webp（与 Resources/ 逐一对应）
// 源码对齐：D:\RSTAR\javabuild\src\com\doubao\carlight\Car3dRedStage.java
#import "Car3dStageCommon.h"

#include <cmath>
#include <cstdio>

namespace rstar3d {
namespace stages {
namespace red {

void build(const StageContext& ctx, Registry& reg, StageBundle& b) {
    const int NSEG = 12;
    const float PI = 3.14159265358979323846f;
    const float R = 62.0f;
    const float HALF_SPAN = PI / NSEG;
    const float FACE_R = R * cosf(HALF_SPAN);
    const float PANO_W = NSEG * 1024.0f;
    const float PANO_H = 640.0f;
    const float PX_M = (2.0f * PI * R) / PANO_W;
    const float RING_H = PANO_H * PX_M;
    const float RING_W = 2.0f * R * sinf(HALF_SPAN);
    const float RING_Y = RING_H * 0.5f;
    const float VIEW_PHI = 113.0f * (PI / 180.0f); // Math.toRadians(113.0)
    const float HERO_OFFSET = 0.0f;
    const float PHI_START = (VIEW_PHI - HERO_OFFSET) + 0.5f * (2.0f * PI / NSEG);

    for (int k = 0; k < NSEG; ++k) {
        char name[32];
        snprintf(name, sizeof(name), "rw6_c%02d.webp", k); // rw6_c00.webp ... rw6_c11.webp
        Texture* tex = loadStageTexture(ctx, name, true);
        MaterialInstance* mi = nullptr;
        if (tex) {
            mi = makeUnlitTexMI(ctx, tex, 1.0f, true);
        } else {
            // 贴图缺失兜底：柔和陶土红/米白交替色块，不崩不黑屏
            mi = makeUnlitColorMI(ctx, (k % 3 == 0) ? 0xC45A48 : 0xECE8E2, 1.0f, true);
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
        miSetUvScale(gmi, "baseColorUvMatrix", "baseColorIndex", 1.0f, 1.0f, true);
        miSetRGBA(gmi, "baseColorFactor", 1.0f, 1.0f, 1.0f, 1.0f);
    } else {
        miSetRGBA(gmi, "baseColorFactor", 0.76f, 0.75f, 0.74f, 1.0f);
    }
    miSetF(gmi, "roughnessFactor", 0.90f);
    miSetF(gmi, "metallicFactor", 0.0f);
    miSetF(gmi, "clearCoatFactor", 0.0f);
    miSetRGB(gmi, "emissiveFactor", 1.0f, 0.985f, 0.96f);
    miSetF(gmi, "emissiveStrength", 0.10f);
}

} // namespace red
} // namespace stages
} // namespace rstar3d
