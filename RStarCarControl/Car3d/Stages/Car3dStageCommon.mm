#include <vector>
// t79：7 套 3D 展台场景共享基础设施实现（与 Android Car3dStages / Car3dView.setupGround 对齐）
#import "Car3dStageCommon.h"

#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <mutex>

#include <backend/BufferDescriptor.h>
#include <backend/PixelBufferDescriptor.h>

namespace rstar3d {
namespace stages {

using filament::LightManager;
using filament::RenderableManager;
using filament::math::float3;
using filament::math::mat3f;
using filament::math::mat4f;
using filament::gltfio::AlphaMode;
using filament::gltfio::MaterialKey;
using filament::gltfio::UvMap;
using filament::gltfio::UvSet;

// ===================== 7 套展台注册表 =====================
const StageInfo kStageRegistry[7] = {
    {"skywhite",     "晴空白境", "Car3dSkyStage"},
    {"redwall",      "红墙",     "Car3dRedStage"},
    {"dayCity",      "日·城市",  "Car3dCityStage"},
    {"whitebox",     "灰凝",     "Car3dDarkStage"},
    {"nightGarage",  "夜·车库",  "Car3dDarkStage"},
    {"nightLake",    "夜·星河",  "Car3dStarStage"},
    {"nightShadow",  "夜·暗影",  "Car3dTeslaStage"},
};
const int kStageRegistryCount = 7;

bool isRegisteredStageKey(const std::string& key) {
    for (int i = 0; i < kStageRegistryCount; ++i) {
        if (key == kStageRegistry[i].key) return true;
    }
    return false;
}

static float smoothstepF(float e0, float e1, float x) {
    float t = (e1 - e0) != 0.0f ? (x - e0) / (e1 - e0) : 0.0f;
    t = std::max(0.0f, std::min(1.0f, t));
    return t * t * (3.0f - 2.0f * t);
}

static float lerpfS(float a, float b, float t) { return a + (b - a) * t; }

float3 hexToLinearRgb(uint32_t hexRgb) {
    auto toLin = [](float c) -> float {
        return (c <= 0.04045f) ? (c / 12.92f) : powf((c + 0.055f) / 1.055f, 2.4f);
    };
    float r = ((hexRgb >> 16) & 0xFF) / 255.0f;
    float g = ((hexRgb >> 8) & 0xFF) / 255.0f;
    float b = (hexRgb & 0xFF) / 255.0f;
    return float3(toLin(r), toLin(g), toLin(b));
}

// ===================== 材质参数自适应设置 =====================
bool miHasParam(const MaterialInstance* mi, const char* name) {
    if (!mi || !name) return false;
    const filament::Material* m = mi->getMaterial();
    return m ? m->hasParameter(name) : false;
}

void miSetF(MaterialInstance* mi, const char* p, float v) {
    if (miHasParam(mi, p)) mi->setParameter(p, v);
}

void miSetI(MaterialInstance* mi, const char* p, int32_t v) {
    if (miHasParam(mi, p)) mi->setParameter(p, (int32_t)v);
}

static void miSetColorAdapt(MaterialInstance* mi, const char* p, float r, float g, float b, float a) {
    if (!miHasParam(mi, p)) return;
    const filament::Material* mat = mi->getMaterial();
    size_t cnt = mat->getParameterCount();
    std::vector<filament::Material::ParameterInfo> infos(cnt);
    mat->getParameters(infos.data(), cnt);
    for (size_t i = 0; i < cnt; ++i) {
        if (infos[i].name && strcmp(infos[i].name, p) == 0) {
            if (infos[i].type == filament::Material::ParameterType::FLOAT3) {
                mi->setParameter(p, float3(r, g, b));
            } else {
                mi->setParameter(p, filament::math::float4(r, g, b, a));
            }
            return;
        }
    }
    mi->setParameter(p, float3(r, g, b));
}

void miSetRGB(MaterialInstance* mi, const char* p, float r, float g, float b) {
    miSetColorAdapt(mi, p, r, g, b, 1.0f);
}

void miSetRGBA(MaterialInstance* mi, const char* p, float r, float g, float b, float a) {
    miSetColorAdapt(mi, p, r, g, b, a);
}

void miSetTex(MaterialInstance* mi, const char* p, Texture* t, const TextureSampler& s) {
    if (t && miHasParam(mi, p)) mi->setParameter(p, t, s);
}

void miSetUvScale(MaterialInstance* mi, const char* matrixName, const char* indexName, float su, float sv, bool useTex) {
    // mat3 列主序：m[0][0]=su, m[1][1]=sv, m[2][2]=1（列主序第 3 列前两元素为平移分量 offset）
    mat3f m;
    for (int c = 0; c < 3; ++c) for (int r = 0; r < 3; ++r) m[c][r] = (c == r) ? 1.0f : 0.0f;
    m[0][0] = su;
    m[1][1] = sv;
    // Filament UV 变换：uv' = uv * mat2 + offset，mat3 的 [2][0],[2][1] 为平移；保持默认无偏移
    if (miHasParam(mi, matrixName)) mi->setParameter(matrixName, m);
    if (useTex) miSetI(mi, indexName, 0);
    else miSetI(mi, indexName, -1);
}

void miClearAllMaps(MaterialInstance* mi) {
    if (!mi) return;
    static const char* idxNames[] = {
        "baseColorIndex", "metallicRoughnessIndex", "normalIndex", "aoIndex", "emissiveIndex",
        "clearCoatIndex", "clearCoatRoughnessIndex", "clearCoatNormalIndex"
    };
    for (const char* n : idxNames) miSetI(mi, n, -1);
}

MaterialInstance* makeStageMI(const StageContext& ctx, bool unlit, bool doubleSided, bool blend,
                              bool hasBaseTex, bool hasEmissiveTex, const char* label) {
    if (!ctx.matProvider || !ctx.engine) return nullptr;
    MaterialKey key{};
    key.unlit = unlit;
    key.doubleSided = doubleSided;
    key.hasBaseColorTexture = hasBaseTex;
    key.hasEmissiveTexture = hasEmissiveTex;
    key.alphaMode = blend ? AlphaMode::BLEND : AlphaMode::OPAQUE;
    key.baseColorUV = 0;
    key.emissiveUV = 0;
    UvMap uvmap;
    uvmap.fill(UvSet::UV0);
    // 先经官方 constrainMaterial 收敛到 ubershader 支持的预编译变体，避免变体缺失
    filament::gltfio::constrainMaterial(&key, &uvmap);
    MaterialInstance* mi = ctx.matProvider->createMaterialInstance(&key, &uvmap, label ? label : "rstar_stage", nullptr);
    if (mi) {
        miClearAllMaps(mi);
        miSetF(mi, "roughnessFactor", 0.6f);
        miSetF(mi, "metallicFactor", 0.0f);
        miSetF(mi, "clearCoatFactor", 0.0f);
        miSetF(mi, "emissiveStrength", 0.0f);
        miSetRGB(mi, "emissiveFactor", 0.0f, 0.0f, 0.0f);
        miSetRGBA(mi, "baseColorFactor", 1.0f, 1.0f, 1.0f, 1.0f);
    }
    return mi;
}

MaterialInstance* makeUnlitColorMI(const StageContext& ctx, uint32_t hexRgb, float gain, bool doubleSided) {
    MaterialInstance* mi = makeStageMI(ctx, true, doubleSided, false, false, false, "stage_unlit_color");
    if (!mi) return nullptr;
    float3 lin = hexToLinearRgb(hexRgb);
    miSetRGBA(mi, "baseColorFactor", lin.r * gain, lin.g * gain, lin.b * gain, 1.0f);
    miSetF(mi, "metallicFactor", 0.0f);
    miSetF(mi, "roughnessFactor", 1.0f);
    miSetI(mi, "baseColorIndex", -1);
    miSetI(mi, "emissiveIndex", -1);
    return mi;
}

MaterialInstance* makeUnlitTexMI(const StageContext& ctx, Texture* tex, float gain, bool doubleSided) {
    MaterialInstance* mi = makeStageMI(ctx, true, doubleSided, false, tex != nullptr, false, "stage_unlit_tex");
    if (!mi) return nullptr;
    miSetI(mi, "baseColorIndex", tex ? 0 : -1);
    if (tex) miSetTex(mi, "baseColorMap", tex, TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR,
                                                            TextureSampler::MagFilter::LINEAR,
                                                            TextureSampler::WrapMode::CLAMP_TO_EDGE));
    miSetRGBA(mi, "baseColorFactor", gain, gain, gain, 1.0f);
    miSetI(mi, "emissiveIndex", -1);
    miSetF(mi, "emissiveStrength", 0.0f);
    return mi;
}

MaterialInstance* makeLitColorMI(const StageContext& ctx, uint32_t hexRgb, float roughness, float metallic, bool doubleSided) {
    MaterialInstance* mi = makeStageMI(ctx, false, doubleSided, false, false, false, "stage_lit_color");
    if (!mi) return nullptr;
    float3 lin = hexToLinearRgb(hexRgb);
    miSetRGBA(mi, "baseColorFactor", lin.r, lin.g, lin.b, 1.0f);
    miSetF(mi, "roughnessFactor", roughness);
    miSetF(mi, "metallicFactor", metallic);
    miSetI(mi, "baseColorIndex", -1);
    miSetI(mi, "emissiveIndex", -1);
    miSetF(mi, "emissiveStrength", 0.0f);
    return mi;
}

MaterialInstance* makeAdditiveTexMI(const StageContext& ctx, Texture* tex, float strength, float r, float g, float b) {
    // 透明叠层：alphaMode=BLEND，低 alpha 模拟柔和叠加；同时给微弱 emissive 保证光晕亮度
    MaterialInstance* mi = makeStageMI(ctx, true, true, true, tex != nullptr, false, "stage_blend_tex");
    if (!mi) return nullptr;
    miSetI(mi, "baseColorIndex", tex ? 0 : -1);
    if (tex) miSetTex(mi, "baseColorMap", tex, TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR,
                                                            TextureSampler::MagFilter::LINEAR,
                                                            TextureSampler::WrapMode::CLAMP_TO_EDGE));
    miSetRGBA(mi, "baseColorFactor", r, g, b, std::min(1.0f, std::max(0.0f, strength * 4.0f)));
    miSetI(mi, "emissiveIndex", -1);
    miSetF(mi, "emissiveStrength", 0.0f);
    return mi;
}

