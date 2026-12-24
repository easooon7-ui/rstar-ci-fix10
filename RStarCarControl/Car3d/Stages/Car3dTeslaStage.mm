// t79：夜·暗影（nightShadow）— 夜间公路动态行驶路面与车轮滚动
// 源码对齐：D:\RSTAR\javabuild\src\com\doubao\carlight\Car3dTeslaStage.java
//   - ROAD_W = 16.0m, TILE_LEN = 8.0m, ROAD_SPEED = 8.0m/s, WHEEL_R = 0.32830614m
//   - LANE_X = 1.72m, LANE_W = 0.17m, LANE_ROWS = 18（baseZ = -92 + row*8）
//   - 路面与虚线通过真实几何 Z 平移 shift = -roadOffset * TILE_LEN 实现向后滚动（规避真机 UV 矩阵问题）
//   - 车轮滚动角速度：ang -= dt * ROAD_SPEED / WHEEL_R（轮径 0.32830614f）
//   - 首页/车控页可见时宿主维持渲染心跳，不进入空闲休眠
#import "Car3dStageCommon.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <vector>

#include <backend/BufferDescriptor.h>

namespace rstar3d {
namespace stages {
namespace tesla {

using utils::Entity;
using filament::IndexBuffer;
using filament::LightManager;
using filament::RenderableManager;
using filament::TransformManager;
using filament::VertexBuffer;
using filament::math::float3;
using filament::math::mat4f;

static const float ROAD_W = 16.0f;
static const float TILE_LEN = 8.0f;
static const float ROAD_SPEED = 8.0f;
static const float WHEEL_R = 0.32830614f;
static const float LANE_X = 1.72f;
static const float LANE_W = 0.17f;
static const float Z_FAR = -78.0f;
static const float Z_NEAR = 30.0f;
static const int LANE_ROWS = 18;

static float smoothF(float x) {
    if (x < 0.0f) x = 0.0f;
    if (x > 1.0f) x = 1.0f;
    return x * x * (3.0f - 2.0f * x);
}

static float clampfT(float v, float lo, float hi) { return std::min(hi, std::max(lo, v)); }

static uint8_t clamp8(float v) { return (uint8_t)(v < 0.0f ? 0.0f : (v > 255.0f ? 255.0f : v + 0.5f)); }

static float hashT(int x, int y) {
    uint32_t n = (uint32_t)(x * 374761393 + y * 668265263);
    n = (n ^ (n >> 13)) * 1274126177u;
    n = n ^ (n >> 16);
    return (float)(n & 0xFFFFFFu) / (float)0xFFFFFFu;
}

static float laneFade(float z) {
    float far = smoothF((z + 92.0f) / 22.0f);
    float nearFade = 1.0f - smoothF((z - 24.0f) / 20.0f);
    return clampfT(std::min(far, nearFade), 0.0f, 1.0f);
}

static TextureSampler regTexSamplerRepeat() {
    return TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR,
                          TextureSampler::MagFilter::LINEAR,
                          TextureSampler::WrapMode::REPEAT);
}

static void packGroundQuat(float q[4]) {
    // Java packTangentFrame(1,0,0, 0,0,-1, 0,1,0) —— 列向量 T=(1,0,0), B=(0,0,-1), N=(0,1,0)
    float m00 = 1, m01 = 0, m02 = 0;
    float m10 = 0, m11 = 0, m12 = 1;
    float m20 = 0, m21 = -1, m22 = 0;
    float trace = m00 + m11 + m22;
    float x, y, z, w;
    if (trace > 0) {
        float s = 0.5f / sqrtf(trace + 1.0f);
        w = 0.25f / s; x = (m21 - m12) * s; y = (m02 - m20) * s; z = (m10 - m01) * s;
    } else {
        float s = 2.0f * sqrtf(1.0f + m22 - m00 - m11);
        w = (m10 - m01) / s; x = (m02 + m20) / s; y = (m12 + m21) / s; z = 0.25f * s;
    }
    q[0] = x; q[1] = y; q[2] = z; q[3] = w;
}

static void pushV(std::vector<float>& v, float px, float py, float pz, const float q[4], float u, float vv) {
    v.push_back(px); v.push_back(py); v.push_back(pz);
    v.push_back(q[0]); v.push_back(q[1]); v.push_back(q[2]); v.push_back(q[3]);
    v.push_back(1); v.push_back(1); v.push_back(1); v.push_back(1);
    v.push_back(u); v.push_back(vv);
    v.push_back(0); v.push_back(0);
}

static void createMeshPair(const StageContext& ctx, const std::vector<float>& verts, const std::vector<uint16_t>& idx,
                           MaterialInstance* mi, float cx, float cy, float cz, float hx, float hy, float hz,
                           Entity& outE, TransformManager::Instance& outTi, bool recvShadow) {
    outE = Entity{};
    outTi = 0;
    if (!ctx.engine || !ctx.scene || !mi || verts.empty() || idx.empty()) return;

    const uint32_t stride = 15 * 4;
    size_t vbBytes = (size_t)verts.size() * sizeof(float);
    void* vraw = malloc(vbBytes);
    memcpy(vraw, verts.data(), vbBytes);
    VertexBuffer* vb = VertexBuffer::Builder()
        .vertexCount((uint32_t)(verts.size() / 15))
        .bufferCount(1)
        .attribute(filament::POSITION, 0, VertexBuffer::AttributeType::FLOAT3, 0, stride)
        .attribute(filament::TANGENTS, 0, VertexBuffer::AttributeType::FLOAT4, 12, stride)
        .attribute(filament::COLOR, 0, VertexBuffer::AttributeType::FLOAT4, 28, stride)
        .attribute(filament::UV0, 0, VertexBuffer::AttributeType::FLOAT2, 44, stride)
        .attribute(filament::UV1, 0, VertexBuffer::AttributeType::FLOAT2, 52, stride)
        .build(*ctx.engine);
    backend::BufferDescriptor vbd(vraw, vbBytes, +[](void* p, size_t, void*) { free(p); }, nullptr);
    vb->setBufferAt(*ctx.engine, 0, std::move(vbd));

    size_t ibBytes = idx.size() * sizeof(uint16_t);
    void* iraw = malloc(ibBytes);
    memcpy(iraw, idx.data(), ibBytes);
    IndexBuffer* ib = IndexBuffer::Builder()
        .indexCount((uint32_t)idx.size())
        .bufferType(IndexBuffer::IndexType::USHORT)
        .build(*ctx.engine);
    backend::BufferDescriptor ibd(iraw, ibBytes, +[](void* p, size_t, void*) { free(p); }, nullptr);
    ib->setBuffer(*ctx.engine, std::move(ibd));

    outE = utils::EntityManager::get().create();
    filament::Box bb{float3(cx, cy, cz), float3(hx, hy, hz)};
    RenderableManager::Builder(1)
        .geometry(0, RenderableManager::PrimitiveType::TRIANGLES, vb, ib)
        .material(0, mi)
        .boundingBox(bb)
        .castShadows(false)
        .receiveShadows(recvShadow)
        .culling(false)
        .priority(2)
        .build(*ctx.engine, outE);
    TransformManager& tm = ctx.engine->getTransformManager();
    outTi = tm.getInstance(outE);
    if (!outTi) { tm.create(outE); outTi = tm.getInstance(outE); }
    tm.setTransform(outTi, mat4f());
    ctx.scene->addEntity(outE);
}

static Texture* makeRoadTextureLocal(const StageContext& ctx) {
    const int S = 512;
    void* raw = malloc((size_t)S * S * 4);
    if (!raw) return nullptr;
    uint8_t* buf = (uint8_t*)raw;
    for (int iy = 0; iy < S; iy++) {
        float tv = (iy + 0.5f) / S;
        for (int ix = 0; ix < S; ix++) {
            float tu = (ix + 0.5f) / S;
            float xm = (tu - 0.5f) * ROAD_W;
            float h = hashT(ix, iy);
            float n2 = hashT(ix / 5 + 13, iy / 5 + 29);
            float coarse = sinf(tu * 23.0f + tv * 11.0f) * 0.5f + sinf(tu * 7.0f - tv * 31.0f) * 0.5f;
            float pool = expf(-(xm * xm) / (2.0f * 3.4f * 3.4f));
            float a = 0.100f + 0.034f * pool + (h - 0.5f) * 0.014f + (n2 - 0.5f) * 0.020f + coarse * 0.006f;
            if (h > 0.988f) a += 0.040f;
            if (a < 0.045f) a = 0.045f;
            float ar = a * 0.97f, ag = a * 0.985f, ab = a * 1.04f;
            float edge = smoothF((fabsf(xm) - 7.0f) / 0.95f);
            ar = ar + (0.048f - ar) * edge;
            ag = ag + (0.050f - ag) * edge;
            ab = ab + (0.055f - ab) * edge;
            size_t o = ((size_t)iy * S + ix) * 4;
            // ar 在 Java 中已是 0..1 线性写进 SRGB8_A8 的数值（Java 源码直接 clamp8(ar)）
            buf[o] = clamp8(ar * 255.0f); buf[o + 1] = clamp8(ag * 255.0f); buf[o + 2] = clamp8(ab * 255.0f); buf[o + 3] = 255;
        }
    }
    return uploadRgba8Pixels(ctx, S, S, raw, true, true, false);
}

static Texture* makeLaneBaseTextureLocal(const StageContext& ctx) {
    const int W = 32, H = 64;
    void* raw = malloc((size_t)W * H * 4);
    if (!raw) return nullptr;
    uint8_t* buf = (uint8_t*)raw;
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            float h = hashT(x + 7, y + 19);
            float n2 = hashT(x / 4 + 3, y / 4 + 9);
            float a = 0.132f + (h - 0.5f) * 0.012f + (n2 - 0.5f) * 0.008f;
            int ar = (int)(clamp8(a * 0.98f)) + 2;
            int ag = (int)(clamp8(a * 0.99f)) + 2;
            int ab = (int)(clamp8(a * 1.03f)) + 3;
            size_t o = ((size_t)y * W + x) * 4;
            buf[o] = (uint8_t)std::min(255, ar);
            buf[o + 1] = (uint8_t)std::min(255, ag);
            buf[o + 2] = (uint8_t)std::min(255, ab);
            buf[o + 3] = 255;
        }
    }
    return uploadRgba8Pixels(ctx, W, H, raw, true, false, false);
}

