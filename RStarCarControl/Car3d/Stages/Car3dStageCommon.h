// t79：7 套 3D 展台场景共享基础设施与统一调度门面（纯 C++，供 ObjC++ 与 Stages/*.mm 使用）
#pragma once

#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

#include <filament/Engine.h>
#include <filament/Scene.h>
#include <filament/View.h>
#include <filament/TransformManager.h>
#include <filament/RenderableManager.h>
#include <filament/LightManager.h>
#include <filament/IndirectLight.h>
#include <filament/MaterialInstance.h>
#include <filament/Texture.h>
#include <filament/TextureSampler.h>
#include <filament/VertexBuffer.h>
#include <filament/IndexBuffer.h>
#include <filament/Box.h>
#include <gltfio/MaterialProvider.h>
#include <math/mat3.h>
#include <math/mat4.h>
#include <math/vec3.h>
#include <utils/Entity.h>
#include <utils/EntityManager.h>

namespace math = filament::math;
namespace backend = filament::backend;

namespace rstar3d {
namespace stages {

using filament::Engine;
using filament::Scene;
using filament::TransformManager;
using filament::MaterialInstance;
using filament::Texture;
using filament::TextureSampler;
using filament::VertexBuffer;
using filament::IndexBuffer;
using utils::Entity;

/// 传给全部 Stage 的运行时上下文（不持有所有权）
struct StageContext {
    Engine* engine = nullptr;
    Scene* scene = nullptr;
    filament::gltfio::MaterialProvider* matProvider = nullptr;
    std::string resourceDir; // 主 bundle 资源根目录（可空，内部自动回退 NSBundle）
};

/// 7 套展台注册表项（全部在 Stages/ 中注册）
struct StageInfo {
    const char* key;        // 场景 key（与 window.Car3d.setScene 参数一致）
    const char* nameZh;     // 中文名
    const char* stageClass; // 对应 Android 实现类
};

/// 7 套展台注册表：skywhite / redwall / dayCity / whitebox / nightGarage / nightLake / nightShadow
extern const StageInfo kStageRegistry[7];
extern const int kStageRegistryCount;
bool isRegisteredStageKey(const std::string& key);

/// 跨场景共享的 mesh / 采样器 / 天幕 / 通用地台资源（每个引擎实例一份）
struct SharedAssets {
    bool ready = false;
    VertexBuffer* quadVB = nullptr;   // 单位 quad（1×1，UV 左上为 (0,0)）
    IndexBuffer* quadIB = nullptr;
    VertexBuffer* boxVB = nullptr;    // 单位 box（1×1×1，6 面）
    IndexBuffer* boxIB = nullptr;
    Texture* dummyTex = nullptr;
    Texture* cementTex = nullptr;     // 程序生成混凝土噪点贴图
    Texture* softDiscTex = nullptr;   // 径向柔光贴图（地面光池/雾带/车底软影）
    TextureSampler sampClamp;
    TextureSampler sampRepeat;

    Entity skyDomeEntity = Entity{};     // R=240 倒扣球天幕（全场景共享，按场景换贴图与亮度）
    MaterialInstance* skyDomeMI = nullptr;
    std::unordered_map<std::string, Texture*> skyTexMap;

    Entity groundEntity = Entity{};      // 120×120 通用地台（全场景共享，按场景配地面参数）
    MaterialInstance* groundMI = nullptr;
};

/// 每套专属展台懒构建后的资源包（切场景只增删实体，不反复重建几何，杜绝闪烁）
struct StageBundle {
    bool built = false;
    bool visible = false;
    std::vector<Entity> entities;                 // 舞台几何 renderable 实体
    std::vector<Entity> lights;                   // 舞台专属点光实体（仅当前舞台加入 scene）
    std::vector<MaterialInstance*> ownedMIs;      // 模块自建 MI（由 Registry 析构/引擎销毁管理）
    std::vector<Texture*> ownedTextures;          // 模块自建贴图