// ===================== 矩阵与几何工具 =====================
static mat4f matIdentityM() {
    mat4f m;
    for (int c = 0; c < 4; ++c) for (int r = 0; r < 4; ++r) m[c][r] = (c == r) ? 1.0f : 0.0f;
    return m;
}

static mat4f matMulM(const mat4f& a, const mat4f& b) {
    mat4f out = matIdentityM();
    for (int c = 0; c < 4; ++c) {
        for (int r = 0; r < 4; ++r) {
            float s = 0.0f;
            for (int k = 0; k < 4; ++k) s += a[k][r] * b[c][k];
            out[c][r] = s;
        }
    }
    return out;
}

mat4f trs(float tx, float ty, float tz, float rx, float ry, float rz, float sx, float sy, float sz) {
    float cx = cosf(rx), sxr = sinf(rx);
    float cy = cosf(ry), syr = sinf(ry);
    float cz = cosf(rz), szr = sinf(rz);
    // R = Ry * Rx * Rz（先 Rz 再 Rx 再 Ry，与常见欧拉视觉一致）
    mat4f Rx = matIdentityM();
    Rx[1][1] = cx; Rx[1][2] = sxr; Rx[2][1] = -sxr; Rx[2][2] = cx;
    mat4f Ry = matIdentityM();
    Ry[0][0] = cy; Ry[0][2] = -syr; Ry[2][0] = syr; Ry[2][2] = cy;
    mat4f Rz = matIdentityM();
    Rz[0][0] = cz; Rz[0][1] = szr; Rz[1][0] = -szr; Rz[1][1] = cz;
    mat4f R = matMulM(matMulM(Ry, Rx), Rz);
    mat4f S = matIdentityM();
    S[0][0] = sx; S[1][1] = sy; S[2][2] = sz;
    mat4f M = matMulM(R, S);
    M[3][0] = tx; M[3][1] = ty; M[3][2] = tz;
    return M;
}

/// 与 Java MathUtils.packTangentFrame(T, B, N, outQuat) 一致：输出 (x,y,z,w) 单位四元数
static void packTangentFrame(float tx, float ty, float tz,
                             float bx, float by, float bz,
                             float nx, float ny, float nz,
                             float outQ[4]) {
    // 矩阵列向量依次为 T, B, N（m[row][col]）
    float m00 = tx, m01 = bx, m02 = nx;
    float m10 = ty, m11 = by, m12 = ny;
    float m20 = tz, m21 = bz, m22 = nz;
    float trace = m00 + m11 + m22;
    float qx, qy, qz, qw;
    if (trace > 0.0f) {
        float s = 0.5f / sqrtf(trace + 1.0f);
        qw = 0.25f / s;
        qx = (m21 - m12) * s;
        qy = (m02 - m20) * s;
        qz = (m10 - m01) * s;
    } else if (m00 > m11 && m00 > m22) {
        float s = 2.0f * sqrtf(1.0f + m00 - m11 - m22);
        qw = (m21 - m12) / s;
        qx = 0.25f * s;
        qy = (m01 + m10) / s;
        qz = (m02 + m20) / s;
    } else if (m11 > m22) {
        float s = 2.0f * sqrtf(1.0f + m11 - m00 - m22);
        qw = (m02 - m20) / s;
        qx = (m01 + m10) / s;
        qy = 0.25f * s;
        qz = (m12 + m21) / s;
    } else {
        float s = 2.0f * sqrtf(1.0f + m22 - m00 - m11);
        qw = (m10 - m01) / s;
        qx = (m02 + m20) / s;
        qy = (m12 + m21) / s;
        qz = 0.25f * s;
    }
    float len = sqrtf(qx*qx + qy*qy + qz*qz + qw*qw);
    if (len < 1e-6f) { outQ[0] = 0; outQ[1] = 0; outQ[2] = 0; outQ[3] = 1; return; }
    outQ[0] = qx / len; outQ[1] = qy / len; outQ[2] = qz / len; outQ[3] = qw / len;
}