static Texture* makeLaneTextureLocal(const StageContext& ctx) {
    const int W = 32, H = 256;
    std::vector<float> src(W * H);
    for (int iy = 0; iy < H; iy++) {
        float tv = (iy + 0.5f) / H;
        for (int ix = 0; ix < W; ix++) {
            float tu = (ix + 0.5f) / W;
            float phase = (hashT(ix / 2 + 5, 37) - 0.5f) * 0.09f;
            float v = tv + phase;
            float m = smoothF((v - 0.04f) / 0.16f) * (1.0f - smoothF((v - 0.56f) / 0.38f));
            float uSoft = smoothF(std::min(tu, 1.0f - tu) / 0.28f);
            float streak = 0.72f + 0.28f * hashT(ix / 2 + 11, 73);
            src[iy * W + ix] = 0.94f * m * uSoft * streak;
        }
    }
    // 可分离高斯模糊：横向 sigma=4.2，纵向 sigma=8.0（同 Java）
    const int RX = 10, RY = 20;
    float kx[RX * 2 + 1], ky[RY * 2 + 1];
    float sx = 0.0f, sy = 0.0f;
    for (int d = -RX; d <= RX; d++) { kx[d + RX] = expf(-(float)(d * d) / (2.0f * 4.2f * 4.2f)); sx += kx[d + RX]; }
    for (int d = -RY; d <= RY; d++) { ky[d + RY] = expf(-(float)(d * d) / (2.0f * 8.0f * 8.0f)); sy += ky[d + RY]; }
    for (int i = 0; i < RX * 2 + 1; i++) kx[i] /= sx;
    for (int i = 0; i < RY * 2 + 1; i++) ky[i] /= sy;

    std::vector<float> tmp(W * H);
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            float a = 0.0f;
            for (int d = -RX; d <= RX; d++) {
                int xx = x + d;
                if (xx >= 0 && xx < W) a += src[y * W + xx] * kx[d + RX];
            }
            tmp[y * W + x] = a;
        }
    }
    void* raw = malloc((size_t)W * H * 4);
    if (!raw) return nullptr;
    uint8_t* out = (uint8_t*)raw;
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            float a = 0.0f;
            for (int d = -RY; d <= RY; d++) {
                int yy = y + d;
                if (yy >= 0 && yy < H) a += tmp[yy * W + x] * ky[d + RY];
            }
            size_t o = ((size_t)y * W + x) * 4;
            uint8_t al = clamp8(a * 255.0f);
            out[o] = 255; out[o + 1] = 255; out[o + 2] = 255; out[o + 3] = al;
        }
    }
    return uploadRgba8Pixels(ctx, W, H, raw, false, false, false);
}