    // nightShadow（TeslaStage）动态参数
    Entity roadEntity = Entity{};
    TransformManager::Instance roadTi;
    std::vector<TransformManager::Instance> laneRowTis;
    std::vector<MaterialInstance*> laneRowMIs;
    std::vector<float> laneRowBaseZ;
    float roadOffset = 0.0f;
};

struct Registry {
    SharedAssets shared;
    std::unordered_map<std::string, StageBundle> bundles;
    std::string activeKey = "studio";
};

/// 初始化共享 VB/IB/材质与天地 mesh（首次 applyScene 时懒初始化，幂等）
void ensureSharedInitialized(const StageContext& ctx, Registry& reg);

// ================= 材质与几何工具（各 Stage 与 Common 共用） =================
bool miHasParam(const MaterialInstance* mi, const char* name);
void miSetF(MaterialInstance* mi, const char* p, float v);
void miSetI(MaterialInstance* mi, const char* p, int32_t v);
void miSetRGB(MaterialInstance* mi, const char* p, float r, float g, float b);
void miSetRGBA(MaterialInstance* mi, const char* p, float r, float g, float b, float a);
void miSetTex(MaterialInstance* mi, const char* p, Texture* t, const TextureSampler& s);
void miSetUvScale(MaterialInstance* mi, const char* matrixName, const char* indexName, float su, float sv, bool useTex);
void miClearAllMaps(MaterialInstance* mi);

/// 基于 gltfio UbershaderProvider + constrainMaterial 构建材质实例（无需 .filamat 文件）
MaterialInstance* makeStageMI(const StageContext& ctx, bool unlit, bool doubleSided, bool blend,
                              bool hasBaseTex, bool hasEmissiveTex, const char* label);

MaterialInstance* makeUnlitColorMI(const StageContext& ctx, uint32_t hexRgb, float gain, bool doubleSided);
MaterialInstance* makeUnlitTexMI(const StageContext& ctx, Texture* tex, float gain, bool doubleSided);
MaterialInstance* makeLitColorMI(const StageContext& ctx, uint32_t hexRgb, float roughness, float metallic, bool doubleSided);
MaterialInstance* makeAdditiveTexMI(const StageContext& ctx, Texture* tex, float strength, float r, float g, float b);

/// sRGB 8bit 色转线性 RGB
filament::math::float3 hexToLinearRgb(uint32_t hexRgb);

/// 工具：构建 Transform（平移 * Rx * Ry * Rz * Scale，弧度，列主序 mat4f）
filament::math::mat4f trs(float tx, float ty, float tz, float rx, float ry, float rz, float sx, float sy, float sz);

/// 添加 quad（单位 quad 缩放定位；w/h 尺寸，x/y/z 位置，rx/ry/rz 弧度旋转，priority 渲染优先级）
Entity addQuad(const StageContext& ctx, Registry& reg, StageBundle& bundle, filament::TransformManager::Instance parentTi,
               float w, float h, float x, float y, float z, float rx, float ry, float rz,
               MaterialInstance* mi, bool recvShadow, int priority);
Entity addBox(const StageContext& ctx, Registry& reg, StageBundle& bundle, filament::TransformManager::Instance parentTi,
              float w, float h, float d, float x, float y, float z, float ry,
              MaterialInstance* mi, bool recvShadow, int priority);

/// 点光源：color(r,g,b) 线性色、位置 (x,y,z)、强度 cd 坎德拉、falloff 米；cd<=0 即关灯
Entity makePointLight(const StageContext& ctx, float r, float g, float b, float x, float y, float z, float cd, float falloff);

/// 把 bundle 中实体批量加入/移出 scene（幂等切换）
void setBundleVisible(const StageContext& ctx, StageBundle& b, bool visible);
void applyLightsOff(const StageContext& ctx, StageBundle& b); // 将灯光 cd 设 0 以彻底熄灭

// ================= 贴图加载与程序贴图 =================
Texture* loadStageTexture(const StageContext& ctx, const std::string& fileName, bool mipmaps); // 优先 .webp 回退 .png
Texture* makeSkyGradientTexture(const StageContext& ctx, uint32_t horHex, uint32_t midHex, uint32_t topHex,
                                float hMid, float hTop, float shiftDown);
Texture* makeCementFloorTexture(const StageContext& ctx, uint32_t baseHex, int size);
Texture* makeRadialGlowTexture(const StageContext& ctx, int w, int h, float softX, float softY);
Texture* uploadRgba8Pixels(const StageContext& ctx, int w, int h, void* pixels, bool srgb, bool mipmaps, bool keepMemory);

// ================= 7 套专属 Stage 构建/材质/灯光接口（在各 Stage*.mm 实现） =================
namespace sky { void build(const StageContext& ctx, Registry& reg, StageBundle& b); void applyGround(MaterialInstance* gmi); void applyLights(const StageContext& ctx, StageBundle& b); Texture* makeSkyTexture(const StageContext& ctx); }
namespace red { void build(const StageContext& ctx, Registry& reg, StageBundle& b); void applyGround(MaterialInstance* gmi, Texture* floorTex, const TextureSampler& samp); }
namespace city { void build(const StageContext& ctx, Registry& reg, StageBundle& b); void applyGround(MaterialInstance* gmi, Texture* floorTex, const TextureSampler& samp); }
namespace dark {
    void buildWhitebox(const StageContext& ctx, Registry& reg, StageBundle& b);
    void buildNightGarage(const StageContext& ctx, Registry& reg, StageBundle& b);
    void applyWhiteboxGround(MaterialInstance* gmi, Texture* wbTex, const TextureSampler& samp);
    void applyWhiteboxLights(const StageContext& ctx, StageBundle& b);
    void applyGarageLights(const StageContext& ctx, StageBundle& b);
}
namespace star { void build(const StageContext& ctx, Registry& reg, StageBundle& b); void applyGround(MaterialInstance* gmi); void applyLights(const StageContext& ctx, StageBundle& b); Texture* makeNightSkyTexture(const StageContext& ctx); }
namespace tesla {
    void build(const StageContext& ctx, Registry& reg, StageBundle& b);
    void applyGround(MaterialInstance* gmi);
    void applyLights(const StageContext& ctx, StageBundle& b);
    void advanceRoad(const StageContext& ctx, StageBundle& b, float dt, float& outWheelRollDelta);
}

/// 场景切换统一入口：7 套专属展台注册表驱动 + 其余场景（晨湖/光缝/霓虹/控制页等）通用天地适配
void applyScene(const StageContext& ctx, Registry& reg, const std::string& key,
                float groundR, float groundG, float groundB,
                float skyTopR, float skyTopG, float skyTopB,
                filament::IndirectLight* currentIbl);

/// 每帧推进展台动态效果（目前为 nightShadow 行驶路面与车轮滚动；intro 时不叠加行驶位移）
/// 返回是否仍需高频动态渲染（供宿主禁用空闲休眠参考）
bool updatePerFrame(const StageContext& ctx, Registry& reg, const std::string& key, const std::string& ctrlMode,
                    bool introActive, float dt, float& outWheelRollDelta);

} // namespace stages
} // namespace rstar3d