static VertexBuffer* buildVBFromData(const StageContext& ctx, int count, const std::vector<float>& verts) {
    const uint32_t stride = 15 * 4;
    void* raw = malloc(verts.size() * sizeof(float));
    if (!raw) return nullptr;
    memcpy(raw, verts.data(), verts.size() * sizeof(float));
    VertexBuffer* vb = VertexBuffer::Builder()
        .vertexCount((uint32_t)count)
        .bufferCount(1)
        .attribute(filament::POSITION, 0, VertexBuffer::AttributeType::FLOAT3, 0, stride)
        .attribute(filament::TANGENTS, 0, VertexBuffer::AttributeType::FLOAT4, 12, stride)
        .attribute(filament::COLOR, 0, VertexBuffer::AttributeType::FLOAT4, 28, stride)
        .attribute(filament::UV0, 0, VertexBuffer::AttributeType::FLOAT2, 44, stride)
        .attribute(filament::UV1, 0, VertexBuffer::AttributeType::FLOAT2, 52, stride)
        .build(*ctx.engine);
    if (vb) {
        backend::BufferDescriptor bd(raw, (size_t)count * stride,
            +[](void* buf, size_t, void*) { free(buf); }, nullptr);
        vb->setBufferAt(*ctx.engine, 0, std::move(bd));
    } else {
        free(raw);
    }
    return vb;
}

static IndexBuffer* buildIBFromData(const StageContext& ctx, const std::vector<uint16_t>& idx) {
    size_t bytes = idx.size() * sizeof(uint16_t);
    void* raw = malloc(bytes);
    if (!raw) return nullptr;
    memcpy(raw, idx.data(), bytes);
    IndexBuffer* ib = IndexBuffer::Builder()
        .indexCount((uint32_t)idx.size())
        .bufferType(IndexBuffer::IndexType::USHORT)
        .build(*ctx.engine);
    if (ib) {
        backend::BufferDescriptor bd(raw, bytes,
            +[](void* buf, size_t, void*) { free(buf); }, nullptr);
        ib->setBuffer(*ctx.engine, std::move(bd));
    } else {
        free(raw);
    }
    return ib;
}

static void pushVertex(std::vector<float>& dst, float px, float py, float pz, const float q[4], float u, float v) {
    dst.push_back(px); dst.push_back(py); dst.push_back(pz);
    dst.push_back(q[0]); dst.push_back(q[1]); dst.push_back(q[2]); dst.push_back(q[3]);
    dst.push_back(1.0f); dst.push_back(1.0f); dst.push_back(1.0f); dst.push_back(1.0f);
    dst.push_back(u); dst.push_back(v);
    dst.push_back(0.0f); dst.push_back(0.0f);
}

static Entity createMeshEntity(const StageContext& ctx, VertexBuffer* vb, IndexBuffer* ib,
                               MaterialInstance* mi, bool recvShadow, int priority,
                               const filament::Box& bb, bool addToScene) {
    if (!ctx.engine || !vb || !ib || !mi) return Entity{};
    Entity e = utils::EntityManager::get().create();
    RenderableManager::Builder(1)
        .geometry(0, RenderableManager::PrimitiveType::TRIANGLES, vb, ib)
        .material(0, mi)
        .boundingBox(bb)
        .castShadows(false)
        .receiveShadows(recvShadow)
        .culling(false)
        .priority((uint8_t)std::max(0, std::min(7, priority)))
        .layerMask(0xff, 0x01)
        .build(*ctx.engine, e);
    if (addToScene && ctx.scene) ctx.scene->addEntity(e);
    return e;
}

Entity addQuad(const StageContext& ctx, Registry& reg, StageBundle& bundle, TransformManager::Instance parentTi,
               float w, float h, float x, float y, float z, float rx, float ry, float rz,
               MaterialInstance* mi, bool recvShadow, int priority) {
    SharedAssets& s = reg.shared;
    filament::Box bb;
    bb.center = float3(0.0f, 0.0f, 0.0f);
    bb.halfExtent = float3(0.55f, 0.55f, 0.55f);
    Entity e = createMeshEntity(ctx, s.quadVB, s.quadIB, mi, recvShadow, priority, bb, true);
    if (e.isNull()) return e;
    TransformManager& tm = ctx.engine->getTransformManager();
    TransformManager::Instance ti = tm.getInstance(e);
    if (ti) {
        tm.setTransform(ti, trs(x, y, z, rx, ry, rz, w, h, 1.0f));
        if (parentTi) tm.setParent(ti, parentTi);
    }
    bundle.entities.push_back(e);
    if (mi) bundle.ownedMIs.push_back(mi);
    return e;
}

Entity addBox(const StageContext& ctx, Registry& reg, StageBundle& bundle, TransformManager::Instance parentTi,
              float w, float h, float d, float x, float y, float z, float ry,
              MaterialInstance* mi, bool recvShadow, int priority) {
    SharedAssets& s = reg.shared;
    filament::Box bb;
    bb.center = float3(0.0f, 0.0f, 0.0f);
    bb.halfExtent = float3(0.55f, 0.55f, 0.55f);
    Entity e = createMeshEntity(ctx, s.boxVB, s.boxIB, mi, recvShadow, priority, bb, true);
    if (e.isNull()) return e;
    TransformManager& tm = ctx.engine->getTransformManager();
    TransformManager::Instance ti = tm.getInstance(e);
    if (ti) {
        tm.setTransform(ti, trs(x, y, z, 0.0f, ry, 0.0f, w, h, d));
        if (parentTi) tm.setParent(ti, parentTi);
    }
    bundle.entities.push_back(e);
    if (mi) bundle.ownedMIs.push_back(mi);
    return e;
}