void build(const StageContext& ctx, Registry& reg, StageBundle& b) {
    (void)reg;
    Texture* roadTex = makeRoadTextureLocal(ctx);
    Texture* laneTex = makeLaneTextureLocal(ctx);
    Texture* laneBaseTex = makeLaneBaseTextureLocal(ctx);
    if (roadTex) b.ownedTextures.push_back(roadTex);
    if (laneTex) b.ownedTextures.push_back(laneTex);
    if (laneBaseTex) b.ownedTextures.push_back(laneBaseTex);

    float q[4];
    packGroundQuat(q);

    // 1. 动态沥青路面（y=0.018，z0=Z_FAR-16=-94，z1=Z_NEAR+16=46，UV.v=z/TILE_LEN）
    if (roadTex) {
        MaterialInstance* roadMI = makeStageMI(ctx, false, true, true, true, true, "tesla_road_mi");
        if (roadMI) {
            miSetTex(roadMI, "baseColorMap", roadTex, regTexSamplerRepeat());
            miSetTex(roadMI, "emissiveMap", roadTex, regTexSamplerRepeat());
            miSetI(roadMI, "baseColorIndex", 0);
            miSetI(roadMI, "emissiveIndex", 0);
            miSetRGBA(roadMI, "baseColorFactor", 1.0f, 1.0f, 1.0f, 0.70f);
            miSetF(roadMI, "metallicFactor", 0.02f);
            miSetF(roadMI, "roughnessFactor", 0.52f);
            miSetF(roadMI, "clearCoatFactor", 0.06f);
            miSetF(roadMI, "clearCoatRoughnessFactor", 0.28f);
            miSetRGB(roadMI, "emissiveFactor", 0.06f, 0.062f, 0.070f);
            miSetF(roadMI, "emissiveStrength", 1.0f);
            miSetUvScale(roadMI, "baseColorUvMatrix", "baseColorIndex", 1.0f, 1.0f, true);
            miSetUvScale(roadMI, "emissiveUvMatrix", "emissiveIndex", 1.0f, 1.0f, true);
            b.ownedMIs.push_back(roadMI);

            const float y = 0.018f, hw = ROAD_W * 0.5f;
            const float z0 = Z_FAR - 16.0f, z1 = Z_NEAR + 16.0f;
            std::vector<float> verts;
            pushV(verts, -hw, y, z0, q, 0.0f, z0 / TILE_LEN);
            pushV(verts,  hw, y, z0, q, 1.0f, z0 / TILE_LEN);
            pushV(verts,  hw, y, z1, q, 1.0f, z1 / TILE_LEN);
            pushV(verts, -hw, y, z1, q, 0.0f, z1 / TILE_LEN);
            std::vector<uint16_t> idx = {0, 2, 1, 0, 3, 2};
            TransformManager::Instance rti = 0;
            createMeshPair(ctx, verts, idx, roadMI, 0, y, (z0 + z1) * 0.5f, hw, 0.05f, (z1 - z0) * 0.5f,
                           b.roadEntity, rti, true);
            b.roadTi = rti;
            if (!b.roadEntity.isNull()) b.entities.push_back(b.roadEntity);
        }
    }

    // 2. 18 行车道虚线网格（每行含 4 条车道虚线 centers={-3LANE_X, -LANE_X, LANE_X, 3LANE_X}）
    if (laneTex) {
        const float centers[4] = {-LANE_X * 3.0f, -LANE_X, LANE_X, LANE_X * 3.0f};
        const float y = 0.0245f, hw = LANE_W * 0.5f, halfDash = 1.36f;
        b.laneRowBaseZ.resize(LANE_ROWS);
        for (int row = 0; row < LANE_ROWS; row++) {
            float zc = -92.0f + row * 8.0f;
            float z0 = zc - halfDash, z1 = zc + halfDash;
            b.laneRowBaseZ[row] = zc;

            std::vector<float> verts;
            std::vector<uint16_t> idx;
            for (int lane = 0; lane < 4; lane++) {
                float x0 = centers[lane] - hw, x1 = centers[lane] + hw;
                int baseIdx = (int)verts.size() / 15;
                pushV(verts, x0, y, z0, q, 0.0f, 0.0f);
                pushV(verts, x1, y, z0, q, 1.0f, 0.0f);
                pushV(verts, x1, y, z1, q, 1.0f, 1.0f);
                pushV(verts, x0, y, z1, q, 0.0f, 1.0f);
                uint16_t b0 = (uint16_t)baseIdx;
                idx.push_back(b0); idx.push_back((uint16_t)(b0 + 2)); idx.push_back((uint16_t)(b0 + 1));
                idx.push_back(b0); idx.push_back((uint16_t)(b0 + 3)); idx.push_back((uint16_t)(b0 + 2));
            }

            MaterialInstance* mi = makeStageMI(ctx, false, true, false, true, true, "tesla_lane_mi");
            if (!mi) continue;
            TextureSampler ls(TextureSampler::MinFilter::LINEAR, TextureSampler::MagFilter::LINEAR, TextureSampler::WrapMode::REPEAT);
            miSetTex(mi, "baseColorMap", laneBaseTex ? laneBaseTex : laneTex, ls);
            miSetI(mi, "baseColorIndex", 0);
            miSetRGBA(mi, "baseColorFactor", 1.0f, 1.0f, 1.0f, 1.0f);
            miSetF(mi, "metallicFactor", 0.0f);
            miSetF(mi, "roughnessFactor", 0.78f);
            miSetF(mi, "clearCoatFactor", 0.0f);
            miSetTex(mi, "emissiveMap", laneTex, ls);
            miSetI(mi, "emissiveIndex", 0);
            miSetRGB(mi, "emissiveFactor", 1.62f, 1.67f, 1.79f);
            miSetF(mi, "emissiveStrength", laneFade(zc));
            miSetUvScale(mi, "baseColorUvMatrix", "baseColorIndex", 1.0f, 1.0f, true);
            miSetUvScale(mi, "emissiveUvMatrix", "emissiveIndex", 1.0f, 1.0f, true);
            b.ownedMIs.push_back(mi);
            b.laneRowMIs.push_back(mi);

            Entity e = Entity{};
            TransformManager::Instance ti = 0;
            createMeshPair(ctx, verts, idx, mi, 0, y, zc, LANE_X * 3.0f + hw + 0.2f, 0.05f, halfDash + 0.5f, e, ti, false);
            b.laneRowTis.push_back(ti);
            if (!e.isNull()) b.entities.push_back(e);
        }
    }

    // 3. 预建夜·暗影 4 盏补光点光（Java applyLights 参数）
    b.lights.push_back(makePointLight(ctx, 0.96f, 0.98f, 1.00f,  0.0f, 9.6f, 0.4f, 32000.0f, 28.0f));
    b.lights.push_back(makePointLight(ctx, 0.76f, 0.82f, 0.94f, -4.6f, 3.2f, 5.4f,  5800.0f, 20.0f));
    b.lights.push_back(makePointLight(ctx, 0.86f, 0.91f, 1.00f,  4.8f, 3.6f,-5.6f,  8500.0f, 20.0f));
    b.lights.push_back(makePointLight(ctx, 0.92f, 0.95f, 1.00f,  0.0f, 1.2f, 6.4f,  2200.0f, 16.0f));

    // 初始推进一次
    float dummyRoll = 0.0f;
    advanceRoad(ctx, b, 0.0f, dummyRoll);
}