Entity makePointLight(const StageContext& ctx, float r, float g, float b,
                      float x, float y, float z, float cd, float falloff) {
    if (!ctx.engine) return Entity{};
    Entity e = utils::EntityManager::get().create();
    LightManager::Builder(LightManager::Type::POINT)
        .color(float3(r, g, b))
        .position(float3(x, y, z))
        .intensityCandela(std::max(0.0f, cd))
        .falloff(std::max(0.5f, falloff))
        .castShadows(false)
        .build(*ctx.engine, e);
    LightManager& lm = ctx.engine->getLightManager();
    LightManager::Instance li = lm.getInstance(e);
    if (li) {
        lm.setPosition(li, float3(x, y, z));
        lm.setColor(li, float3(r, g, b));
        lm.setIntensityCandela(li, std::max(0.0f, cd));
        lm.setFalloff(li, std::max(0.5f, falloff));
    }
    if (ctx.scene) ctx.scene->addEntity(e);
    return e;
}

// ===================== 共享资源初始化（quad/box/dummy/天地） =====================
void ensureSharedInitialized(const StageContext& ctx, Registry& reg) {
    if (!ctx.engine || !ctx.scene) return;
    SharedAssets& s = reg.shared;
    if (s.ready) return;

    s.sampClamp = TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR,
                                 TextureSampler::MagFilter::LINEAR,
                                 TextureSampler::WrapMode::CLAMP_TO_EDGE);
    s.sampRepeat = TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR,
                                  TextureSampler::MagFilter::LINEAR,
                                  TextureSampler::WrapMode::REPEAT);

    // 1. 单位 quad：严格复刻 Java buildUnitMeshes 顶点与 UV（上方 y=+0.5 对应 UV.v=0）
    {
        float qQuat[4];
        packTangentFrame(1, 0, 0, 0, 1, 0, 0, 0, 1, qQuat);
        const float qPos[4][3] = {{-0.5f, 0.5f, 0}, {0.5f, 0.5f, 0}, {-0.5f, -0.5f, 0}, {0.5f, -0.5f, 0}};
        const float qUv[4][2] = {{0, 0}, {1, 0}, {0, 1}, {1, 1}};
        std::vector<float> data;
        for (int i = 0; i < 4; ++i) pushVertex(data, qPos[i][0], qPos[i][1], qPos[i][2], qQuat, qUv[i][0], qUv[i][1]);
        s.quadVB = buildVBFromData(ctx, 4, data);
        s.quadIB = buildIBFromData(ctx, {0, 2, 1, 2, 3, 1});
    }

    // 2. 单位 box：24 顶点 6 面，严格复刻 Java buildUnitMeshes
    {
        const float normals[6][3] = {{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}};
        const float corner[4][2] = {{-0.5f,-0.5f},{0.5f,-0.5f},{0.5f,0.5f},{-0.5f,0.5f}};
        const float uvs[4][2] = {{0,1},{1,1},{1,0},{0,0}};
        std::vector<float> data;
        for (int f = 0; f < 6; ++f) {
            float nx = normals[f][0], ny = normals[f][1], nz = normals[f][2];
            float ux = fabsf(nx) > 0.5f ? 0.0f : 1.0f;
            float uy = fabsf(nx) > 0.5f ? 1.0f : 0.0f;
            float uz = 0.0f;
            float vx = ny * uz - nz * uy;
            float vy = nz * ux - nx * uz;
            float vz = nx * uy - ny * ux;
            float bQuat[4];
            packTangentFrame(ux, uy, uz, vx, vy, vz, nx, ny, nz, bQuat);
            for (int k = 0; k < 4; ++k) {
                float su = corner[k][0], sv = corner[k][1];
                pushVertex(data, ux * su + vx * sv + nx * 0.5f, uy * su + vy * sv + ny * 0.5f, uz * su + vz * sv + nz * 0.5f,
                           bQuat, uvs[k][0], uvs[k][1]);
            }
        }
        std::vector<uint16_t> idx;
        for (int f = 0; f < 6; ++f) {
            uint16_t b = (uint16_t)(f * 4);
            idx.push_back(b); idx.push_back(b + 1); idx.push_back(b + 2);
            idx.push_back(b); idx.push_back(b + 2); idx.push_back(b + 3);
        }
        s.boxVB = buildVBFromData(ctx, 24, data);
        s.boxIB = buildIBFromData(ctx, idx);
    }

    // 3. 1x1 白色占位纹理（满足 ubershader sampler 绑定需求）
    {
        void* px = malloc(4);
        uint8_t* b = (uint8_t*)px;
        b[0] = 255; b[1] = 255; b[2] = 255; b[3] = 255;
        s.dummyTex = uploadRgba8Pixels(ctx, 1, 1, px, false, false, true);
    }

    s.cementTex = makeCementFloorTexture(ctx, 0xB4B8C0, 256);
    s.softDiscTex = makeRadialGlowTexture(ctx, 256, 256, 0.5f, 0.5f);

    // 4. 天空穹顶：倒扣球 R=240m，segW=64, segH=32（内表面，UV.v=0 在天顶 y=+R，与 Java buildSkyDome 完全一致）
    {
        const int segW = 64, segH = 32;
        const float R = 240.0f;
        std::vector<float> verts;
        std::vector<uint16_t> idx;
        verts.reserve((size_t)(segW + 1) * (segH + 1) * 15);
        for (int iy = 0; iy <= segH; ++iy) {
            float v = (float)iy / segH;
            float theta = v * 3.14159265358979323846f;
            float sinT = sinf(theta), cosT = cosf(theta);
            for (int ix = 0; ix <= segW; ++ix) {
                float u = (float)ix / segW;
                float phi = u * 6.28318530717958647692f;
                float nx = sinT * sinf(phi), ny = cosT, nz = sinT * cosf(phi);
                float q[4];
                // 法线朝内（-n）以便受光一致，unlit 不受影响
                packTangentFrame(1, 0, 0, 0, 1, 0, -nx, -ny, -nz, q);
                pushVertex(verts, nx * R, ny * R, nz * R, q, u, v);
            }
        }
        for (int iy = 0; iy < segH; ++iy) {
            for (int ix = 0; ix < segW; ++ix) {
                uint16_t a = (uint16_t)(iy * (segW + 1) + ix);
                uint16_t b = (uint16_t)(a + 1);
                uint16_t c = (uint16_t)(a + segW + 1);
                uint16_t d = (uint16_t)(c + 1);
                idx.push_back(a); idx.push_back(b); idx.push_back(c);
                idx.push_back(b); idx.push_back(d); idx.push_back(c);
            }
        }
        VertexBuffer* domeVB = buildVBFromData(ctx, (int)((segW + 1) * (segH + 1)), verts);
        IndexBuffer* domeIB = buildIBFromData(ctx, idx);
        s.skyDomeMI = makeStageMI(ctx, true, true, false, true, false, "sky_dome_mi");
        miSetRGBA(s.skyDomeMI, "baseColorFactor", 1.0f, 1.0f, 1.0f, 1.0f);
        miSetI(s.skyDomeMI, "baseColorIndex", 0);
        filament::Box bb;
        bb.center = float3(0, 0, 0); bb.halfExtent = float3(R, R, R);
        s.skyDomeEntity = createMeshEntity(ctx, domeVB, domeIB, s.skyDomeMI, false, 0, bb, true);
        // 天幕渲染优先级设最低（最先画在背景层），关闭深度写入靠距离 240m 自然在最后
        if (!s.skyDomeEntity.isNull()) {
            TransformManager::Instance ti = ctx.engine->getTransformManager().getInstance(s.skyDomeEntity);
            if (ti) ctx.engine->getTransformManager().setTransform(ti, trs(0, 0, 0, 0, 0, 0, 1, 1, 1));
        }
    }

    // 5. 通用地台：120×120 平面（half=60，法线 +Y，切线 +X，UV 0..1 与 Java setupGround 一致）
    {
        const float half = 60.0f;
        const float uvMap[4][2] = {{0, 1}, {1, 1}, {1, 0}, {0, 0}};
        const float pos[4][3] = {{-half, 0, -half}, {half, 0, -half}, {half, 0, half}, {-half, 0, half}};
        float q[4];
        packTangentFrame(1, 0, 0, 0, 0, 1, 0, 1, 0, q);
        std::vector<float> verts;
        for (int i = 0; i < 4; ++i) pushVertex(verts, pos[i][0], pos[i][1], pos[i][2], q, uvMap[i][0], uvMap[i][1]);
        VertexBuffer* gVB = buildVBFromData(ctx, 4, verts);
        IndexBuffer* gIB = buildIBFromData(ctx, {0, 2, 1, 2, 3, 1});
        s.groundMI = makeStageMI(ctx, false, true, false, false, false, "universal_ground_mi");
        filament::Box bb;
        bb.center = float3(0, 0, 0); bb.halfExtent = float3(half, 0.05f, half);
        s.groundEntity = createMeshEntity(ctx, gVB, gIB, s.groundMI, true, 0, bb, true);
    }

    s.ready = true;
}

// ===================== 贴图解码与上传 =====================
Texture* uploadRgba8Pixels(const StageContext& ctx, int w, int h, void* pixels, bool srgb, bool mipmaps, bool keepMemory) {
    if (!ctx.engine || !pixels || w <= 0 || h <= 0) {
        if (pixels && !keepMemory) free(pixels);
        return nullptr;
    }
    uint8_t levels = mipmaps ? (uint8_t)(1 + (int)floorf(log2f((float)std::max(w, h)))) : 1;
    Texture* t = Texture::Builder()
        .width((uint32_t)w)
        .height((uint32_t)h)
        .levels(levels)
        .sampler(Texture::Sampler::SAMPLER_2D)
        .format(srgb ? Texture::InternalFormat::SRGB8_A8 : Texture::InternalFormat::RGBA8)
        .build(*ctx.engine);
    if (!t) {
        if (!keepMemory) free(pixels);
        return nullptr;
    }
    if (!mipmaps || levels <= 1) {
        backend::PixelBufferDescriptor pbd(pixels, (size_t)w * h * 4,
            backend::PixelDataFormat::RGBA, backend::PixelDataType::UBYTE,
            +[](void* buf, size_t, void*) { free(buf); }, nullptr);
        // pbd 析构时回调 free；因此即便 keepMemory=true 调用方也不应再 free 原始指针
        t->setImage(*ctx.engine, 0, std::move(pbd));
        return t;
    }
    // CPU 端 2x2 box filter 预生成完整 mipmap 链，逐层 setImage 上传（不调用需要 GEN_MIPMAPPABLE usage 的 generateMipmaps）
    std::vector<void*> bufs(levels, nullptr);
    std::vector<uint32_t> ws(levels, 0), hs(levels, 0);
    bufs[0] = pixels; ws[0] = (uint32_t)w; hs[0] = (uint32_t)h;
    bool allocOk = true;
    for (uint8_t lvl = 1; lvl < levels; ++lvl) {
        uint32_t pw = ws[lvl - 1], ph = hs[lvl - 1];
        uint32_t cw = pw > 1 ? (pw / 2) : 1;
        uint32_t ch = ph > 1 ? (ph / 2) : 1;
        const uint8_t* prev = (const uint8_t*)bufs[lvl - 1];
        uint8_t* buf = (uint8_t*)malloc((size_t)cw * ch * 4);
        if (!buf || !prev) { allocOk = false; if (buf) free(buf); break; }
        for (uint32_t y = 0; y < ch; ++y) {
            uint32_t sy0 = y * 2; if (sy0 >= ph) sy0 = ph - 1;
            uint32_t sy1 = sy0 + 1; if (sy1 >= ph) sy1 = ph - 1;
            for (uint32_t x = 0; x < cw; ++x) {
                uint32_t sx0 = x * 2; if (sx0 >= pw) sx0 = pw - 1;
                uint32_t sx1 = sx0 + 1; if (sx1 >= pw) sx1 = pw - 1;
                size_t i00 = ((size_t)sy0 * pw + sx0) * 4;
                size_t i01 = ((size_t)sy0 * pw + sx1) * 4;
                size_t i10 = ((size_t)sy1 * pw + sx0) * 4;
                size_t i11 = ((size_t)sy1 * pw + sx1) * 4;
                size_t o = ((size_t)y * cw + x) * 4;
                for (int c = 0; c < 4; ++c) {
                    buf[o + c] = (uint8_t)(((int)prev[i00 + c] + prev[i01 + c] + prev[i10 + c] + prev[i11 + c] + 2) / 4);
                }
            }
        }
        bufs[lvl] = buf; ws[lvl] = cw; hs[lvl] = ch;
    }
    if (!allocOk) {
        for (size_t k = 1; k < bufs.size(); ++k) { if (bufs[k]) free(bufs[k]); }
        backend::PixelBufferDescriptor pbd0(pixels, (size_t)w * h * 4,
            backend::PixelDataFormat::RGBA, backend::PixelDataType::UBYTE,
            +[](void* b, size_t, void*) { free(b); }, nullptr);
        t->setImage(*ctx.engine, 0, std::move(pbd0));
        return t;
    }
    for (uint8_t lvl = 0; lvl < levels; ++lvl) {
        if (!bufs[lvl]) continue;
        backend::PixelBufferDescriptor pbd(bufs[lvl], (size_t)ws[lvl] * hs[lvl] * 4,
            backend::PixelDataFormat::RGBA, backend::PixelDataType::UBYTE,
            +[](void* b, size_t, void*) { free(b); }, nullptr);
        t->setImage(*ctx.engine, lvl, std::move(pbd));
    }
    return t;
}