void applyLights(const StageContext& ctx, StageBundle& b) {
    if (b.lights.size() < 4 || !ctx.engine) return;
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
    setL(b.lights[0], 0.96f, 0.98f, 1.00f,  0.0f, 9.6f, 0.4f, 32000.0f, 28.0f);
    setL(b.lights[1], 0.76f, 0.82f, 0.94f, -4.6f, 3.2f, 5.4f,  5800.0f, 20.0f);
    setL(b.lights[2], 0.86f, 0.91f, 1.00f,  4.8f, 3.6f,-5.6f,  8500.0f, 20.0f);
    setL(b.lights[3], 0.92f, 0.95f, 1.00f,  0.0f, 1.2f, 6.4f,  2200.0f, 16.0f);
}

void applyGround(MaterialInstance* gmi) {
    if (!gmi) return;
    miClearAllMaps(gmi);
    miSetRGBA(gmi, "baseColorFactor", 0.010f, 0.0105f, 0.0115f, 1.0f);
    miSetF(gmi, "roughnessFactor", 0.56f);
    miSetF(gmi, "metallicFactor", 0.02f);
    miSetF(gmi, "clearCoatFactor", 0.0f);
    miSetRGB(gmi, "emissiveFactor", 0.0f, 0.0f, 0.0f);
    miSetF(gmi, "emissiveStrength", 0.0f);
}

void advanceRoad(const StageContext& ctx, StageBundle& b, float dt, float& outWheelRollDelta) {
    b.roadOffset += dt * ROAD_SPEED / TILE_LEN;
    b.roadOffset = fmodf(b.roadOffset, 1.0f);
    if (b.roadOffset < 0.0f) b.roadOffset += 1.0f;

    float shift = -b.roadOffset * TILE_LEN;
    TransformManager& tm = ctx.engine->getTransformManager();

    // 路面几何向 -Z 平移（循环长度 TILE_LEN）
    if (b.roadTi) {
        mat4f m = mat4f();
        m[3][2] = shift;
        tm.setTransform(b.roadTi, m);
    }
    // 18 行车道线：按 baseZ[r] + shift 绝对位置定位（与 Java 一致，shift 在 [-8,0] 无缝循环），并按世界 Z 渐隐亮度
    for (size_t r = 0; r < b.laneRowTis.size(); ++r) {
        TransformManager::Instance ti = b.laneRowTis[r];
        if (ti) {
            mat4f m = mat4f();
            m[3][2] = shift;
            tm.setTransform(ti, m);
        }
        if (r < b.laneRowMIs.size() && b.laneRowMIs[r]) {
            float z = b.laneRowBaseZ[r] + shift;
            float fade = laneFade(z);
            miSetF(b.laneRowMIs[r], "emissiveStrength", fade);
        }
    }

    // 车轮滚动角度增量：与 Java tickWheels 一致 wheelRollAng -= dt * ROAD_SPEED / WHEEL_R
    outWheelRollDelta = -dt * ROAD_SPEED / WHEEL_R;
}

} // namespace tesla
} // namespace stages
} // namespace rstar3d