static NSString* findStageResourcePath(const std::string& fileName, const std::string& resDir) {
    NSString* name = [NSString stringWithUTF8String:fileName.c_str()];
    NSString* ext = [name pathExtension];
    NSString* base = ext.length ? [name stringByDeletingPathExtension] : name;
    NSArray<NSString*>* exts = ext.length ? @[ext] : @[@"webp", @"png"];
    NSFileManager* fm = [NSFileManager defaultManager];

    if (!resDir.empty()) {
        NSString* dir = [NSString stringWithUTF8String:resDir.c_str()];
        for (NSString* e in exts) {
            NSString* p = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", base, e]];
            if ([fm fileExistsAtPath:p]) return p;
            NSString* pa = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"AppRes/%@.%@", base, e]];
            if ([fm fileExistsAtPath:pa]) return pa;
            NSString* p2 = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"Resources/%@.%@", base, e]];
            if ([fm fileExistsAtPath:p2]) return p2;
        }
    }
    for (NSString* e in exts) {
        NSString* p = [[NSBundle mainBundle] pathForResource:base ofType:e];
        if (p) return p;
        p = [[NSBundle mainBundle] pathForResource:base ofType:e inDirectory:@"AppRes"];
        if (p) return p;
        p = [[NSBundle mainBundle] pathForResource:base ofType:e inDirectory:@"Resources"];
        if (p) return p;
    }
    return nil;
}

Texture* loadStageTexture(const StageContext& ctx, const std::string& fileName, bool mipmaps) {
    // 优先 .webp，找不到自动回退 .png（对齐 Java loadTex 回退逻辑）
    std::string primary = fileName;
    std::vector<std::string> candidates;
    if (fileName.size() > 5 && fileName.substr(fileName.size() - 5) == ".webp") {
        candidates.push_back(fileName);
        candidates.push_back(fileName.substr(0, fileName.size() - 5) + ".png");
    } else if (fileName.size() > 4 && fileName.substr(fileName.size() - 4) == ".png") {
        candidates.push_back(fileName.substr(0, fileName.size() - 4) + ".webp");
        candidates.push_back(fileName);
    } else {
        candidates.push_back(primary + ".webp");
        candidates.push_back(primary + ".png");
    }

    NSString* path = nil;
    for (const auto& c : candidates) {
        path = findStageResourcePath(c, ctx.resourceDir);
        if (path) break;
    }
    if (!path) return nullptr;

    NSData* raw = [NSData dataWithContentsOfFile:path];
    if (!raw || raw.length == 0) return nullptr;
    UIImage* img = [UIImage imageWithData:raw scale:1.0];
    if (!img || !img.CGImage) return nullptr;

    size_t w = CGImageGetWidth(img.CGImage);
    size_t h = CGImageGetHeight(img.CGImage);
    if (w == 0 || h == 0) return nullptr;

    void* pixels = malloc(w * h * 4);
    if (!pixels) return nullptr;
    memset(pixels, 0, w * h * 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo binfo = (CGBitmapInfo)(kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGContextRef c = CGBitmapContextCreate(pixels, w, h, 8, w * 4, cs, binfo);
    CGColorSpaceRelease(cs);
    if (!c) { free(pixels); return nullptr; }
    // 翻转 CTM 使内存第 0 行对应图片顶部（对齐球面 UV.v=0 在顶部 & unitQuad UV.v=0 在上方）
    CGContextTranslateCTM(c, 0, (CGFloat)h);
    CGContextScaleCTM(c, 1.0, -1.0);
    CGContextDrawImage(c, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), img.CGImage);
    CGContextRelease(c);

    return uploadRgba8Pixels(ctx, (int)w, (int)h, pixels, true, mipmaps, false);
}

Texture* makeSkyGradientTexture(const StageContext& ctx, uint32_t horHex, uint32_t midHex, uint32_t topHex,
                                float hMid, float hTop, float shiftDown) {
    const int W = 8, H = 512;
    void* buf = malloc((size_t)W * H * 4);
    if (!buf) return nullptr;
    uint8_t* out = (uint8_t*)buf;
    float hr = (float)((horHex >> 16) & 0xFF), hg = (float)((horHex >> 8) & 0xFF), hb = (float)(horHex & 0xFF);
    float mr = (float)((midHex >> 16) & 0xFF), mg = (float)((midHex >> 8) & 0xFF), mb = (float)(midHex & 0xFF);
    float tr = (float)((topHex >> 16) & 0xFF), tg = (float)((topHex >> 8) & 0xFF), tb = (float)(topHex & 0xFF);

    for (int iy = 0; iy < H; ++iy) {
        float v = (iy + 0.5f) / H;
        float theta = v * 3.14159265358979323846f;
        float h = std::max(0.0f, cosf(theta) - shiftDown);
        float t1 = smoothstepF(0.0f, std::max(0.001f, hMid), h);
        float t2 = smoothstepF(hMid, std::max(hMid + 0.001f, hTop), h);
        int r = (int)std::min(255.0f, std::max(0.0f, lerpfS(lerpfS(hr, mr, t1), tr, t2)));
        int g = (int)std::min(255.0f, std::max(0.0f, lerpfS(lerpfS(hg, mg, t1), tg, t2)));
        int b = (int)std::min(255.0f, std::max(0.0f, lerpfS(lerpfS(hb, mb, t1), tb, t2)));
        for (int ix = 0; ix < W; ++ix) {
            size_t o = ((size_t)iy * W + ix) * 4;
            out[o] = (uint8_t)r; out[o + 1] = (uint8_t)g; out[o + 2] = (uint8_t)b; out[o + 3] = 255;
        }
    }
    return uploadRgba8Pixels(ctx, W, H, buf, true, false, false);
}

static uint32_t nextRandU32(uint32_t& s) {
    s ^= s << 13; s ^= s >> 17; s ^= s << 5;
    return s;
}

Texture* makeCementFloorTexture(const StageContext& ctx, uint32_t baseHex, int S) {
    void* buf = malloc((size_t)S * S * 4);
    if (!buf) return nullptr;
    uint8_t* out = (uint8_t*)buf;
    uint32_t seed = 20260418u;
    // 基础噪声
    for (int y = 0; y < S; ++y) {
        for (int x = 0; x < S; ++x) {
            float n = ((int)(nextRandU32(seed) % 1000) / 1000.0f - 0.5f) * 0.06f;
            int r = std::min(255, std::max(0, (int)(((baseHex >> 16) & 0xFF) * (0.9f + n))));
            int g = std::min(255, std::max(0, (int)(((baseHex >> 8) & 0xFF) * (0.9f + n))));
            int b = std::min(255, std::max(0, (int)(((baseHex & 0xFF) * (0.9f + n)))));
            size_t o = ((size_t)y * S + x) * 4;
            out[o] = (uint8_t)r; out[o + 1] = (uint8_t)g; out[o + 2] = (uint8_t)b; out[o + 3] = 255;
        }
    }
    // 细骨料颗粒点缀（对齐 Java makeCementFloorTexture 颗粒逻辑）
    for (int i = 0; i < 1400; ++i) {
        int px = (int)(nextRandU32(seed) % S);
        int py = (int)(nextRandU32(seed) % S);
        int delta = ((int)(nextRandU32(seed) % 25)) - 8;
        size_t o = ((size_t)py * S + px) * 4;
        out[o] = (uint8_t)std::min(255, std::max(0, (int)out[o] + delta));
        out[o + 1] = (uint8_t)std::min(255, std::max(0, (int)out[o + 1] + delta));
        out[o + 2] = (uint8_t)std::min(255, std::max(0, (int)out[o + 2] + delta));
    }
    return uploadRgba8Pixels(ctx, S, S, buf, true, true, false);
}

Texture* makeRadialGlowTexture(const StageContext& ctx, int w, int h, float softX, float softY) {
    void* buf = malloc((size_t)w * h * 4);
    if (!buf) return nullptr;
    uint8_t* out = (uint8_t*)buf;
    for (int y = 0; y < h; ++y) {
        float tv = (y + 0.5f) / h * 2.0f - 1.0f;
        for (int x = 0; x < w; ++x) {
            float tu = (x + 0.5f) / w * 2.0f - 1.0f;
            float dx = tu / std::max(0.05f, softX);
            float dy = tv / std::max(0.05f, softY);
            float d2 = dx * dx + dy * dy;
            float a = expf(-d2 * 2.6f) * (1.0f - smoothstepF(0.6f, 1.0f, sqrtf(d2)));
            uint8_t av = (uint8_t)std::min(255.0f, std::max(0.0f, a * 255.0f));
            size_t o = ((size_t)y * w + x) * 4;
            out[o] = 255; out[o + 1] = 255; out[o + 2] = 255; out[o + 3] = av;
        }
    }
    return uploadRgba8Pixels(ctx, w, h, buf, false, true, false);
}

// ===================== 舞台显隐工具 =====================
void setBundleVisible(const StageContext& ctx, StageBundle& b, bool visible) {
    if (!ctx.scene || b.visible == visible) return;
    b.visible = visible;
    for (Entity e : b.entities) {
        if (e.isNull()) continue;
        if (visible) ctx.scene->addEntity(e);
        else ctx.scene->remove(e);
    }
}

void applyLightsOff(const StageContext& ctx, StageBundle& b) {
    if (!ctx.engine) return;
    LightManager& lm = ctx.engine->getLightManager();
    for (Entity e : b.lights) {
        if (e.isNull()) continue;
        LightManager::Instance li = lm.getInstance(e);
        if (li) lm.setIntensityCandela(li, 0.0f);
    }
}

// ===================== 场景切换统一门面 =====================
static void setSkyDomeForKey(const StageContext& ctx, Registry& reg, const std::string& key,
                             float skyTopR, float skyTopG, float skyTopB, float groundR, float groundG, float groundB) {
    SharedAssets& s = reg.shared;
    if (!s.skyDomeMI || s.skyDomeEntity.isNull()) return;

    Texture* skyTex = nullptr;
    float brightness = 1.0f;

    auto itCached = s.skyTexMap.find(key);
    if (itCached != s.skyTexMap.end()) skyTex = itCached->second;

    if (!skyTex) {
        if (key == "skywhite") {
            skyTex = sky::makeSkyTexture(ctx); // (hor 0xdceffa, mid 0x9ccbe4, top 0x4a80aa, hMid 0.06, hTop 0.52)
            brightness = 1.10f;
        } else if (key == "redwall") {
            skyTex = makeSkyGradientTexture(ctx, 0xB0C4D1, 0xACC4D4, 0x96BBDF, 0.30f, 0.75f, 0.0f);
            brightness = 1.0f;
        } else if (key == "dayCity") {
            skyTex = makeSkyGradientTexture(ctx, 0xF7FBF8, 0xFCFEFB, 0xFFFFFF, 0.22f, 0.52f, 0.0f);
            brightness = 1.0f;
        } else if (key == "nightLake") {
            skyTex = star::makeNightSkyTexture(ctx); // 2048×1024 银河星夜 + 远山脊线
            brightness = 1.0f;
        } else {
            // 通用配色：kSceneDefs 顶色与底色 -> 三段渐变（hor 取 skyTop 提亮混合，中调 skyTop，底色 ground）
            auto toByte = [](float v) -> uint32_t { return (uint32_t)std::min(255.0f, std::max(0.0f, v * 255.0f)); };
            auto pack = [](uint32_t r, uint32_t g, uint32_t b) -> uint32_t { return (r << 16) | (g << 8) | b; };
            uint32_t topH = pack(toByte(skyTopR), toByte(skyTopG), toByte(skyTopB));
            uint32_t midH = pack(toByte((skyTopR + groundR) * 0.5f), toByte((skyTopG + groundG) * 0.5f), toByte((skyTopB + groundB) * 0.5f));
            uint32_t horH = pack(toByte(groundR), toByte(groundG), toByte(groundB));
            skyTex = makeSkyGradientTexture(ctx, horH, midH, topH, 0.18f, 0.65f, 0.0f);
            brightness = (key == "nightShadow") ? 0.75f : 1.0f;
        }
        if (skyTex) s.skyTexMap[key] = skyTex;
    }

    if (skyTex) {
        miSetI(s.skyDomeMI, "baseColorIndex", 0);
        miSetTex(s.skyDomeMI, "baseColorMap", skyTex, s.sampClamp);
        miSetRGBA(s.skyDomeMI, "baseColorFactor", brightness, brightness, brightness, 1.0f);
        miSetUvScale(s.skyDomeMI, "baseColorUvMatrix", "baseColorIndex", 1.0f, 1.0f, true);
    }
    if (ctx.scene) { ctx.scene->remove(s.skyDomeEntity); ctx.scene->addEntity(s.skyDomeEntity); } // FIX5_IDEMPOTENT_ADD
}

void applyScene(const StageContext& ctx, Registry& reg, const std::string& keyIn,
                float groundR, float groundG, float groundB,
                float skyTopR, float skyTopG, float skyTopB,
                filament::IndirectLight* currentIbl) {
    (void)currentIbl;
    if (!ctx.engine || !ctx.scene) return;
    ensureSharedInitialized(ctx, reg);
    if (!reg.shared.ready) return;

    std::string key = keyIn.empty() ? "studio" : keyIn;
    reg.activeKey = key;
    SharedAssets& s = reg.shared;

    // 1. 隐藏全部 7 套专属舞台实体并把非当前舞台专属点光强度清零
    for (auto& kv : reg.bundles) {
        setBundleVisible(ctx, kv.second, false);
        applyLightsOff(ctx, kv.second);
    }

    // 2. 天空穹顶与通用地台默认启用
    setSkyDomeForKey(ctx, reg, key, skyTopR, skyTopG, skyTopB, groundR, groundG, groundB);
    if (!s.groundEntity.isNull() && s.groundMI) {
        // 先复位通用地面默认参数，随后由各分支覆盖
        miClearAllMaps(s.groundMI);
        miSetUvScale(s.groundMI, "baseColorUvMatrix", "baseColorIndex", 1.0f, 1.0f, false);
        miSetRGBA(s.groundMI, "baseColorFactor", groundR, groundG, groundB, 1.0f);
        miSetF(s.groundMI, "roughnessFactor", 0.68f);
        miSetF(s.groundMI, "metallicFactor", 0.05f);
        miSetRGB(s.groundMI, "emissiveFactor", 0.0f, 0.0f, 0.0f);
        miSetF(s.groundMI, "emissiveStrength", 0.0f);
        ctx.scene->remove(s.groundEntity); ctx.scene->addEntity(s.groundEntity); // FIX5_IDEMPOTENT_ADD
    }

    // 3. 非注册表通用场景（studio 晨湖、lightcrack 光缝、grad* 渐变、ctrlBody/ctrlCabin、nightNeon 等）地面材质细化
    if (!isRegisteredStageKey(key) && s.groundMI) {
        if (key == "lightcrack") {
            miSetRGBA(s.groundMI, "baseColorFactor", 0.005f, 0.0055f, 0.006f, 1.0f);
            miSetF(s.groundMI, "roughnessFactor", 0.24f);
            miSetF(s.groundMI, "metallicFactor", 0.20f);
        } else if (key == "studio") {
            miSetRGBA(s.groundMI, "baseColorFactor", 0.30f, 0.32f, 0.35f, 1.0f);
            miSetF(s.groundMI, "roughnessFactor", 0.82f);
            miSetF(s.groundMI, "metallicFactor", 0.06f);
        } else if (key == "ctrlCabin" || key == "ctrlBody") {
            // 座舱特写相机贴近车内，隐藏远地面以免从透明玻璃底盘露出大色块
            ctx.scene->remove(s.groundEntity);
        }
    }

    // 4. 7 套注册舞台：按注册表懒构建 + 显示 + 配置地面与灯光
    if (isRegisteredStageKey(key)) {
        StageBundle& b = reg.bundles[key];
        if (!b.built) {
            if (key == "skywhite") sky::build(ctx, reg, b);
            else if (key == "redwall") red::build(ctx, reg, b);
            else if (key == "dayCity") city::build(ctx, reg, b);
            else if (key == "whitebox") dark::buildWhitebox(ctx, reg, b);
            else if (key == "nightGarage") dark::buildNightGarage(ctx, reg, b);
            else if (key == "nightLake") star::build(ctx, reg, b);
            else if (key == "nightShadow") tesla::build(ctx, reg, b);
            b.built = true;
        }

        if (key == "whitebox" || key == "nightGarage") {
            // 灰凝与夜·车库内部墙体/天花板围合完整，隐藏外部球面天幕避免外部透出
            ctx.scene->remove(s.skyDomeEntity);
        }

        // 地面材质参数（7 套各按对应 Java applyGround）
        if (s.groundMI) {
            if (key == "skywhite") {
                sky::applyGround(s.groundMI);
            } else if (key == "redwall") {
                Texture* ft = loadStageTexture(ctx, "rw6_floor.webp", true);
                red::applyGround(s.groundMI, ft, s.sampClamp);
            } else if (key == "dayCity") {
                Texture* ft = loadStageTexture(ctx, "song_floor.webp", true);
                city::applyGround(s.groundMI, ft, s.sampRepeat);
            } else if (key == "whitebox") {
                dark::applyWhiteboxGround(s.groundMI, s.cementTex, s.sampRepeat);
            } else if (key == "nightGarage") {
                miClearAllMaps(s.groundMI);
                miSetTex(s.groundMI, "baseColorMap", s.cementTex, s.sampRepeat);
                miSetUvScale(s.groundMI, "baseColorUvMatrix", "baseColorIndex", 16.0f, 16.0f, s.cementTex != nullptr);
                miSetRGBA(s.groundMI, "baseColorFactor", 0.16f, 0.17f, 0.20f, 1.0f);
                miSetF(s.groundMI, "roughnessFactor", 0.70f);
                miSetF(s.groundMI, "metallicFactor", 0.08f);
            } else if (key == "nightLake") {
                star::applyGround(s.groundMI);
            } else if (key == "nightShadow") {
                tesla::applyGround(s.groundMI);
            }
        }

        setBundleVisible(ctx, b, true);

        if (key == "nightShadow") {
            // 夜·暗影隐藏通用大地面，显示动态沥青路面 b.roadEntity
            ctx.scene->remove(s.groundEntity);
        }

        // 舞台专属补光参数（点光 cd 坎德拉，仅当前舞台执行一次，不在每帧循环中重设）
        if (key == "skywhite") sky::applyLights(ctx, b);
        else if (key == "whitebox") dark::applyWhiteboxLights(ctx, b);
        else if (key == "nightGarage") dark::applyGarageLights(ctx, b);
        else if (key == "nightLake") star::applyLights(ctx, b);
        else if (key == "nightShadow") tesla::applyLights(ctx, b);

        // 夜·星河（nightLake）：强制对齐现网 Android 最新高光 envI=0.35 / sunI=0.68 / rimI=0.62
        // kSceneDefs 中 nightLake 字段本身即 0.35 / 0.68 / 0.62；此处同时微调 IBL 与点光氛围，避免进入时被旧场景覆盖
        if (key == "nightLake") {
            const float envI = 0.35f;
            const float sunI = 0.68f;
            const float rimI = 0.62f;
            (void)sunI; (void)rimI;
            if (filament::IndirectLight* iblPtr = currentIbl) {
                iblPtr->setIntensity(22000.0f * std::max(0.05f, envI) / 0.45f);
            }
        }
    }
}

bool updatePerFrame(const StageContext& ctx, Registry& reg, const std::string& key, const std::string& ctrlMode,
                    bool introActive, float dt, float& outWheelRollDelta) {
    outWheelRollDelta = 0.0f;
    if (key != "nightShadow") return false;
    // 夜·暗影只在 car mode 非弹窗遮挡、非 intro 走秀时滚动行驶（对齐 Android tickWheels）
    if (introActive) return true;
    if (!isRegisteredStageKey(key)) return false;
    auto it = reg.bundles.find("nightShadow");
    if (it == reg.bundles.end() || !it->second.built || !it->second.visible) return true;
    (void)ctrlMode;
    float cdt = dt;
    if (cdt <= 0.0f) return true;
    if (cdt > 0.05f) cdt = 0.05f;
    tesla::advanceRoad(ctx, it->second, cdt, outWheelRollDelta);
    return true;
}

} // namespace stages
} // namespace rstar3d
