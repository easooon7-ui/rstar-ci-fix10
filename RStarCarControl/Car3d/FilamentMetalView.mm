#import "FilamentBridge.h"
#import "Car3dHeadLamp.h"

#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <CoreGraphics/CoreGraphics.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include <filament/Engine.h>
#include <filament/Renderer.h>
#include <filament/Scene.h>
#include <filament/View.h>
#include <filament/Camera.h>
#include <filament/SwapChain.h>
#include <filament/TransformManager.h>
#include <filament/RenderableManager.h>
#include <filament/LightManager.h>
#include <filament/Material.h>
#include <filament/MaterialInstance.h>
#include <filament/Texture.h>
#include <filament/TextureSampler.h>
#include <filament/IndirectLight.h>
#include <filament/ColorGrading.h>
#include <filament/RenderTarget.h>
#include <filament/Options.h>
#include <filament/Box.h>
#include <filament/Viewport.h>

#include <gltfio/AssetLoader.h>
#include <gltfio/ResourceLoader.h>
#include <gltfio/FilamentAsset.h>
#include <gltfio/MaterialProvider.h>
#include <gltfio/materials/uberarchive.h>

#include <filament-iblprefilter/IBLPrefilterContext.h>

#include <math/mat4.h>
#include <math/mat3.h>
#include <math/vec3.h>
#include <math/vec4.h>
#include <utils/Entity.h>
#include <utils/EntityManager.h>

#include "Car3dGeneratedTables.h"
#include "Stages/Car3dStageCommon.h"

namespace math = filament::math;
namespace backend = filament::backend;

@interface RStarCar3dCore (RStarInternalSnapshot)
- (void)rstar_handleSnapshotImage:(UIImage*)img;
- (void)rstar_completeSnapshotData:(nullable NSData*)data;
@end

namespace {

using filament::Camera;
using filament::ColorGrading;
using filament::Engine;
using filament::IndirectLight;
using filament::LightManager;
using filament::MaterialInstance;
using filament::RenderTarget;
using filament::RenderableManager;
using filament::Renderer;
using filament::Scene;
using filament::SwapChain;
using filament::Texture;
using filament::TextureSampler;
using filament::TransformManager;
using filament::View;
using math::float3;
using math::float4;
using math::mat3f;
using math::mat4f;
using math::double3;
using utils::Entity;
using rstar3d::kTailRoles;
using rstar3d::kTailAlbTrim;
using rstar3d::kTailEmiTrim;

constexpr float kPi = 3.14159265358979323846f;
float deg2rad(float d) { return d * (kPi / 180.0f); }
float rad2deg(float r) { return r * (180.0f / kPi); }
float clamp01(float v) { return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v); }
float clampf(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }
float lerpf(float a, float b, float t) { return a + (b - a) * t; }
float smooth01(float t) { t = clamp01(t); return t * t * (3.0f - 2.0f * t); }

std::string lowerStr(const std::string& s) {
    std::string out = s;
    std::transform(out.begin(), out.end(), out.begin(), [](unsigned char c) { return (char)std::tolower(c); });
    return out;
}
bool startsWith(const std::string& s, const std::string& p) { return s.size() >= p.size() && s.compare(0, p.size(), p) == 0; }
bool endsWith(const std::string& s, const std::string& p) { return s.size() >= p.size() && s.compare(s.size() - p.size(), p.size(), p) == 0; }

std::vector<std::string> splitStr(const std::string& s, char delim) {
    std::vector<std::string> out;
    std::string cur;
    for (char c : s) {
        if (c == delim) { out.push_back(cur); cur.clear(); }
        else { cur.push_back(c); }
    }
    out.push_back(cur);
    return out;
}

mat4f matIdentity() {
    mat4f m;
    for (int c = 0; c < 4; ++c) for (int r = 0; r < 4; ++r) m[c][r] = (c == r) ? 1.0f : 0.0f;
    return m;
}
mat4f matMul(const mat4f& a, const mat4f& b) {
    mat4f o;
    for (int c = 0; c < 4; ++c) {
        for (int r = 0; r < 4; ++r) {
            float s = 0.0f;
            for (int k = 0; k < 4; ++k) s += a[k][r] * b[c][k];
            o[c][r] = s;
        }
    }
    return o;
}
mat4f matT(float x, float y, float z) {
    mat4f m = matIdentity();
    m[3][0] = x; m[3][1] = y; m[3][2] = z;
    return m;
}
mat4f matRotX(float rad) {
    mat4f m = matIdentity();
    float c = cosf(rad), s = sinf(rad);
    m[1][1] = c; m[1][2] = s;
    m[2][1] = -s; m[2][2] = c;
    return m;
}
mat4f matRotY(float rad) {
    mat4f m = matIdentity();
    float c = cosf(rad), s = sinf(rad);
    m[0][0] = c; m[0][2] = -s;
    m[2][0] = s; m[2][2] = c;
    return m;
}
mat4f matRotZ(float rad) {
    mat4f m = matIdentity();
    float c = cosf(rad), s = sinf(rad);
    m[0][0] = c; m[0][1] = s;
    m[1][0] = -s; m[1][1] = c;
    return m;
}

float3 hexToLinear(const std::string& hexIn) {
    std::string h = hexIn;
    if (!h.empty() && h[0] == '#') h = h.substr(1);
    if (h.size() < 6) return float3(0.5f, 0.5f, 0.5f);
    auto toByte = [](const std::string& sub) -> float {
        unsigned int v = 0;
        if (sscanf(sub.c_str(), "%x", &v) != 1) return 0.0f;
        return (float)(v & 0xff) / 255.0f;
    };
    float sr = toByte(h.substr(0, 2)), sg = toByte(h.substr(2, 2)), sb = toByte(h.substr(4, 2));
    auto lin = [](float c) { return c <= 0.04045f ? c / 12.92f : powf((c + 0.055f) / 1.055f, 2.4f); };
    return float3(lin(sr), lin(sg), lin(sb));
}

// 角色识别：与 Android lampRole / roleOf 逐字对齐
std::string lampRoleName(const std::string& e) {
    if (startsWith(e, "Zone_")) {
        if (startsWith(e, "Zone_Tail_") && endsWith(e, "_Top")) return "REAR_TURN";
        if (startsWith(e, "Zone_Tail_Out")) return "REAR_GLASS";
        if (startsWith(e, "Zone_Tail_In")) return "REAR_STRIP";
        if (startsWith(e, "Zone_Tail_Bowl")) return "REAR_GLASS";
        if (startsWith(e, "Zone_Tail_Strip_Glass")) return "REAR_TURN";
        if (startsWith(e, "Zone_Tail_Strip")) return "REAR_STRIP";
        if (startsWith(e, "Zone_Tail_Turn")) return "REAR_TURN";
        if (startsWith(e, "Zone_Tail_Fog")) return "REAR_FOG";
        if (startsWith(e, "Zone_Front_Amber_L")) return "FRONT_AMBER_L";
        if (startsWith(e, "Zone_Front_Amber_R")) return "FRONT_AMBER_R";
        if (startsWith(e, "Zone_Front_Amber")) return "FRONT_AMBER";
        if (e == "HeadBeam_L" || e == "HeadBeam_R") return "HEAD_BEAM";
        if (startsWith(e, "Zone_Front")) return "FRONT";
        if (startsWith(e, "Zone_RearOut")) return "REAR_OUT";
        if (startsWith(e, "Zone_RearIn")) return "REAR_IN";
        if (startsWith(e, "Zone_RearSide")) return "REAR_SIDE";
        if (startsWith(e, "Zone_Brake")) return "STOP";
        if (startsWith(e, "Zone_Mirror_L")) return "TURN_L";
        if (startsWith(e, "Zone_Mirror_R")) return "TURN_R";
    }
    if (e == "Trunk_Lamp_Int" || e == "Trunk_Body_TailLmap") return "REAR";
    if (e == "Lamp_Int" || e == "Lamp_Glass" || e == "Lamp_ChromePlastic") return "FRONT";
    if (e == "Body_HeightStopLight") return "STOP";
    if (e == "Door_RF_LightGlass" || e == "Door_RF_TurnSignal") return "TURN_R";
    if (e == "Door_LF_LightGlass" || e == "Door_LF_TurnSignal") return "TURN_L";
    return "";
}

bool isCabinKeepEntity(const std::string& n) {
    if (n == "FrontSeat01_Cloth" || n == "FrontSeat02_Cloth" || n == "RearSeat_Cloth") return true;
    if (startsWith(n, "FrontSeat") || startsWith(n, "RearSeat")) return n.find("ChromePlastic") == std::string::npos;
    if (startsWith(n, "Body_Leather") || startsWith(n, "Body_ChromePlastic_Internal") || startsWith(n, "SteeringWheel")) return true;
    if (startsWith(n, "Body_Int") || startsWith(n, "Body_CenterConsole")) return true;
    return false;
}

// 灯效时序 bin 结构
struct LampOp { uint8_t op; uint8_t groupIdx; float a, b, c; };
struct LampFrame { std::vector<LampOp> ops; };

// 参数安全设置辅助（全部经 hasParameter 守卫，绝不触发 Filament 未知参数断言）
bool miHas(const MaterialInstance* mi, const char* p) {
    if (!mi) return false;
    const filament::Material* m = mi->getMaterial();
    return m && m->hasParameter(p);
}
void setF(MaterialInstance* mi, const char* p, float v) { if (miHas(mi, p)) mi->setParameter(p, v); }
void setI(MaterialInstance* mi, const char* p, int v) { if (miHas(mi, p)) mi->setParameter(p, (int32_t)v); }
// 按材质声明的真实参数分量数（float3 或 float4）自适应传值，缓存查询结果避免运行时开销
inline void setColorParam(MaterialInstance* mi, const char* p, float r, float g, float b, float a) {
    if (!miHas(mi, p)) return;
    const filament::Material* mat = mi->getMaterial();
    static std::unordered_map<std::string, int> sCompCache;
    std::string key = std::to_string(reinterpret_cast<uintptr_t>(mat)) + "|" + p;
    int comps = 0;
    auto it = sCompCache.find(key);
    if (it != sCompCache.end()) {
        comps = it->second;
    } else {
        size_t cnt = mat->getParameterCount();
        std::vector<filament::Material::ParameterInfo> infos(cnt);
        size_t got = mat->getParameters(infos.data(), cnt);
        for (size_t i = 0; i < got; ++i) {
            if (infos[i].name && !infos[i].isSampler && strcmp(infos[i].name, p) == 0) {
                using PT = decltype(infos[i].type);
                if (infos[i].type == PT::FLOAT3) comps = 3;
                else if (infos[i].type == PT::FLOAT4) comps = 4;
                break;
            }
        }
        if (comps == 0) comps = (a == 1.0f) ? 4 : 4;
        sCompCache[key] = comps;
    }
    if (comps == 3) mi->setParameter(p, float3(r, g, b));
    else mi->setParameter(p, float4(r, g, b, a));
}
void setF3(MaterialInstance* mi, const char* p, float r, float g, float b) { setColorParam(mi, p, r, g, b, 1.0f); }
void setF4(MaterialInstance* mi, const char* p, float r, float g, float b, float a) { setColorParam(mi, p, r, g, b, a); }
void setTex(MaterialInstance* mi, const char* p, Texture* t, const TextureSampler& s) {
    if (t && miHas(mi, p)) mi->setParameter(p, t, s);
}
void setMat3(MaterialInstance* mi, const char* p, const mat3f& m) { if (miHas(mi, p)) mi->setParameter(p, m); }

// 前向声明：C++ 渲染状态主体
struct RStar3dState {
    Engine* engine = nullptr;
    Renderer* renderer = nullptr;
    Scene* scene = nullptr;
    Camera* camera = nullptr;
    View* view = nullptr;
    SwapChain* swapChain = nullptr;
    ColorGrading* colorGrading = nullptr;
    IndirectLight* ibl = nullptr;

    __weak CAMetalLayer* metalLayer = nil;
    bool engineReady = false;
    bool modelLoaded = false;
    bool themeLight = false;
    bool pausedFlag = false;
    bool homeDragAllowed = true;
    float homeScrollY = 0.0f, homeScrollMx = 0.0f;
    // t79：Stages/ 7 套专属展台运行时上下文与缓存注册表
    rstar3d::stages::StageContext stageCtx;
    rstar3d::stages::Registry stageReg;
    std::string homeStageKey; // 首页所选 7 套舞台记忆（控制页返回 home 时恢复）

    // IBL 预滤波上下文与滤镜长期持有
    std::unique_ptr<::IBLPrefilterContext> iblCtx;
    std::unique_ptr<::IBLPrefilterContext::EquirectangularToCubemap> iblE2c;
    std::unique_ptr<::IBLPrefilterContext::IrradianceFilter> iblIrr;
    std::unique_ptr<::IBLPrefilterContext::SpecularFilter> iblSpec;

    filament::gltfio::MaterialProvider* matProvider = nullptr;
    filament::gltfio::AssetLoader* assetLoader = nullptr;
    std::unique_ptr<filament::gltfio::ResourceLoader> resourceLoader;
    filament::gltfio::FilamentAsset* asset = nullptr;

    // 纹理与采样器
    Texture* texIntBase = nullptr;
    Texture* texIntDrl = nullptr;
    Texture* texIntLow = nullptr;
    Texture* texChromeBase = nullptr;
    Texture* texChromeEmis = nullptr;
    Texture* texFlakeNormal = nullptr;
    TextureSampler sampLinear = TextureSampler(TextureSampler::MinFilter::LINEAR, TextureSampler::MagFilter::LINEAR, TextureSampler::WrapMode::CLAMP_TO_EDGE);
    TextureSampler sampMip = TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR, TextureSampler::MagFilter::LINEAR, TextureSampler::WrapMode::CLAMP_TO_EDGE);
    TextureSampler sampFlake = TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR, TextureSampler::MagFilter::LINEAR, TextureSampler::WrapMode::REPEAT);

    // 灯光节点
    Entity keySpot = Entity{};
    Entity fillSpot = Entity{};
    Entity rimDir = Entity{};
    Entity headSpotL = Entity{};
    Entity headSpotR = Entity{};
    Entity bounceLights[4] = {Entity{}, Entity{}, Entity{}, Entity{}};
    bool sceneLightsCreated = false;

    // 材质集合与灯组
    struct LampEntry { MaterialInstance* mi; std::string name; bool isTailGlass; };
    std::unordered_map<std::string, std::vector<LampEntry>> lampGroups;
    std::unordered_map<std::string, std::vector<Entity>> zoneEnts;
    std::unordered_set<const void*> seenLampMI;
    std::vector<MaterialInstance*> paintMIs;
    std::unordered_map<std::string, std::vector<MaterialInstance*>> interiorMIs;
    std::vector<MaterialInstance*> chromeMIs;
    MaterialInstance* tailGlassMI = nullptr;
    std::vector<MaterialInstance*> tyreMIs[4];

    // 车身运动 rig
    struct RigItem { Entity entity = Entity{}; TransformManager::Instance ti; mat4f rest = matIdentity(); float cur = 0.f, target = 0.f; bool valid = false; };
    // 顺序: 0=Door_LF, 1=Door_RF, 2=Door_LB, 3=Door_RB, 4=Trunk_Body, 5=Roof_Sunroof
    RigItem rig[6];
    std::vector<std::pair<TransformManager::Instance, mat4f>> winGlassNodes;
    std::unordered_map<std::string, TransformManager::Instance> wheelRollTis;
    std::unordered_map<std::string, TransformManager::Instance> wheelKnuckleTis;
    std::unordered_map<std::string, mat4f> wheelKnuckleRest;
    float wheelRollAng = 0.0f, wheelSteerAng = 0.0f;
    float prevMotionX = 0.0f, prevMotionZ = 0.0f;
    std::vector<std::pair<TransformManager::Instance, mat4f>> mirrorLNodes;
    std::vector<std::pair<TransformManager::Instance, mat4f>> mirrorRNodes;
    Entity rootEntity = Entity{};
    TransformManager::Instance rootTI;
    bool rootValid = false;
    std::unordered_set<uint64_t> baseLayerZeroEntities;

    float winCur = 0.f, winTarget = 0.f;
    float mirrorCur = 0.f, mirrorTarget = 0.f; // 0=展开, 1=折叠
    bool cabinCutaway = false;
    std::vector<Entity> cabinHidden; // FIX5：仅记录「当前已被 scene->remove、不在场景中」的实体，保证 add/remove 幂等

    // FIX5_JAVA_LIGHTS：原版顶光、暖色点光、座舱点光（均为 POINT）
    Entity topLightEnt = Entity{};
    Entity warmLightEnt = Entity{};
    Entity cabinLightEnt = Entity{};

    // FIX5_CTRL_STAGES：车控专属舞台（ctrlBody 灰渐变地垫 + 8 层轮胎同心声波环；ctrlCabin 5 块裁剪遮罩）
    bool ctrlStagesBuilt = false;
    std::vector<Entity> tyreWaveEnts;
    std::vector<MaterialInstance*> tyreWaveMIs;
    bool tyreSimMode = false;

    // FIX5_EMBED_VIEW：8 角点水平居中所需的 targetX/targetZ 插值缓存
    float fromTargetX = 0.0f, fromTargetZ = 0.0f;
    float toTargetX = 0.0f, toTargetZ = 0.0f;

    // 车漆/内饰/场景/空调状态
    std::string curPaintHex = "#2f5c70";
    bool curPaintMatte = false;
    int curInteriorIdx = 0;
    std::string currentScene = "studio";
    std::string lampMode = "drl";
    double lampModeStartSec = 0.0;
    double nextActResetSec = 0.0;
    std::string postActLampMode = "drl";
    float tailGain[3] = {1.0f, 1.0f, 1.0f};
    float beamNow = 0.0f;
    int chromeMode = 0;
    bool acFlowOn = false;
    float acTemp = 24.0f;
    bool tyreWarn[4] = {false, false, false, false};
    double simClock = 0.0;

    // 灯效时序 bin
    bool lampBinLoaded = false;
    float lampBinStep = 0.05f;
    int lampBinFrameCount = 161;
    std::vector<std::string> lampGroupNames;
    std::vector<std::string> lampModeOrder = {"low", "off", "drl", "brake", "hazard", "left", "right", "leftlow", "breath", "unlock", "lock", "welcome"};
    std::vector<std::vector<LampFrame>> lampModes;

    // 相机与视角
    std::string ctrlMode = "home";
    std::string currentView = "three";
    std::string homeViewKey = "three";
    float yaw = 32.0f, pitch = 14.0f, pitchOffset = 0.0f, dist = 11.5f, camFov = 34.0f;
    float target[3] = {0.0f, 0.85f, 0.0f};
    bool camAnimActive = false;
    double camAnimStartSec = 0.0;
    float camAnimDur = 0.65f;
    float fromYaw = 0.f, fromPitch = 0.f, fromDist = 0.f, fromFov = 0.f, fromTargetY = 0.f;
    float toYaw = 0.f, toPitch = 0.f, toDist = 0.f, toFov = 0.f, toTargetY = 0.f;
    bool autoSpin = false;
    double lastFrameSec = 0.0;

    // Intro 时间线
    std::string introKey;
    bool introActive = false;
    double introStartSec = 0.0;
    int introLastCue = -1;
    float sceneExp = 1.0f;
    float introExpMul = 1.0f;
    float carMotionX = 0.f, carMotionZ = 0.f, carMotionRotDeg = 0.f;

    // 离屏快照回读
    Texture* offTex = nullptr;
    RenderTarget* offRT = nullptr;
    uint32_t offW = 0, offH = 0;
    bool readbackInFlight = false;
    double lastReadbackReqSec = 0.0;
    __strong UIImage* lastSnapshotImage = nil;
    __weak id snapshotOwnerRef = nil;

    RStar3dState() {
        for (int i = 0; i < 3; ++i) { target[i] = (i == 1 ? 0.85f : 0.0f); }
        rootTI = TransformManager::Instance(0);
        for (auto& r : rig) r.ti = TransformManager::Instance(0);
    }

    // 方法声明（实现在 RStarCar3dCore.mm 内）
    bool setup(CAMetalLayer* layer);
    void renderAtNow(double nowSec);
    void requestSnapshot(double nowSec);
    Texture* loadTexturePNG(const std::string& name, bool srgb, bool mipmaps, bool allowGpuMipmaps = false);
    void setupIBL();
    void setupSceneLights();
    bool loadModel();
    void configureMaterialInstance(MaterialInstance*& curMi, RenderableManager& rm, RenderableManager::Instance ri, size_t p,
                                   Entity e, const std::string& miName, const std::string& eName, const std::string& role);
    void setupRigNodes(const std::string& eName, Entity e);
    void loadLampTiming();
    void setLampMode(const std::string& mode, double nowSec);
    void stepLamps(double nowSec);
    void replayLampFrameBlend(int modeIdx, float t, float frac);
    void applyLampOp(const LampOp& op, double lerpTargetA, double lerpTargetB, double lerpTargetC);

    // 灯底层 setter（与 Android 公式一致）
    void setGroup(const std::string& group, float gain);
    bool applyFront(MaterialInstance* mi, const std::string& name, const std::string& mode, float gain);
    void setTailGroup(const std::string& g, float gain, float trim);
    void setTailTurnGroup(const std::string& g, float sweepS, float baseGain, float trim);
    void setTurnMirrorGroup(const std::string& g, float gain);
    void setStopLamp(float gain);
    void setAmber(const std::string& key, float gain);
    void setRear(float gain);
    void updateHeadBeam(float gain);
    void updateAuxBounce(float p1, float p2, float p3);
    void applyChromeMode(int mode);

    // 材质配色
    void setPaint(const std::string& hexIn, bool matte);
    void setInterior(int idx);
    int interiorIndexForString(const std::string& s) const;

    // 场景、相机、车身
    void applyScene(const std::string& key);
    void applyExposure();
    void applyViewPreset(const std::string& key, bool instant, double nowSec);
    void applyPresetV(float const v[5], bool instant, double nowSec);
    void updateCameraPose();
    void setFov(float fov);
    void setCtrlMode(const std::string& mode, double nowSec);
    void setCabinCutaway(bool on);
    void applyBody(const std::string& key, bool on);
    void toggleAllBody();
    void applyAct(const std::string& key, double nowSec);
    void playIntro(const std::string& key, double nowSec);
    void updateIntro(double nowSec);
    void refreshCarTransform();
    void updateBodyRig(float dt);
    void applyExternalState(const std::string& json);
    void updateTyreGlowNow();
    void applyWheels();

    void ensureCtrlStagesBuilt();
    void syncCtrlStageBundles();
    void updateCtrlTyreWaveAnim();
    bool isCabinEntityKept(Entity e, TransformManager& tm) const;
    void updateCabinLightLevel();

    mat4f buildBodyMatrix(const RigItem& it, float e) const;
};

// 在匿名 namespace 内统一 backend 命名空间查找（兼容 filament::backend 与 ::backend）
using namespace filament;


// ===== 启动崩溃步骤黑匣子（同步 fsync 落盘，C++ Precondition abort 也能保住最后执行点）=====
static const char* kBootTraceCacheName = "rstar_boot_trace.txt";
static NSString* rstarTraceFilePath() {
    NSString* dir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    if (!dir) dir = NSTemporaryDirectory();
    return [dir stringByAppendingPathComponent:[NSString stringWithUTF8String:kBootTraceCacheName]];
}
static bool rstarTraceEnabled() {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"rstar_boot_trace"];
}
static void rstarTracePoint(const char* tag) {
    if (!tag || !rstarTraceEnabled()) return;
    @autoreleasepool {
        NSString* p = rstarTraceFilePath();
        NSString* text = [NSString stringWithFormat:@"%s\n", tag];
        NSData* data = [text dataUsingEncoding:NSUTF8StringEncoding];
        if (!data) return;
        NSFileManager* fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:p]) {
            [data writeToFile:p atomically:YES];
            return;
        }
        NSFileHandle* fh = [NSFileHandle fileHandleForWritingAtPath:p];
        if (!fh) {
            [data writeToFile:p atomically:YES];
            return;
        }
        [fh truncateFileAtOffset:0];
        [fh writeData:data];
        [fh synchronizeFile];
        [fh closeFile];
    }
}
static void rstarTracePointStr(const std::string& tag) {
    rstarTracePoint(tag.c_str());
}

static NSString* findBundleResourcePath(const std::string& relName) {
    NSString* name = [NSString stringWithUTF8String:relName.c_str()];
    NSArray<NSString*>* exts = @[@"png", @"bin", @"glb"];
    NSString* ext = [name pathExtension];
    NSString* base = ext.length ? [name stringByDeletingPathExtension] : name;
    for (NSString* e in exts) {
        if (ext.length && ![ext isEqualToString:e]) continue;
        NSString* p = [[NSBundle mainBundle] pathForResource:base ofType:e];
        if (p) return p;
        p = [[NSBundle mainBundle] pathForResource:base ofType:e inDirectory:@"AppRes"];
        if (p) return p;
        p = [[NSBundle mainBundle] pathForResource:base ofType:e inDirectory:@"Resources"];
        if (p) return p;
    }
    return nil;
}

// CPU 端 2x2 box filter 预生成完整 mipmap 链并逐层 setImage 上传。
// 避免默认 usage (UPLOADABLE|SAMPLEABLE) 不含 GEN_MIPMAPPABLE/BLIT_SRC/BLIT_DST 时 generateMipmaps 触发 PreconditionPanic。
static void uploadWithCpuMipmaps(filament::Engine* engine, filament::Texture* t, uint32_t w, uint32_t h, void* pixels0, uint8_t levels) {
    if (!engine || !t || !pixels0 || levels == 0) return;
    std::vector<void*> bufs(levels, nullptr);
    std::vector<uint32_t> ws(levels, 0), hs(levels, 0);
    bufs[0] = pixels0; ws[0] = w; hs[0] = h;
    for (uint8_t lvl = 1; lvl < levels; ++lvl) {
        uint32_t pw = ws[lvl - 1], ph = hs[lvl - 1];
        uint32_t cw = pw > 1 ? (pw / 2) : 1;
        uint32_t ch = ph > 1 ? (ph / 2) : 1;
        const uint8_t* prev = (const uint8_t*)bufs[lvl - 1];
        uint8_t* buf = (uint8_t*)malloc((size_t)cw * ch * 4);
        if (!buf || !prev) {
            for (size_t k = 1; k < bufs.size(); ++k) { if (bufs[k]) free(bufs[k]); }
            // pixels0 移交给第 0 层 pbd 释放
            backend::PixelBufferDescriptor pbd0(pixels0, (size_t)w * h * 4,
                backend::PixelDataFormat::RGBA, backend::PixelDataType::UBYTE,
                +[](void* b, size_t, void*) { free(b); }, nullptr);
            t->setImage(*engine, 0, std::move(pbd0));
            return;
        }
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
    for (uint8_t lvl = 0; lvl < levels; ++lvl) {
        if (!bufs[lvl]) continue;
        backend::PixelBufferDescriptor pbd(bufs[lvl], (size_t)ws[lvl] * hs[lvl] * 4,
            backend::PixelDataFormat::RGBA, backend::PixelDataType::UBYTE,
            +[](void* b, size_t, void*) { free(b); }, nullptr);
        t->setImage(*engine, lvl, std::move(pbd));
    }
}

Texture* decodeFileToTexture(Engine* engine, const std::string& fileName, bool srgb, bool mipmaps, bool allowGpuMipmaps = false) {
    if (!engine) return nullptr;
    NSString* path = findBundleResourcePath(fileName);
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
    // RGBA8888 字节序输出（premultipliedLast + 32Big 保证内存顺序为 R,G,B,A）
    CGBitmapInfo binfo = (CGBitmapInfo)(kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGContextRef ctx = CGBitmapContextCreate(pixels, w, h, 8, w * 4, cs, binfo);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(pixels); return nullptr; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), img.CGImage);
    CGContextRelease(ctx);

    uint8_t levels = mipmaps ? (uint8_t)(1 + (int)floorf(log2f((float)std::max(w, h)))) : 1;
    auto builder = Texture::Builder()
        .width((uint32_t)w)
        .height((uint32_t)h)
        .levels(levels)
        .sampler(Texture::Sampler::SAMPLER_2D)
        .format(srgb ? Texture::InternalFormat::SRGB8_A8 : Texture::InternalFormat::RGBA8);
    if (allowGpuMipmaps) {
        // 供 IBLPrefilterContext::EquirectangularToCubemap 内部 equirect->generateMipmaps() 使用
        builder.usage(Texture::Usage::DEFAULT | Texture::Usage::GEN_MIPMAPPABLE);
    }
    Texture* t = builder.build(*engine);
    if (!t) { free(pixels); return nullptr; }
    uint8_t lvlCount = t->getLevels();
    if (allowGpuMipmaps || !mipmaps || lvlCount <= 1) {
        // allowGpuMipmaps: 仅上传第 0 层，其余 mip 由库内部 generateMipmaps 自动生成
        backend::PixelBufferDescriptor pbd(pixels, w * h * 4,
            backend::PixelDataFormat::RGBA, backend::PixelDataType::UBYTE,
            +[](void* buf, size_t, void*) { free(buf); }, nullptr);
        t->setImage(*engine, 0, std::move(pbd));
    } else {
        uploadWithCpuMipmaps(engine, t, (uint32_t)w, (uint32_t)h, pixels, lvlCount);
    }
    return t;
}

Texture* RStar3dState::loadTexturePNG(const std::string& name, bool srgb, bool mipmaps, bool allowGpuMipmaps) {
    if (!engine) return nullptr;
    return decodeFileToTexture(engine, name, srgb, mipmaps, allowGpuMipmaps);
}

void RStar3dState::setupIBL() {
    rstarTracePoint("IBL:enter");
    if (!engine || !scene) return;
    // EquirectangularToCubemap 要求输入 equirect 分配全部 11 级 mip 且 usage 含 GEN_MIPMAPPABLE（其内部会调用 generateMipmaps）
    Texture* envEq = loadTexturePNG("env.png", true, true, true);
    if (!envEq) { rstarTracePoint("IBL:env.png load failed skip"); return; }
    rstarTracePoint("IBL:env.png loaded");
    try {
        iblCtx = std::make_unique<::IBLPrefilterContext>(*engine);
        rstarTracePoint("IBL:context created");
        iblE2c = std::make_unique<::IBLPrefilterContext::EquirectangularToCubemap>(*iblCtx);
        rstarTracePoint("IBL:before EquirectangularToCubemap");
        Texture* envCube = (*iblE2c)(envEq);
        rstarTracePoint("IBL:after EquirectangularToCubemap");
        if (!envCube) return;
        iblIrr = std::make_unique<::IBLPrefilterContext::IrradianceFilter>(*iblCtx);
        iblSpec = std::make_unique<::IBLPrefilterContext::SpecularFilter>(*iblCtx);
        rstarTracePoint("IBL:before IrradianceFilter");
        Texture* irr = (*iblIrr)(envCube);
        rstarTracePoint("IBL:before SpecularFilter");
        Texture* spec = (*iblSpec)(envCube);
        rstarTracePoint("IBL:after SpecularFilter");
        if (spec || irr) {
            auto b = IndirectLight::Builder();
            if (spec) b.reflections(spec);
            if (irr) b.irradiance(irr);
            b.intensity(22000.0f);
            ibl = b.build(*engine);
            scene->setIndirectLight(ibl);
        }
    } catch (...) {
        iblCtx.reset(); iblE2c.reset(); iblIrr.reset(); iblSpec.reset();
    }
}

void RStar3dState::setupSceneLights() {
    if (!engine || !scene || sceneLightsCreated) return;
    sceneLightsCreated = true;
    LightManager& lm = engine->getLightManager();
    auto makeSpot = [&](Entity& out, float3 col, float3 pos, float3 dir, float candela) {
        out = utils::EntityManager::get().create();
        LightManager::Builder(LightManager::Type::SPOT)
            .color(col).position(pos).direction(dir)
            .intensityCandela(candela).falloff(140.0f)
            .spotLightCone(0.52f, 1.15f).castShadows(false)
            .build(*engine, out);
        lm.setPosition(lm.getInstance(out), pos);
        lm.setDirection(lm.getInstance(out), dir);
        lm.setColor(lm.getInstance(out), col);
        scene->addEntity(out);
    };
    auto makeDir = [&](Entity& out, float3 col, float3 dir, float lux) {
        out = utils::EntityManager::get().create();
        LightManager::Builder(LightManager::Type::DIRECTIONAL)
            .color(col).direction(dir).intensity(lux).castShadows(false)
            .build(*engine, out);
        lm.setDirection(lm.getInstance(out), dir);
        lm.setColor(lm.getInstance(out), col);
        scene->addEntity(out);
    };
    auto makePoint = [&](float3 col, float3 pos, float cand, float fall) -> Entity {
        Entity out = utils::EntityManager::get().create();
        LightManager::Builder(LightManager::Type::POINT)
            .color(col).position(pos).intensityCandela(cand).falloff(fall).castShadows(false)
            .build(*engine, out);
        if (!out.isNull()) scene->addEntity(out);
        return out;
    };
    // keySpot = Java sunEntity（SUN 主方向光，强度 d[8]*11200）
    makeDir(keySpot, float3(1, 1, 1), float3(-0.6f, -0.55f, 0.6f), 12000.0f);
    // fillSpot = Java rimEntity（POINT 轮廓点光，falloff 28，初值 0 由 applyScene 设）
    fillSpot = makePoint(float3(0.54f, 0.70f, 0.94f), float3(6.0f, 5.0f, -10.0f), 0.0f, 28.0f);
    // rimDir：iOS 多加的方向光保留实体但在 applyScene 中强度设 0，不再干扰原版光照
    makeDir(rimDir, float3(0.92f, 0.95f, 1.0f), float3(0.2f, -0.6f, 0.78f), 0.0f);
    // topLight / warmLight / cabinLight 三盏原版点光
    topLightEnt = makePoint(float3(0.78f, 0.84f, 0.95f), float3(0.0f, 12.0f, 0.0f), 0.0f, 24.0f);
    warmLightEnt = makePoint(float3(1.00f, 0.44f, 0.16f), float3(10.0f, 1.4f, -5.0f), 0.0f, 22.0f);
    cabinLightEnt = makePoint(float3(1.00f, 0.92f, 0.80f), float3(0.0f, 1.24f, 0.10f), 320.0f, 2.4f);

    // 大灯路面投射光与 4 盏辅助反光灯（默认关闭，由 updateHeadBeam/updateAuxBounce 驱动）
    makeSpot(headSpotL, float3(0.92f, 0.96f, 1.0f), float3(0.713f, 0.72f, 2.02f), float3(0.04f, -0.24f, 1.0f), 0.0f);
    makeSpot(headSpotR, float3(0.92f, 0.96f, 1.0f), float3(-0.713f, 0.72f, 2.02f), float3(-0.04f, -0.24f, 1.0f), 0.0f);
    makeSpot(bounceLights[0], float3(1.0f, 0.35f, 0.06f), float3(1.2f, 0.5f, -2.6f), float3(0.2f, -0.2f, -1.0f), 0.0f);
    makeSpot(bounceLights[1], float3(1.0f, 0.35f, 0.06f), float3(-1.2f, 0.5f, -2.6f), float3(-0.2f, -0.2f, -1.0f), 0.0f);
    makeSpot(bounceLights[2], float3(1.0f, 0.5f, 0.08f), float3(1.2f, 0.6f, 0.8f), float3(1.0f, -0.2f, 0.2f), 0.0f);
    makeSpot(bounceLights[3], float3(1.0f, 0.5f, 0.08f), float3(-1.2f, 0.6f, 0.8f), float3(-1.0f, -0.2f, 0.2f), 0.0f);
}

bool RStar3dState::loadModel() {
    rstarTracePoint("MODEL:enter");
    if (!engine || !scene) return false;
    NSString* path = findBundleResourcePath("car_native.glb");
    if (!path) { rstarTracePoint("MODEL:glb path not found"); return false; }
    NSData* glb = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!glb || glb.length < 64) { rstarTracePoint("MODEL:glb read empty"); return false; }
    rstarTracePoint("MODEL:glb bytes read");

    try {
        matProvider = filament::gltfio::createUbershaderProvider(engine, UBERARCHIVE_DEFAULT_DATA, UBERARCHIVE_DEFAULT_SIZE);
        if (!matProvider) { rstarTracePoint("MODEL:ubershaderProvider nil"); return false; }
        rstarTracePoint("MODEL:ubershaderProvider ok");
        filament::gltfio::AssetConfiguration cfg{};
        cfg.engine = engine;
        cfg.materials = matProvider;
        assetLoader = filament::gltfio::AssetLoader::create(cfg);
        if (!assetLoader) return false;
        rstarTracePoint("MODEL:before createAsset");
        asset = assetLoader->createAsset((const uint8_t*)glb.bytes, (uint32_t)glb.length);
        rstarTracePoint("MODEL:after createAsset");
        if (!asset) return false;

        filament::gltfio::ResourceConfiguration rc{};
        rc.engine = engine;
        rc.gltfPath = nullptr;
        rc.normalizeSkinningWeights = true;
        resourceLoader = std::make_unique<filament::gltfio::ResourceLoader>(rc);
        rstarTracePoint("MODEL:before loadResources");
        resourceLoader->loadResources(asset);
        rstarTracePoint("MODEL:after loadResources");
    } catch (...) {
        return false;
    }

    scene->addEntities(asset->getEntities(), asset->getEntityCount());
    rootEntity = asset->getRoot();
    {
        TransformManager& tm0 = engine->getTransformManager();
        rootTI = tm0.getInstance(rootEntity);
        rootValid = (bool)rootTI;
    }

    RenderableManager& rm = engine->getRenderableManager();
    TransformManager& tm = engine->getTransformManager();

    const Entity* ents = asset->getEntities();
    size_t nEnts = asset->getEntityCount();
    for (size_t ei = 0; ei < nEnts; ++ei) {
        Entity e = ents[ei];
        if (!e) continue;
        const char* nameC = asset->getName(e);
        std::string eName = nameC ? nameC : "";

        TransformManager::Instance ti = tm.getInstance(e);
        if (ti) setupRigNodes(eName, e);

        RenderableManager::Instance ri = rm.getInstance(e);
        if (!ri) continue;
        size_t pc = rm.getPrimitiveCount(ri);

        // AABB 修正（缩放异常半轴 >10 除 32767）
        filament::Box box = rm.getAxisAlignedBoundingBox(ri);
        float3 he = box.halfExtent;
        float maxH = std::max(he.x, std::max(he.y, he.z));
        if (maxH > 10.0f) {
            float3 c = box.center / 32767.0f;
            float3 h2 = he / 32767.0f;
            box.center = c;
            box.halfExtent = h2;
            rm.setAxisAlignedBoundingBox(ri, box);
        }

        rm.setCulling(ri, false);
        rm.setCastShadows(ri, true);
        bool recvShadow = eName.find("Seat") != std::string::npos || eName.find("Headrest") != std::string::npos ||
                          eName.find("Console") != std::string::npos || eName.find("Dash") != std::string::npos ||
                          eName.find("Armrest") != std::string::npos;
        rm.setReceiveShadows(ri, recvShadow);
        rm.setScreenSpaceContactShadows(ri, false);

        // 轮胎胎面按车轮位置分 4 组（仅 Wheel_XX_Tire，避免方向盘/卡钳/镀铬轮毂误发光）
        bool isTyreTread = (startsWith(eName, "Wheel_") && endsWith(eName, "_Tire"));

        for (size_t p = 0; p < pc; ++p) {
            MaterialInstance* mi = rm.getMaterialInstanceAt(ri, (uint32_t)p);
            if (!mi) continue;
            const char* miNameC = mi->getName();
            std::string miName = miNameC ? miNameC : "";
            std::string role;
            if (startsWith(miName, "TurnSlice_")) role = "RT_" + miName.substr(10);
            else role = lampRoleName(eName);

            MaterialInstance* curMi = mi;
            configureMaterialInstance(curMi, rm, ri, p, e, miName, eName, role);
            if (curMi != mi || true) {
                // configureMaterialInstance 内部若已替换 curMi 并写回；此处确保收尾写回统一
            }

            if (isTyreTread) {
                float3 ctr = box.center;
                int idx = (ctr.x >= 0.0f ? 0 : 1) + (ctr.z >= 0.0f ? 0 : 2);
                if (idx >= 0 && idx < 4) tyreMIs[idx].push_back(curMi);
            }
        }
    }

    // 默认材质参数初始化
    applyChromeMode(0);
    for (MaterialInstance* pmi : paintMIs) {
        setI(pmi, "aoIndex", -1);
        setF(pmi, "aoStrength", 0.0f);
    }
    modelLoaded = true;
    return true;
}

void RStar3dState::setupRigNodes(const std::string& eName, Entity e) {
    static const char* keys[6] = {"Door_LF", "Door_RF", "Door_LB", "Door_RB", "Trunk_Body", "Roof_Sunroof"};
    TransformManager& tm = engine->getTransformManager();
    TransformManager::Instance ti = tm.getInstance(e);
    if (!ti) return;
    for (int i = 0; i < 6; ++i) {
        if (eName == keys[i] && !rig[i].valid) {
            rig[i].valid = true;
            rig[i].entity = e;
            rig[i].ti = ti;
            rig[i].rest = tm.getTransform(ti);
            rig[i].cur = 0.0f;
            rig[i].target = 0.0f;
        }
    }
    if (startsWith(eName, "Door_") &&
        (eName == "Door_LF_Glass" || eName == "Door_RF_Glass" || eName == "Door_LB_Glass" || eName == "Door_RB_Glass")) {
        winGlassNodes.push_back({ti, tm.getTransform(ti)});
    }
    // 四轮滚动子组 Roll_LF_Group 与前轮转向节 Wheel_LF/Wheel_RF（对齐 Android applyWheels）
    if (startsWith(eName, "Roll_") && endsWith(eName, "_Group") && eName.size() == 13) {
        wheelRollTis[eName.substr(5, 2)] = ti;
    }
    if (startsWith(eName, "Wheel_") && eName.size() == 8) {
        std::string wk = eName.substr(6, 2);
        wheelKnuckleTis[wk] = ti;
        wheelKnuckleRest[wk] = tm.getTransform(ti);
    }
    if (eName == "Door_LF_RearviewMirror") {
        mirrorLNodes.push_back({ti, tm.getTransform(ti)});
    } else if (eName == "Door_RF_RearviewMirror") {
        mirrorRNodes.push_back({ti, tm.getTransform(ti)});
    }
}

void RStar3dState::configureMaterialInstance(MaterialInstance*& curMi, RenderableManager& rm, RenderableManager::Instance ri, size_t p,
                                             Entity e, const std::string& miName, const std::string& eName, const std::string& role) {
    bool blackened = (eName == "Body_Rubber" || eName == "Body_APillarTrim" || eName == "Body_APillarTrim_Mesh" || endsWith(eName, "_WindowVerticalBar"));

    // 灯组与 zone 映射
    if (!role.empty()) {
        if (startsWith(eName, "Zone_Tail_")) {
            std::string dupName = "MI_" + eName;
            MaterialInstance* dup = MaterialInstance::duplicate(curMi, dupName.c_str());
            if (dup) { curMi = dup; rm.setMaterialInstanceAt(ri, (uint32_t)p, curMi); }
        }
        if (!startsWith(role, "RT_")) zoneEnts[role].push_back(e);
    }

    if (role == "TURN_L" || role == "TURN_R") {
        std::string dupName = "MI_TURN_" + eName;
        MaterialInstance* dup = MaterialInstance::duplicate(curMi, dupName.c_str());
        if (dup) { curMi = dup; rm.setMaterialInstanceAt(ri, (uint32_t)p, curMi); }
    }

    if (blackened) {
        std::string dupName = "MI_Black_" + eName;
        MaterialInstance* dup = MaterialInstance::duplicate(curMi, dupName.c_str());
        if (dup) { curMi = dup; rm.setMaterialInstanceAt(ri, (uint32_t)p, curMi); }
        setI(curMi, "baseColorIndex", -1);
        setI(curMi, "emissiveIndex", -1);
        setF4(curMi, "baseColorFactor", 0.045f, 0.045f, 0.05f, 1.0f);
        setF(curMi, "metallicFactor", 0.0f);
        setF(curMi, "roughnessFactor", 0.62f);
        setF3(curMi, "emissiveFactor", 0.0f, 0.0f, 0.0f);
        setF(curMi, "emissiveStrength", 0.0f);
    } else if (eName != "Lamp_ChromePlastic" && (miName == "Car_DarkPlastic" ||
               eName.find("Chrome") != std::string::npos || endsWith(eName, "WindowTrim"))) {
        std::string dupName = "MI_Silver_" + eName;
        MaterialInstance* dup = MaterialInstance::duplicate(curMi, dupName.c_str());
        if (dup) { curMi = dup; rm.setMaterialInstanceAt(ri, (uint32_t)p, curMi); }
        chromeMIs.push_back(curMi);
    }

    if (miName == "Car_Paint") {
        bool found = false;
        for (MaterialInstance* m : paintMIs) if (m == curMi) { found = true; break; }
        if (!found) paintMIs.push_back(curMi);
        setI(curMi, "aoIndex", -1);
        setF(curMi, "aoStrength", 0.0f);
    } else if (miName == "Car_Glass") {
        setF(curMi, "metallicFactor", 0.45f);
        setF(curMi, "roughnessFactor", 0.14f);
    }

    bool isIntMat = (miName == "Car_Leather" || miName == "Car_Cloth" || miName == "Car_Int" || miName == "Car_Int.001");
    bool isExtNode = eName.empty() || startsWith(eName, "Wheel_") || startsWith(eName, "Body_Plate") ||
                     startsWith(eName, "FrontBumper") || startsWith(eName, "RearBumper") || startsWith(eName, "SideBumper") ||
                     startsWith(eName, "FrontGrille") || startsWith(eName, "Trunk_Body") || startsWith(eName, "Trunk_Logo") ||
                     startsWith(eName, "Logo_");
    if (isIntMat && !isExtNode) {
        std::string dupName = "MI_Int_" + eName + "_" + std::to_string(p);
        MaterialInstance* dup = MaterialInstance::duplicate(curMi, dupName.c_str());
        if (dup) { curMi = dup; rm.setMaterialInstanceAt(ri, (uint32_t)p, curMi); }
        std::string iRole = "trim";
        if (startsWith(eName, "Body_Leather") || eName.find("Dash") != std::string::npos) iRole = "dashtop";
        else if (eName.find("Roof_Internal_Cloth") != std::string::npos || eName.find("Roof_Internal_Image") != std::string::npos || eName.find("Headliner") != std::string::npos) iRole = "headliner";
        else if (miName == "Car_Leather") iRole = "leather";
        else if (miName == "Car_Cloth") iRole = "cloth";
        interiorMIs[iRole].push_back(curMi);
    }

    // 专用灯材质（覆盖在镀铬之后）
    if (eName == "Lamp_Glass" || miName == "Car_Glass_Emis") {
        if (eName == "Lamp_Glass") {
            std::string dupName = "MI_HeadLampGlass";
            MaterialInstance* dup = MaterialInstance::duplicate(curMi, dupName.c_str());
            if (dup) { curMi = dup; rm.setMaterialInstanceAt(ri, (uint32_t)p, curMi); }
            setI(curMi, "baseColorIndex", -1);
            setF4(curMi, "baseColorFactor", 0.05f, 0.06f, 0.08f, 0.065f);
            setF(curMi, "metallicFactor", 0.02f);
            setF(curMi, "roughnessFactor", 0.015f);
            setF(curMi, "clearCoatFactor", 1.0f);
            setF(curMi, "clearCoatRoughnessFactor", 0.012f);
            setI(curMi, "emissiveIndex", -1);
            setF3(curMi, "emissiveFactor", 0.0f, 0.0f, 0.0f);
            setF(curMi, "emissiveStrength", 0.0f);
        }
    } else if (eName == "Lamp_ChromePlastic") {
        std::string dupName = "MI_HeadLampChrome";
        MaterialInstance* dup = MaterialInstance::duplicate(curMi, dupName.c_str());
        if (dup) { curMi = dup; rm.setMaterialInstanceAt(ri, (uint32_t)p, curMi); }
        setI(curMi, "baseColorIndex", -1);
        setF4(curMi, "baseColorFactor", 0.05f, 0.055f, 0.065f, 1.0f);
        setI(curMi, "metallicRoughnessIndex", -1);
        setF(curMi, "metallicFactor", 0.36f);
        setF(curMi, "roughnessFactor", 0.38f);
        setI(curMi, "emissiveIndex", -1);
        setF3(curMi, "emissiveFactor", 0.0f, 0.0f, 0.0f);
        setF(curMi, "emissiveStrength", 0.0f);
        // 若已被 chrome 分支重复加入 chromeMIs，移除以免 applyChromeMode 覆盖大灯铬材质
        chromeMIs.erase(std::remove(chromeMIs.begin(), chromeMIs.end(), curMi), chromeMIs.end());
        // 同时确保原镀铬 duplicate 残留不在 chromeMIs
        for (auto it = chromeMIs.begin(); it != chromeMIs.end();) {
            const char* cn = (*it)->getName();
            if (cn && strcmp(cn, dupName.c_str()) == 0) it = chromeMIs.erase(it); else ++it;
        }
    } else if (eName == "Lamp_Int") {
        bool isDrlMat = (miName == "Car_Int.001_Emis" || miName == "Car_Int_Emis");
        std::string dupName = isDrlMat ? "MI_HeadLampDrl" : "MI_HeadLampInt";
        MaterialInstance* dup = MaterialInstance::duplicate(curMi, dupName.c_str());
        if (dup) { curMi = dup; rm.setMaterialInstanceAt(ri, (uint32_t)p, curMi); }
        setF(curMi, "metallicFactor", isDrlMat ? 0.04f : 0.06f);
        setF(curMi, "roughnessFactor", isDrlMat ? 0.14f : 0.2f);
    } else if (eName == "Trunk_Lamp_Glass" || eName == "Lamp_Tail_Glass") {
        std::string dupName = "MI_TailGlass";
        MaterialInstance* dup = MaterialInstance::duplicate(curMi, dupName.c_str());
        if (dup) { curMi = dup; rm.setMaterialInstanceAt(ri, (uint32_t)p, curMi); }
        setF(curMi, "emissiveStrength", 0.0f);
        setI(curMi, "emissiveIndex", -1);
        setF4(curMi, "baseColorFactor", 1.0f, 1.0f, 1.0f, 0.25f);
        setF(curMi, "metallicFactor", 0.2f);
        setF(curMi, "roughnessFactor", 0.1f);
        tailGlassMI = curMi;
    }

    if (startsWith(eName, "Body_Plate") || miName == "Car_Shadow") {
        rm.setLayerMask(ri, 0xff, 0);
        baseLayerZeroEntities.insert((uint64_t)e.getId());
    }

    if (!role.empty() && !endsWith(eName, "_Glass") && eName != "Lamp_Glass") {
        bool already = false;
        for (const auto& le : lampGroups[role]) if (le.mi == curMi) { already = true; break; }
        if (!already) {
            LampEntry entry{curMi, curMi->getName() ? std::string(curMi->getName()) : std::string(), curMi == tailGlassMI};
            lampGroups[role].push_back(entry);
            setF(curMi, "emissiveStrength", 0.0f);
        }
    }
}

void RStar3dState::applyChromeMode(int mode) {
    chromeMode = mode;
    for (MaterialInstance* mi : chromeMIs) {
        if (!mi) continue;
        if (mode == 0) {
            setI(mi, "baseColorIndex", 0);
            setF4(mi, "baseColorFactor", 1.0f, 1.0f, 1.0f, 1.0f);
            setF(mi, "metallicFactor", 0.75f);
            setF(mi, "roughnessFactor", 0.33f);
            setI(mi, "emissiveIndex", -1);
            setF3(mi, "emissiveFactor", 0.0f, 0.0f, 0.0f);
            setF(mi, "emissiveStrength", 0.0f);
        } else if (mode == 1) {
            setI(mi, "baseColorIndex", -1);
            setF4(mi, "baseColorFactor", 0.86f, 0.88f, 0.91f, 1.0f);
            setF(mi, "metallicFactor", 0.9f);
            setF(mi, "roughnessFactor", 0.26f);
            setI(mi, "emissiveIndex", -1);
            setF3(mi, "emissiveFactor", 0.62f, 0.64f, 0.68f);
            setF(mi, "emissiveStrength", 0.75f);
        } else {
            setI(mi, "baseColorIndex", 0);
            setF4(mi, "baseColorFactor", 0.95f, 0.96f, 0.98f, 1.0f);
            setF(mi, "metallicFactor", 1.0f);
            setF(mi, "roughnessFactor", 0.05f);
            setI(mi, "emissiveIndex", -1);
            setF3(mi, "emissiveFactor", 0.95f, 0.97f, 1.0f);
            setF(mi, "emissiveStrength", 0.04f);
        }
    }
}

bool RStar3dState::applyFront(MaterialInstance* mi, const std::string& name, const std::string& mode, float gain) {
    return rstar3d::headlamp::applyFront(mi, name.c_str(), mode.c_str(), gain,
                                         texChromeBase, texChromeEmis,
                                         texIntBase, texIntDrl, texIntLow,
                                         sampLinear, sampMip);
}

void RStar3dState::setGroup(const std::string& group, float gain) {
    auto it = lampGroups.find(group);
    if (it == lampGroups.end()) return;
    for (const auto& entry : it->second) {
        MaterialInstance* mi = entry.mi;
        if (!mi) continue;
        float v = (mi == tailGlassMI && tailGlassMI) ? gain * 0.1f : gain;
        if (startsWith(entry.name, "Car_Int_Emis_Rim")) v = gain * 0.12f;
        if (group == "FRONT" && applyFront(mi, entry.name, lampMode, gain)) continue;
        setF(mi, "emissiveStrength", v);
    }
}

void RStar3dState::setTailGroup(const std::string& g, float gain, float trim) {
    bool off = trim <= 0.01f;
    float powv = powf(clamp01(trim), 1.6f);
    float albT = 1.0f, emiT = 1.0f;
    for (int i = 0; i < 3; ++i) {
        if (g == kTailRoles[i]) { albT = kTailAlbTrim[i]; emiT = kTailEmiTrim[i]; break; }
    }
    float alb = std::min(1.0f, powv * albT);
    if (g == "REAR_FOG") alb *= 0.22f;
    auto it = lampGroups.find(g);
    if (it != lampGroups.end()) {
        for (const auto& entry : it->second) {
            MaterialInstance* mi = entry.mi;
            if (!mi) continue;
            setI(mi, "baseColorIndex", off ? -1 : 0);
            setI(mi, "emissiveIndex", off ? -1 : 0);
            setF3(mi, "emissiveFactor", powv, powv, powv);
            setF(mi, "emissiveStrength", powv * gain * emiT);
            setF4(mi, "baseColorFactor", alb, alb, alb, 1.0f);
        }
    }
    // zone 实体按 trim 开关可见性（关灯时隐藏发光灯带网格避免残留色块，开灯时恢复显示）
    auto zit = zoneEnts.find(g);
    if (zit != zoneEnts.end()) {
        RenderableManager& rm = engine->getRenderableManager();
        for (Entity ze : zit->second) {
            RenderableManager::Instance zri = rm.getInstance(ze);
            if (zri && baseLayerZeroEntities.count((uint64_t)ze.getId()) == 0) {
                rm.setLayerMask(zri, 0xff, off ? 0 : 1);
            }
        }
    }
}

void RStar3dState::setTailTurnGroup(const std::string& g, float sweepS, float baseGain, float trim) {
    bool off = trim <= 0.01f;
    float powv = powf(clamp01(trim), 1.6f);
    float s = clamp01(sweepS);
    bool amber = !off && s > 0.03f;
    float alb = std::min(1.0f, kTailAlbTrim[2] * powv);
    auto it = lampGroups.find(g);
    if (it != lampGroups.end()) {
        for (const auto& entry : it->second) {
            MaterialInstance* mi = entry.mi;
            if (!mi) continue;
            setI(mi, "baseColorIndex", off ? -1 : 0);
            setF4(mi, "baseColorFactor", alb, alb, alb, 1.0f);
            rstar3d::headlamp::applyTurnSlice(mi, off, powv, s, baseGain, trim, kTailAlbTrim[2]);
            (void)amber; (void)alb;
        }
    }
}

void RStar3dState::setTurnMirrorGroup(const std::string& g, float gain) {
    bool on = gain > 0.02f;
    auto it = lampGroups.find(g);
    if (it == lampGroups.end()) return;
    for (const auto& entry : it->second) {
        MaterialInstance* mi = entry.mi;
        setI(mi, "emissiveIndex", -1);
        if (on) {
            setF3(mi, "emissiveFactor", 1.0f, 0.44f, 0.03f);
            setF(mi, "emissiveStrength", 3.8f * gain);
        } else {
            setF3(mi, "emissiveFactor", 0.0f, 0.0f, 0.0f);
            setF(mi, "emissiveStrength", 0.0f);
        }
    }
}

void RStar3dState::setStopLamp(float gain) {
    bool on = gain > 0.02f;
    auto it = lampGroups.find("STOP");
    if (it == lampGroups.end()) return;
    for (const auto& entry : it->second) {
        MaterialInstance* mi = entry.mi;
        rstar3d::headlamp::applyStopLamp(mi, on, gain);
    }
}

void RStar3dState::setAmber(const std::string& key, float gain) {
    auto it = lampGroups.find(key);
    if (it == lampGroups.end()) return;
    for (const auto& entry : it->second) {
        setF(entry.mi, "emissiveStrength", gain > 0.01f ? 3.8f * gain : 0.0f);
    }
}

void RStar3dState::setRear(float gain) {
    setGroup("REAR", gain);
    for (int i = 0; i < 3; ++i) setTailGroup(kTailRoles[i], gain, tailGain[i]);
    setTailGroup("REAR_FOG", 0.0345f, 1.0f);
}

void RStar3dState::updateHeadBeam(float gain) {
    if (currentScene == "nightShadow") gain = 1.0f;
    beamNow += (gain - beamNow) * 0.16f;
    if (fabsf(gain - beamNow) < 0.002f) beamNow = gain;
    LightManager& lm = engine->getLightManager();
    Entity spots[2] = {headSpotL, headSpotR};
    for (Entity e : spots) {
        if (e.isNull()) continue;
        auto li = lm.getInstance(e);
        if (li) lm.setIntensityCandela(li, 2600000.0f * beamNow);
    }
    auto it = lampGroups.find("HEAD_BEAM");
    if (it != lampGroups.end()) {
        for (const auto& entry : it->second) {
            setF(entry.mi, "emissiveStrength", beamNow > 0.02f ? std::min(4.0f, 2.4f * beamNow) : 0.0f);
        }
    }
}

void RStar3dState::updateAuxBounce(float p1, float p2, float p3) {
    LightManager& lm = engine->getLightManager();
    float cand[4] = {std::max(0.0f, p1) * 45000.0f, std::max(0.0f, p1) * 45000.0f,
                     std::max(0.0f, p2) * 7000.0f, std::max(0.0f, p3) * 7000.0f};
    for (int i = 0; i < 4; ++i) {
        Entity e = bounceLights[i];
        if (e.isNull()) continue;
        auto li = lm.getInstance(e);
        if (li) lm.setIntensityCandela(li, cand[i]);
    }
}

void RStar3dState::loadLampTiming() {
    NSString* path = findBundleResourcePath("r3d_lamp_timing.bin");
    if (!path) return;
    NSData* data = [NSData dataWithContentsOfFile:path];
    if (!data || data.length < 20 + 28 * 24) return;
    const uint8_t* b = (const uint8_t*)data.bytes;
    size_t n = (size_t)data.length;
    size_t pos = 0;
    auto rdU32 = [&]() -> uint32_t { uint32_t v = 0; memcpy(&v, b + pos, 4); pos += 4; return v; };
    auto rdF32 = [&]() -> float { float v = 0; memcpy(&v, b + pos, 4); pos += 4; return v; };
    if (memcmp(b, "R3DL", 4) != 0) return;
    pos += 4;
    uint32_t ver = rdU32();
    uint32_t modeCount = rdU32();
    uint32_t frameCount = rdU32();
    float step = rdF32();
    uint32_t groupCount = rdU32();
    if (ver != 1 || modeCount == 0 || modeCount > 32 || frameCount == 0 || frameCount > 2048 || groupCount > 256) return;
    if (pos + groupCount * 24 > n) return;
    lampGroupNames.clear();
    for (uint32_t gi = 0; gi < groupCount; ++gi) {
        char tmp[25] = {0};
        memcpy(tmp, b + pos, 24);
        pos += 24;
        lampGroupNames.emplace_back(tmp);
    }
    std::vector<std::vector<LampFrame>> parsedModes;
    parsedModes.reserve(modeCount);
    bool ok = true;
    for (uint32_t mi = 0; mi < modeCount && ok; ++mi) {
        std::vector<LampFrame> frames;
        frames.reserve(frameCount);
        for (uint32_t fi = 0; fi < frameCount && ok; ++fi) {
            if (pos + 4 > n) { ok = false; break; }
            uint16_t opCount = 0;
            memcpy(&opCount, b + pos, 2);
            pos += 4; // uint16 opCount + 2 字节对齐填充
            if (pos + (size_t)opCount * 16 > n) { ok = false; break; }
            LampFrame lf;
            lf.ops.reserve(opCount);
            for (uint16_t oi = 0; oi < opCount; ++oi) {
                LampOp op;
                op.op = b[pos];
                op.groupIdx = b[pos + 1];
                memcpy(&op.a, b + pos + 4, 4);
                memcpy(&op.b, b + pos + 8, 4);
                memcpy(&op.c, b + pos + 12, 4);
                pos += 16;
                lf.ops.push_back(op);
            }
            frames.push_back(std::move(lf));
        }
        parsedModes.push_back(std::move(frames));
    }
    if (!ok) return;
    lampBinStep = (step > 0.001f) ? step : 0.05f;
    lampBinFrameCount = (int)frameCount;
    lampModes = std::move(parsedModes);
    lampBinLoaded = true;
}

void RStar3dState::setLampMode(const std::string& mode, double nowSec) {
    if (mode != lampMode || lampModeStartSec <= 0.0) {
        lampMode = mode;
        lampModeStartSec = nowSec;
        if (mode == "hazard") { tailGain[0] = 0.2f; tailGain[1] = 1.0f; tailGain[2] = 1.0f; }
        else if (mode == "low" || mode == "drl" || mode == "brake") { tailGain[0] = 0.2f; tailGain[1] = 1.0f; tailGain[2] = 0.5f; }
        else if (mode == "off") { tailGain[0] = 0.2f; tailGain[1] = 0.5f; tailGain[2] = 0.5f; }
        else { tailGain[0] = 1.0f; tailGain[1] = 1.0f; tailGain[2] = 1.0f; }
    }
}

void RStar3dState::applyLampOp(const LampOp& op, double a, double b, double c) {
    std::string gName;
    if (op.groupIdx < lampGroupNames.size()) gName = lampGroupNames[op.groupIdx];
    switch (op.op) {
        case 1: if (!gName.empty()) setGroup(gName, a); break;
        case 2: if (!gName.empty()) setTailGroup(gName, a, b); break;
        case 3: {
            // op.groupIdx 直接对应 RT_* 组名，按名称优先
            std::string tg = gName;
            if (tg.empty()) tg = "RT_L1";
            setTailTurnGroup(tg, a, b, c);
            break;
        }
        case 4: if (!gName.empty()) setTurnMirrorGroup(gName, a); break;
        case 5: setStopLamp(a); break;
        case 6: if (!gName.empty()) setAmber(gName, a); break;
        case 7: updateHeadBeam(a); break;
        case 8: setRear(a); break;
        case 9: updateAuxBounce(a, b, c); break;
        default: break;
    }
}

void RStar3dState::replayLampFrameBlend(int modeIdx, float t, float frac) {
    (void)frac;
    if (modeIdx < 0 || modeIdx >= (int)lampModes.size()) return;
    const auto& frames = lampModes[modeIdx];
    if (frames.empty()) return;
    float maxT = (float)(lampBinFrameCount - 1) * lampBinStep;
    float tc = t;
    std::string mName = lampModeOrder[modeIdx];
    if (mName == "hazard" || mName == "left" || mName == "right" || mName == "breath") {
        tc = fmodf(std::max(0.0f, t), maxT);
    } else {
        tc = clampf(t, 0.0f, maxT);
    }
    int f0 = (int)floorf(tc / lampBinStep);
    if (f0 < 0) f0 = 0;
    if (f0 >= (int)frames.size()) f0 = (int)frames.size() - 1;
    int f1 = std::min(f0 + 1, (int)frames.size() - 1);
    float u = (lampBinStep > 0.0001f) ? clamp01((tc - f0 * lampBinStep) / lampBinStep) : 0.0f;

    const auto& ops0 = frames[f0].ops;
    const auto& ops1 = frames[f1].ops;

    // 统计 f0 中同 (op, groupIdx) 出现序号，在 f1 中匹配插值；保持 f0 严格顺序执行
    for (size_t i = 0; i < ops0.size(); ++i) {
        const LampOp& a = ops0[i];
        int occ = 0;
        for (size_t k = 0; k < i; ++k) {
            if (ops0[k].op == a.op && ops0[k].groupIdx == a.groupIdx) ++occ;
        }
        const LampOp* match = nullptr;
        int curOcc = 0;
        for (const auto& b : ops1) {
            if (b.op == a.op && b.groupIdx == a.groupIdx) {
                if (curOcc == occ) { match = &b; break; }
                ++curOcc;
            }
        }
        float va = a.a, vb = a.b, vc = a.c;
        if (match) {
            va = lerpf(a.a, match->a, u);
            vb = lerpf(a.b, match->b, u);
            vc = lerpf(a.c, match->c, u);
        }
        applyLampOp(a, va, vb, vc);
    }
}

void RStar3dState::stepLamps(double nowSec) {
    if (nextActResetSec > 0.0 && nowSec >= nextActResetSec) {
        nextActResetSec = 0.0;
        setLampMode(postActLampMode, nowSec);
    }
    if (!lampBinLoaded) {
        // 时序表缺失时的静态兜底（不会黑灯）
        if (lampMode == "off") {
            setGroup("FRONT", 0.0f);
            setStopLamp(0.0f);
        } else {
            setGroup("FRONT", 1.0f);
        }
        return;
    }
    int mIdx = -1;
    for (size_t i = 0; i < lampModeOrder.size() && i < lampModes.size(); ++i) {
        if (lampMode == lampModeOrder[i]) { mIdx = (int)i; break; }
    }
    if (mIdx < 0) mIdx = 2; // drl
    double dt = (lampModeStartSec > 0.0) ? (nowSec - lampModeStartSec) : 0.0;
    replayLampFrameBlend(mIdx, (float)std::max(0.0, dt), 0.0f);
}

int RStar3dState::interiorIndexForString(const std::string& s) const {
    std::string t = s;
    t.erase(std::remove_if(t.begin(), t.end(), [](unsigned char c) { return !isdigit(c); }), t.end());
    int idx = 0;
    if (!t.empty()) idx = atoi(t.c_str());
    if (idx < 0) idx = 0;
    if (idx >= rstar3d::kInteriorCount) idx = rstar3d::kInteriorCount - 1;
    // 若字符串本身是 key（如 "mocha"）也支持
    for (int i = 0; i < rstar3d::kInteriorCount; ++i) {
        if (s == rstar3d::kInteriorKeys[i]) return i;
    }
    return idx;
}

void RStar3dState::setInterior(int idx) {
    if (idx < 0) idx = 0;
    if (idx >= rstar3d::kInteriorCount) idx = rstar3d::kInteriorCount - 1;
    curInteriorIdx = idx;
    // 角色 → 配色列：leather=col1, cloth=col2, trim=col3, headliner=col4, dashtop=col5
    const char* roleKeys[5] = {"leather", "cloth", "trim", "headliner", "dashtop"};
    int cols[5] = {1, 2, 3, 4, 5};
    float roughs[5] = {0.52f, 0.88f, 0.30f, 0.90f, 0.58f};
    float metals[5] = {0.0f, 0.0f, 0.62f, 0.0f, 0.0f};
    for (int k = 0; k < 5; ++k) {
        float3 c = hexToLinear(rstar3d::kInteriorSchemes[idx][cols[k]]);
        auto it = interiorMIs.find(roleKeys[k]);
        if (it == interiorMIs.end()) continue;
        for (MaterialInstance* mi : it->second) {
            setI(mi, "baseColorIndex", -1);
            setF4(mi, "baseColorFactor", c.r, c.g, c.b, 1.0f);
            setF(mi, "roughnessFactor", roughs[k]);
            setF(mi, "metallicFactor", metals[k]);
            setI(mi, "emissiveIndex", -1);
            setF(mi, "emissiveStrength", 0.0f);
        }
    }
}

void RStar3dState::setPaint(const std::string& hexIn, bool matte) {
    std::string hex = lowerStr(hexIn);
    for (int i = 0; i < rstar3d::kPaintMigrateCount; ++i) {
        if (hex == rstar3d::kPaintMigrate[i].fromHex) { hex = rstar3d::kPaintMigrate[i].toHex; break; }
    }
    const float* r = rstar3d::kPaintRecipeDefault;
    for (int i = 0; i < rstar3d::kPaintCount; ++i) {
        if (hex == rstar3d::kPaintRecipes[i].hex) { r = rstar3d::kPaintRecipes[i].r; break; }
    }
    curPaintHex = hex;
    curPaintMatte = matte;

    float metallic = r[0] * 0.55f;
    float rough = r[1];
    float coat = r[2];
    float coatRough = r[3];
    float emStrength = 0.0f;
    if (matte) {
        rough = std::max(rough, 0.55f);
        coat = coat * 0.2f;
        metallic *= 0.8f;
    }
    float L = 0.2126f * r[7] + 0.7152f * r[8] + 0.0722f * r[9];
    auto adjC = [&](float c) { return clamp01(((c - L) * r[5] + L) * r[6]); };
    float outR = adjC(r[7]), outG = adjC(r[8]), outB = adjC(r[9]);
    if (!matte) emStrength = (L < 0.06f) ? 0.04f : 0.072f;
    else emStrength = (L < 0.06f) ? 0.03f : 0.045f;

    for (MaterialInstance* mi : paintMIs) {
        setF(mi, "metallicFactor", metallic);
        setF(mi, "roughnessFactor", rough);
        setF(mi, "clearCoatFactor", coat);
        setF(mi, "clearCoatRoughnessFactor", coatRough);
        setI(mi, "clearCoatNormalIndex", -1);
        setI(mi, "aoIndex", -1);
        setF(mi, "aoStrength", 0.0f);
        setI(mi, "baseColorIndex", -1);
        setF4(mi, "baseColorFactor", outR, outG, outB, 1.0f);
        setI(mi, "emissiveIndex", -1);
        setF3(mi, "emissiveFactor", outR, outG, outB);
        setF(mi, "emissiveStrength", emStrength);
        if (r[4] > 0.001f && texFlakeNormal) {
            setTex(mi, "normalMap", texFlakeNormal, sampFlake);
            setI(mi, "normalIndex", 0);
            setF(mi, "normalScale", r[4]);
            mat3f uvMat;
            for (int cc = 0; cc < 3; ++cc) for (int rr = 0; rr < 3; ++rr) uvMat[cc][rr] = 0.0f;
            uvMat[0][0] = 10.0f; uvMat[1][1] = 10.0f; uvMat[2][2] = 1.0f;
            setMat3(mi, "normalUvMatrix", uvMat);
        } else {
            setI(mi, "normalIndex", -1);
            setF(mi, "normalScale", 0.0f);
        }
    }
}

void RStar3dState::applyScene(const std::string& keyIn) {
    std::string key = keyIn;
    if (key == "black") key = "nightGarage";
    currentScene = key;
    std::string def;
    for (int i = 0; i < rstar3d::kSceneDefCount; ++i) {
        std::string cand = rstar3d::kSceneDefs[i];
        std::vector<std::string> parts = splitStr(cand, '|');
        if (!parts.empty() && parts[0] == key) { def = cand; break; }
    }
    // 兜底：若外部生成表未更新到最新值，对 ctrlBody/ctrlCabin 强制对齐 Java 原版参数行
    if (key == "ctrlBody") def = "ctrlBody|车身|101113|1c1e22|0.94|0.00|0.44|fff3e8|1.05|10.5|10.5|11.5|b4c8e0|0.28|-8|5|-9|0.00|0.92";
    if (key == "ctrlCabin") def = "ctrlCabin|座舱|070a12|070a12|0.95|0.00|0.64|eef4ff|1.18|6.5|9.5|7.5|9ab8e8|0.52|-5|6|-5|0.00|1.06";
    if (def.empty()) {
        for (int i = 0; i < rstar3d::kSceneDefCount; ++i) {
            std::string cand = rstar3d::kSceneDefs[i];
            std::vector<std::string> parts = splitStr(cand, '|');
            if (!parts.empty() && parts[0] == "studio") { def = cand; break; }
        }
        if (def.empty()) def = "studio|studio|2a3140|9a9493|0.85|0.05|0.46|ffe3c6|1.12|7.5|6.5|-8|9cb8d8|0.42|-7|5|8|0.12|0.96";
    }
    std::vector<std::string> f = splitStr(def, '|');
    if (f.size() < 19) return;

    // FIX5_JAVA_LIGHTS：严格按 Java Car3dView.applyScene（3993~4074）参数公式配置灯光与曝光
    float iblScaleF = (float)atof(f[6].c_str());
    if (iblScaleF < 0.0f) iblScaleF = 0.0f;
    if (ibl) ibl->setIntensity(iblScaleF * 6200.0f);

    float3 keyCol = hexToLinear(f[7]);
    float keyLux = (float)atof(f[8].c_str()) * 11200.0f;
    float3 keyPos((float)atof(f[9].c_str()), (float)atof(f[10].c_str()), (float)atof(f[11].c_str()));
    float3 fillCol = hexToLinear(f[12]);
    float rimCd = (float)atof(f[13].c_str()) * 36000.0f;
    float3 fillPos((float)atof(f[14].c_str()), (float)atof(f[15].c_str()), (float)atof(f[16].c_str()));

    LightManager& lm = engine->getLightManager();
    // 1) 主方向光 sunEntity：位置 (sx,sy,sz)，方向 -pos/len（Java setDirection(-sx/len,-sy/len,-sz/len)）
    if (!keySpot.isNull()) {
        auto li = lm.getInstance(keySpot);
        if (li) {
            float kl = sqrtf(keyPos.x*keyPos.x + keyPos.y*keyPos.y + keyPos.z*keyPos.z);
            if (kl < 0.001f) kl = 1.0f;
            lm.setColor(li, keyCol);
            lm.setIntensity(li, keyLux);
            lm.setPosition(li, keyPos);
            lm.setDirection(li, float3(-keyPos.x/kl, -keyPos.y/kl, -keyPos.z/kl));
        }
    }
    // 2) 轮廓点光 rimEntity（POINT）：位置 fillPos、颜色 fillCol、强度 rimCd
    if (!fillSpot.isNull()) {
        auto li = lm.getInstance(fillSpot);
        if (li) {
            lm.setColor(li, fillCol);
            lm.setIntensityCandela(li, rimCd);
            lm.setPosition(li, fillPos);
        }
    }
    // 3) 关闭多余第三盏方向光 rimDir
    if (!rimDir.isNull()) {
        auto li = lm.getInstance(rimDir);
        if (li) lm.setIntensity(li, 0.0f);
    }
    // 4) 顶光 topLight：ctrlBody/ctrlCabin 强度 0，其余 14000*(iblScale/0.70) cd
    if (!topLightEnt.isNull()) {
        auto li = lm.getInstance(topLightEnt);
        if (li) {
            bool noTop = (key == "ctrlBody" || key == "ctrlCabin");
            lm.setPosition(li, float3(0.0f, 12.0f, 0.0f));
            lm.setIntensityCandela(li, noTop ? 0.0f : (14000.0f * (iblScaleF / 0.70f)));
        }
    }
    // 5) 暖色点光 warmLight：d[17]*40000 cd，位置 (10,1.4,-5)
    if (!warmLightEnt.isNull()) {
        auto li = lm.getInstance(warmLightEnt);
        if (li) {
            lm.setPosition(li, float3(10.0f, 1.4f, -5.0f));
            lm.setIntensityCandela(li, (float)atof(f[17].c_str()) * 40000.0f);
        }
    }
    // 6) 座舱点光 cabinLight 常亮（随车门开度在 320~1700 cd 呼吸）
    updateCabinLightLevel();

    sceneExp = (float)atof(f[18].c_str());
    if (sceneExp <= 0.05f) sceneExp = 1.0f;
    applyExposure();

    // 7) clearColor：与 Java 一致设为不透明背景色 bg = hexLin(d[2])，alpha = 1.0
    if (renderer) {
        float3 bg = hexToLinear(f[2]);
        filament::Renderer::ClearOptions co{};
        co.clear = true;
        co.clearColor = math::double4((double)bg.r, (double)bg.g, (double)bg.b, 1.0);
        renderer->setClearOptions(co);
    }

    // 8) 舞台接管：挂载天幕/地面/舞台几何与舞台点光
    if (engine && scene && matProvider) {
        stageCtx.engine = engine;
        stageCtx.scene = scene;
        stageCtx.matProvider = matProvider;
        stageCtx.resourceDir = "";
        float gr = 0.2f, gg = 0.2f, gb = 0.2f;
        float sr = 0.1f, sg = 0.1f, sb = 0.15f;
        auto hexToLin3 = [](const std::string& hexStr, float& outR, float& outG, float& outB) {
            std::string h = hexStr;
            if (h.rfind("0x", 0) == 0) h = h.substr(2);
            if (h.size() < 6) return;
            unsigned long hv = strtoul(h.c_str(), nullptr, 16);
            auto ch = [](unsigned c) -> float { float v = c / 255.0f; return v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f); };
            outR = ch((unsigned)((hv >> 16) & 0xFF));
            outG = ch((unsigned)((hv >> 8) & 0xFF));
            outB = ch((unsigned)(hv & 0xFF));
        };
        hexToLin3(f[3], gr, gg, gb);
        hexToLin3(f[2], sr, sg, sb);
        rstar3d::stages::applyScene(stageCtx, stageReg, key, gr, gg, gb, sr, sg, sb, ibl);
        // 仅在首页模式且非车控场景时更新 homeStageKey，防止车控/座舱把首页场景污染成 ctrlBody/skywhite
        if (ctrlMode == "home" && key != "ctrlBody" && key != "ctrlCabin") {
            homeStageKey = key;
            if (key == "nightShadow") pausedFlag = false;
        }
    }

    // 9) FIX5_CTRL_STAGE_SYNC：车控隐藏天幕球与通用大地面，挂载专属车控舞台（灰垫+波纹 或 座舱裁剪框）
    ensureCtrlStagesBuilt();
    bool isCtrlScene = (key == "ctrlBody" || key == "ctrlCabin");
    if (isCtrlScene) {
        if (!stageReg.shared.skyDomeEntity.isNull()) scene->remove(stageReg.shared.skyDomeEntity);
        if (!stageReg.shared.groundEntity.isNull()) scene->remove(stageReg.shared.groundEntity);
    }
    syncCtrlStageBundles();
}

void RStar3dState::applyExposure() {
    if (!camera) return;
    float base = std::max(0.02f, sceneExp);
    float effective = base * (introActive ? std::max(0.00005f, introExpMul) : 1.0f);
    effective = std::max(0.00005f, effective);
    float ap = 6.3f / sqrtf(effective / 1.05f);
    camera->setExposure(ap, 0.008f, 100.0f);
}

void RStar3dState::setFov(float fov) {
    camFov = fov;
    if (!camera) return;
    CAMetalLayer* layer = metalLayer;
    float w = layer ? (float)layer.bounds.size.width : 360.0f;
    float h = layer ? (float)layer.bounds.size.height : 360.0f;
    if (layer && layer.drawableSize.width > 0 && layer.drawableSize.height > 0) {
        w = (float)layer.drawableSize.width;
        h = (float)layer.drawableSize.height;
    }
    float aspect = (h > 1.0f) ? (w / h) : 1.0f;
    camera->setProjection(fov, aspect, 0.1, 650.0, Camera::Fov::VERTICAL);
}

void RStar3dState::applyPresetV(float const v[5], bool instant, double nowSec) {
    float a = v[0], b = v[1], y = v[2], t = v[3], fov = v[4];
    float yawDeg = rad2deg(atan2f(b, a));
    float ax = b * 1.9f, az = a * 1.9f;
    float dy = (y - t) * 1.9f;
    float dh = hypotf(ax, az);
    float pitchDeg = rad2deg(atan2f(dy, std::max(0.001f, dh)));
    float R = sqrtf(dh * dh + dy * dy);
    float hVis = 2.0f * R * tanf(deg2rad(fov * 0.5f));
    float targetY = 0.73f + 0.064f * hVis;

    // 原版 embedMode 8 角点透视包围盒精确居中：水平中点 50%、垂直中点 56.2%（页头与快捷栏正中）
    float targetX = 0.0f, targetZ = 0.0f;
    {
        double ry = (double)deg2rad(yawDeg), rp = (double)deg2rad(pitchDeg);
        float cx = (float)((double)R * cos(rp) * sin(ry));
        float cy = std::max(0.22f, (float)((double)targetY + (double)R * sin(rp)));
        float cz = (float)((double)R * cos(rp) * cos(ry));
        float fx = -cx, fy = targetY - cy, fz = -cz;
        float fl = sqrtf(fx*fx + fy*fy + fz*fz);
        if (fl > 1e-4f) { fx /= fl; fy /= fl; fz /= fl; }
        float rx = -fz, rz = fx;
        float rl = hypotf(rx, rz);
        if (rl > 1e-4f) { rx /= rl; rz /= rl; }
        float ux = -rz * fy, uy = rz * fx - rx * fz, uz = rx * fy;
        float sxMin = 1e9f, sxMax = -1e9f, syMin = 1e9f, syMax = -1e9f;
        float xs[2] = {-0.98f, 0.98f}, ys[2] = {0.0f, 1.44f}, zs[2] = {-2.32f, 2.32f};
        for (int xi = 0; xi < 2; ++xi) for (int yi = 0; yi < 2; ++yi) for (int zi = 0; zi < 2; ++zi) {
            float vx = xs[xi] - cx, vy = ys[yi] - cy, vz = zs[zi] - cz;
            float dep = std::max(0.5f, vx*fx + vy*fy + vz*fz);
            float sx = (vx*rx + vz*rz) / dep;
            float sy = (vx*ux + vy*uy + vz*uz) / dep;
            sxMin = std::min(sxMin, sx); sxMax = std::max(sxMax, sx);
            syMin = std::min(syMin, sy); syMax = std::max(syMax, sy);
        }
        float panR = 0.5f * (sxMin + sxMax) * R;
        targetX = rx * panR;
        targetZ = rz * panR;
        float wantSy = -0.124f * tanf(deg2rad(fov * 0.5f));
        float syMid = 0.5f * (syMin + syMax);
        targetY += (syMid - wantSy) * R;
    }

    introActive = false;
    autoSpin = false;
    if (instant) {
        camAnimActive = false;
        yaw = yawDeg;
        pitch = pitchDeg;
        dist = R;
        target[0] = targetX; target[1] = targetY; target[2] = targetZ;
        setFov(fov);
        pitchOffset = 0.0f;
        updateCameraPose();
    } else {
        fromYaw = yaw; fromPitch = pitch; fromDist = dist; fromTargetY = target[1]; fromFov = camFov;
        fromTargetX = (float)target[0]; fromTargetZ = (float)target[2];
        float dyaw = fmodf(yawDeg - yaw + 540.0f, 360.0f) - 180.0f;
        toYaw = yaw + dyaw; toPitch = pitchDeg; toDist = R; toTargetY = targetY; toFov = fov;
        toTargetX = targetX; toTargetZ = targetZ;
        camAnimStartSec = nowSec;
        camAnimActive = true;
    }
}

void RStar3dState::applyViewPreset(const std::string& key, bool instant, double nowSec) {
    currentView = key;
    if (ctrlMode == "home") homeViewKey = key;
    if (key == "top") {
        float v[5] = {-0.18f, 0.0f, 6.6f, 0.5f, 76.0f};
        applyPresetV(v, instant, nowSec);
        return;
    }
    for (int i = 0; i < rstar3d::kViewCount; ++i) {
        if (key == rstar3d::kViewPresets[i].key) {
            applyPresetV(rstar3d::kViewPresets[i].v, instant, nowSec);
            return;
        }
    }
    // "yaw:deg" 支持：保持当前 dist/pitch 的方位角旋转，避免突兀跳变
    if (startsWith(key, "yaw:")) {
        float deg = (float)atof(key.c_str() + 4);
        pitch = 12.0f;
        dist = 11.5f;
        target[0] = 0.0f; target[1] = 0.78f; target[2] = 0.0f;
        if (instant) {
            camAnimActive = false;
            yaw = deg;
            setFov(36.0f);
            pitchOffset = 0.0f;
        } else {
            fromYaw = yaw; fromPitch = pitch; fromDist = dist; fromTargetY = target[1]; fromFov = camFov;
            toYaw = deg; toPitch = 12.0f; toDist = 11.5f; toTargetY = 0.78f; toFov = 36.0f;
            camAnimStartSec = nowSec;
            camAnimActive = true;
        }
    }
}

void RStar3dState::updateCameraPose() {
    if (!camera) return;
    if (ctrlMode == "body") {
        camera->lookAt({0.0, 10.1, -0.58}, {0.0, 0.5, -0.58}, {0.0, 0.0, 1.0});
        return;
    }
    if (ctrlMode == "cabin") {
        camera->lookAt({0.0, 6.10, -0.22}, {0.0, 0.85, -0.22}, {0.0, 0.0, 1.0});
        return;
    }
    float minP = (introActive && (introKey == "rightturn" || introKey == "rightout")) ? -10.0f : -8.0f;
    float p = clampf(pitch + pitchOffset, minP, 72.0f);
    float yr = deg2rad(yaw), pr = deg2rad(p);
    double ex = target[0] + (double)dist * cos(pr) * sin(yr);
    double ey = std::max(0.22f, target[1] + dist * sin(pr));
    double ez = target[2] + (double)dist * cos(pr) * cos(yr);
    camera->lookAt({ex, (double)(float)ey, ez}, {(double)target[0], (double)target[1], (double)target[2]}, {0.0, 1.0, 0.0});
}

bool RStar3dState::isCabinEntityKept(Entity e, TransformManager& tm) const {
    if (!asset || e.isNull()) return false;
    const char* nc = asset->getName(e);
    std::string en = nc ? nc : "";
    if (isCabinKeepEntity(en)) return true;
    // 双保险：沿父节点链向上查 6 层（GLB 节点名挂在父节点、renderable 挂在子节点时同样保留内饰）
    TransformManager::Instance ti = tm.getInstance(e);
    for (int d = 0; d < 6 && ti; ++d) {
        Entity pe = tm.getParent(ti);
        if (pe.isNull()) break;
        if (pe.getId() == rootEntity.getId()) break;
        const char* pc = asset->getName(pe);
        if (pc && isCabinKeepEntity(std::string(pc))) return true;
        ti = tm.getInstance(pe);
    }
    return false;
}

void RStar3dState::setCabinCutaway(bool on) {
    if (!engine || !asset || !scene) return;
    TransformManager& tm = engine->getTransformManager();
    // 1) 先把上一轮 remove 掉的车实体全部 add 回场景并清空记录（cabinHidden 不变量保证这些实体此刻不在场景中，绝不会重复 add）
    for (Entity e : cabinHidden) {
        if (!e.isNull()) scene->addEntity(e);
    }
    cabinHidden.clear();

    if (!on) {
        cabinCutaway = false;
        return;
    }

    // 2) 开启座舱剖视：保留座椅/方向盘/中控内饰/内门饰，其余非保留车实体直接从 Scene 物理移除（完全不碰 layerMask）
    RenderableManager& rm = engine->getRenderableManager();
    const Entity* ents = asset->getEntities();
    size_t n = asset->getEntityCount();
    for (size_t i = 0; i < n; ++i) {
        Entity e = ents[i];
        if (e.isNull()) continue;
        RenderableManager::Instance ri = rm.getInstance(e);
        if (!ri) continue;
        if (isCabinEntityKept(e, tm)) continue;
        scene->remove(e);
        cabinHidden.push_back(e);
    }
    cabinCutaway = true;
}

void RStar3dState::updateCabinLightLevel() {
    if (!engine || cabinLightEnt.isNull()) return;
    LightManager& lm = engine->getLightManager();
    auto li = lm.getInstance(cabinLightEnt);
    if (!li) return;
    // 对应 Java updateCabinLight：常亮 320cd，车门开启角度越大车内阅读灯越亮（最高 1700cd）
    float doorOpen = 0.0f;
    for (int i = 0; i < 4; ++i) {
        float c = clamp01(rig[i].cur);
        if (c > doorOpen) doorOpen = c;
    }
    lm.setPosition(li, float3(0.0f, 1.24f, 0.10f));
    lm.setIntensityCandela(li, 320.0f + 1380.0f * doorOpen);
}

static void buildTireWavePixels(int S, std::vector<uint8_t>& out) {
    out.assign((size_t)S * S * 4, 0);
    const float half = S * 0.5f;
    auto ss = [](float a, float b, float x) -> float {
        float t = std::min(1.0f, std::max(0.0f, (x - a) / (b - a)));
        return t * t * (3.0f - 2.0f * t);
    };
    for (int iy = 0; iy < S; ++iy) {
        float dy = (iy + 0.5f - half) / half;
        for (int ix = 0; ix < S; ++ix) {
            float dx = (ix + 0.5f - half) / half;
            float d = sqrtf(dx*dx + dy*dy);
            float alpha = 0.0f;
            if (d < 1.0f) {
                float envIn = ss(0.05f, 0.24f, d);
                float envOut = powf(std::max(0.0f, 1.0f - d), 2.15f);
                float env = envIn * envOut;
                float wave = 0.5f + 0.5f * cosf(powf(d, 0.78f) * 145.0f);
                float rings = powf(wave, 2.6f);
                float aura = expf(-powf((d - 0.30f) / 0.26f, 2.0f)) * 0.42f;
                alpha = std::min(1.0f, std::max(0.0f, env * (rings * 1.05f + 0.16f) + aura * envOut));
            }
            size_t idx = ((size_t)iy * S + ix) * 4;
            out[idx + 0] = 255;
            out[idx + 1] = 255;
            out[idx + 2] = 255;
            out[idx + 3] = (uint8_t)std::min(255, std::max(0, (int)lroundf(alpha * 255.0f)));
        }
    }
}

static void buildGrayGradPixels(int S, std::vector<uint8_t>& out) {
    out.assign((size_t)S * S * 4, 255);
    const unsigned int cols[6] = {0x383b41, 0x2e3137, 0x23252a, 0x181a1e, 0x101113, 0x101113};
    const float pos[6] = {0.00f, 0.18f, 0.36f, 0.54f, 0.72f, 1.00f};
    const float half = S * 0.5f;
    for (int iy = 0; iy < S; ++iy) {
        for (int ix = 0; ix < S; ++ix) {
            float dx = (ix + 0.5f - half) / half, dy = (iy + 0.5f - half) / half;
            float d = std::min(1.0f, sqrtf(dx*dx + dy*dy));
            int seg = 0;
            while (seg < 4 && d > pos[seg + 1]) ++seg;
            float t = (d - pos[seg]) / std::max(1e-4f, pos[seg + 1] - pos[seg]);
            t = std::min(1.0f, std::max(0.0f, t));
            auto mixC = [&](int sh) -> uint8_t {
                float c0 = (float)((cols[seg] >> sh) & 0xFF);
                float c1 = (float)((cols[seg+1] >> sh) & 0xFF);
                return (uint8_t)lroundf(c0 + (c1 - c0) * t);
            };
            size_t idx = ((size_t)iy * S + ix) * 4;
            out[idx + 0] = mixC(16);
            out[idx + 1] = mixC(8);
            out[idx + 2] = mixC(0);
            out[idx + 3] = 255;
        }
    }
}

void RStar3dState::ensureCtrlStagesBuilt() {
    if (ctrlStagesBuilt || !engine || !scene) return;
    stageCtx.engine = engine;
    stageCtx.scene = scene;
    stageCtx.matProvider = matProvider;
    rstar3d::stages::ensureSharedInitialized(stageCtx, stageReg);
    using namespace rstar3d::stages;

    // ---- A. ctrlBody 舞台：15x15 灰径向渐变地垫 + 4 轮各 2 层共 8 个同心声波波纹 ----
    {
        auto itB = stageReg.bundles.find("ctrlBody");
        if (itB != stageReg.bundles.end() && itB->second.built) {
            ctrlStagesBuilt = true;
            syncCtrlStageBundles();
            return;
        }
        StageBundle& cb = stageReg.bundles["ctrlBody"];
        cb.built = true;
        cb.visible = true; // addQuad 已将实体加入 scene，初值必须标 true 以便紧接着 setBundleVisible(false) 真正 remove

        const int GS = 256;
        std::vector<uint8_t> gpx;
        buildGrayGradPixels(GS, gpx);
        void* gbuf = malloc(gpx.size());
        if (gbuf) {
            memcpy(gbuf, gpx.data(), gpx.size());
            Texture* gTex = uploadRgba8Pixels(stageCtx, GS, GS, gbuf, true, true, false);
            MaterialInstance* floorMI = makeStageMI(stageCtx, false, true, false, true, true, "ctrl_gray_floor");
            if (floorMI && gTex) {
                miClearAllMaps(floorMI);
                miSetI(floorMI, "baseColorIndex", 0);
                miSetTex(floorMI, "baseColorMap", gTex, stageReg.shared.sampClamp);
                miSetUvScale(floorMI, "baseColorUvMatrix", "baseColorUvMatrix", 1.0f, 1.0f, true);
                miSetI(floorMI, "baseColorIndex", 0);
                miSetRGBA(floorMI, "baseColorFactor", 1.0f, 1.0f, 1.0f, 1.0f);
                miSetF(floorMI, "metallicFactor", 0.0f);
                miSetF(floorMI, "roughnessFactor", 0.94f);
                if (miHasParam(floorMI, "clearCoatFactor")) floorMI->setParameter("clearCoatFactor", 0.0f);
                miSetUvScale(floorMI, "emissiveUvMatrix", "emissiveIndex", 1.0f, 1.0f, true);
                miSetTex(floorMI, "emissiveMap", gTex, stageReg.shared.sampClamp);
                miSetRGB(floorMI, "emissiveFactor", 1.0f, 1.0f, 1.0f);
                miSetF(floorMI, "emissiveStrength", 0.58f);
            }
            addQuad(stageCtx, stageReg, cb, TransformManager::Instance(0), 15.0f, 15.0f, 0.0f, 0.003f, 0.0f,
                    (-3.14159265358979323846f * 0.5f), 0.0f, 0.0f, floorMI, true, 1);
        }

        const int WS = 256;
        std::vector<uint8_t> wpx;
        buildTireWavePixels(WS, wpx);
        void* wbuf = malloc(wpx.size());
        Texture* waveTex = nullptr;
        if (wbuf) {
            memcpy(wbuf, wpx.data(), wpx.size());
            waveTex = uploadRgba8Pixels(stageCtx, WS, WS, wbuf, false, true, false);
        }
        const float tyreBase[4][3] = {
            { 0.90f, 0.016f,  1.42f},
            {-0.90f, 0.016f,  1.42f},
            { 0.90f, 0.016f, -1.38f},
            {-0.90f, 0.016f, -1.38f}
        };
        tyreWaveEnts.clear();
        tyreWaveMIs.clear();
        for (int i = 0; i < 4; ++i) {
            for (int layer = 0; layer < 2; ++layer) {
                MaterialInstance* mi = makeStageMI(stageCtx, true, true, true, true, false, "tyre_wave_glow");
                if (mi) {
                    miClearAllMaps(mi);
                    miSetI(mi, "baseColorIndex", 0);
                    miSetTex(mi, "baseColorMap", waveTex, stageReg.shared.sampClamp);
                    miSetUvScale(mi, "baseColorUvMatrix", "baseColorUvMatrix", 1.0f, 1.0f, true);
                    miSetI(mi, "baseColorIndex", 0);
                    miSetRGBA(mi, "baseColorFactor", 0.18f, 0.72f, 1.0f, 0.65f);
                }
                float yOff = tyreBase[i][1] + (layer == 1 ? 0.002f : 0.0f);
                Entity e = addQuad(stageCtx, stageReg, cb, TransformManager::Instance(0), 1.52f, 1.72f,
                                   tyreBase[i][0], yOff, tyreBase[i][2], (-3.14159265358979323846f * 0.5f), 0.0f, 0.0f, mi, false, 5);
                tyreWaveMIs.push_back(mi);
                tyreWaveEnts.push_back(e);
            }
        }
        setBundleVisible(stageCtx, cb, false);
    }

    // ---- B. ctrlCabin 舞台：复刻原版空间裁剪（y=1.34m 四块水平遮罩留 |x|<=0.72, z in [-1.24,1.50] 窗口 + y=0.12 地板）----
    {
        StageBundle& cc = stageReg.bundles["ctrlCabin"];
        cc.built = true;
        cc.visible = true; // 同上：确保随后 setBundleVisible(false) 全部移除隐藏
        const float kPiHalf = (-3.14159265358979323846f * 0.5f);
        auto addMask = [&](float w, float h, float x, float y, float z, unsigned hex, int prio) {
            MaterialInstance* mi = makeUnlitColorMI(stageCtx, hex, 1.0f, true);
            addQuad(stageCtx, stageReg, cc, TransformManager::Instance(0), w, h, x, y, z, kPiHalf, 0.0f, 0.0f, mi, false, prio);
        };
        addMask(4.0f, 9.0f,  2.72f, 1.34f,  0.00f, 0x070a12, 6);
        addMask(4.0f, 9.0f, -2.72f, 1.34f,  0.00f, 0x070a12, 6);
        addMask(9.0f, 4.5f,  0.00f, 1.34f, -3.49f, 0x070a12, 6);
        addMask(9.0f, 4.5f,  0.00f, 1.34f,  3.75f, 0x070a12, 6);
        addMask(1.56f, 2.86f, 0.00f, 0.12f, 0.12f, 0x080b13, 2);
        setBundleVisible(stageCtx, cc, false);
    }

    ctrlStagesBuilt = true;
}

void RStar3dState::syncCtrlStageBundles() {
    if (!ctrlStagesBuilt || !stageCtx.scene) return;
    auto& cbMap = stageReg.bundles;
    bool wantBody = (ctrlMode == "body");
    bool wantCabin = (ctrlMode == "cabin");
    if (cbMap.count("ctrlBody")) {
        rstar3d::stages::setBundleVisible(stageCtx, cbMap["ctrlBody"], wantBody);
    }
    if (cbMap.count("ctrlCabin")) {
        rstar3d::stages::setBundleVisible(stageCtx, cbMap["ctrlCabin"], wantCabin);
    }
    if ((wantBody || wantCabin) && !stageReg.shared.groundEntity.isNull() && scene) {
        scene->remove(stageReg.shared.groundEntity);
        if (!stageReg.shared.skyDomeEntity.isNull()) scene->remove(stageReg.shared.skyDomeEntity);
    }
}

void RStar3dState::updateCtrlTyreWaveAnim() {
    if (ctrlMode != "body" || tyreWaveMIs.size() < 8 || tyreWaveEnts.size() < 8 || !engine) return;
    using namespace rstar3d::stages;
    TransformManager& tm = engine->getTransformManager();
    const float tyreBase[4][3] = {
        { 0.90f, 0.016f,  1.42f},
        {-0.90f, 0.016f,  1.42f},
        { 0.90f, 0.016f, -1.38f},
        {-0.90f, 0.016f, -1.38f}
    };
    const float period = 2.35f; // 与原版权重呼吸周期一致
    float ph = (float)fmod((double)simClock, (double)period) / period;
    for (int i = 0; i < 4; ++i) {
        bool warn = tyreWarn[i];
        float cr = warn ? 1.0f : 0.18f;
        float cg = warn ? 0.58f : 0.72f;
        float cb = warn ? 0.18f : 1.00f;
        for (int layer = 0; layer < 2; ++layer) {
            int idx = i * 2 + layer;
            float p = fmodf(ph + layer * 0.5f + i * 0.07f, 1.0f);
            if (p < 0.0f) p += 1.0f;
            float s = 0.62f + 0.84f * p;
            float a = 0.98f * powf(1.0f - p, 1.6f) + 0.04f;
            a *= 0.72f; // 贴图峰值 alpha 已偏高，叠乘后保持精致通透的全息细环观感
            Entity e = tyreWaveEnts[idx];
            if (!e.isNull()) {
                TransformManager::Instance ti = tm.getInstance(e);
                if (ti) {
                    float dxOut = tyreBase[i][0] >= 0.0f ? 1.0f : -1.0f;
                    float dzOut = tyreBase[i][2] >= 0.0f ? 1.0f : -1.0f;
                    float outShift = (s - 0.62f) * 0.16f;
                    float px = tyreBase[i][0] + dxOut * outShift;
                    float pz = tyreBase[i][2] + dzOut * outShift * 1.15f;
                    float py = tyreBase[i][1] + (layer == 1 ? 0.002f : 0.0f);
                    tm.setTransform(ti, rstar3d::stages::trs(px, py, pz, (-3.14159265358979323846f * 0.5f), 0.0f, 0.0f, 1.52f * s, 1.72f * s, 1.0f));
                }
            }
            if (tyreWaveMIs[idx]) {
                MaterialInstance* mi = tyreWaveMIs[idx];
                miSetRGBA(mi, "baseColorFactor", cr, cg, cb, a);
            }
        }
    }
}

mat4f RStar3dState::buildBodyMatrix(const RigItem& it, float e) const {
    // 逐行对齐 Android Car3dView.rigMatrix(key, rest, t)（入参 e 已是 smooth01(t)）
    int idx = 0;
    for (int i = 0; i < 6; ++i) if (&rig[i] == &it) idx = i;
    float rx = it.rest[3][0], ry = it.rest[3][1], rz = it.rest[3][2];
    if (idx < 4) {
        // 车门：0=Door_LF, 1=Door_RF, 2=Door_LB, 3=Door_RB
        bool isLeft = (idx == 0 || idx == 2);
        bool isFront = (idx == 0 || idx == 1);
        float hx = isLeft ? (isFront ? 0.855f : 0.845f) : (isFront ? -0.855f : -0.845f);
        float hz = isFront ? 1.005f : -0.085f;
        float angle = deg2rad((isLeft ? -60.0f : 60.0f) * e);
        return matMul(matMul(matT(hx, ry, hz), matRotY(angle)), matT(rx - hx, 0.0f, rz - hz));
    } else if (idx == 5) {
        // Roof_Sunroof: T(rx, ry+0.0025*s, rz-0.4757*s) * Rx(-6.06*s deg)
        return matMul(matT(rx, ry + 0.0025f * e, rz - 0.4757f * e), matRotX(deg2rad(-6.06f * e)));
    } else {
        // Trunk_Body: T(rx, ry+0.0794*s, rz-0.0613*s) * Rx(66.83*s deg)
        return matMul(matT(rx, ry + 0.0794f * e, rz - 0.0613f * e), matRotX(deg2rad(66.83f * e)));
    }
}

void RStar3dState::updateBodyRig(float dt) {
    if (!engine) return;
    TransformManager& tm = engine->getTransformManager();
    float stepDur[6] = {1.05f, 1.05f, 1.05f, 1.05f, 1.25f, 1.35f};
    for (int i = 0; i < 6; ++i) {
        RigItem& it = rig[i];
        if (!it.valid || !it.ti) continue;
        if (fabsf(it.cur - it.target) < 0.0005f) {
            if (it.cur != it.target) {
                it.cur = it.target;
                float e = smooth01(it.cur);
                tm.setTransform(it.ti, buildBodyMatrix(it, e));
            }
            continue;
        }
        float diff = it.target - it.cur;
        float d = dt / stepDur[i];
        if (diff > d) it.cur += d;
        else if (diff < -d) it.cur -= d;
        else it.cur = it.target;
        float e = smooth01(it.cur);
        tm.setTransform(it.ti, buildBodyMatrix(it, e));
    }
    // 车窗玻璃升降（在车门局部空间平移 y，跟随车门开合）
    if (fabsf(winCur - winTarget) > 0.0005f || winCur != winTarget) {
        if (winCur < winTarget) winCur = std::min(winTarget, winCur + dt / 1.4f);
        else winCur = std::max(winTarget, winCur - dt / 1.4f);
        for (auto& kv : winGlassNodes) {
            if (!kv.first) continue;
            mat4f m = kv.second;
            m[3][1] = kv.second[3][1] - 0.34f * winCur;
            tm.setTransform(kv.first, m);
        }
    }
    // 后视镜折叠（逐行对齐 Android updateMirror: T(px,1,0.805)*(Ry(0.98*s*sign)*Rz(0.1*s*sign))*T(rest-pivot)）
    if (fabsf(mirrorCur - mirrorTarget) > 0.0005f || mirrorCur != mirrorTarget) {
        if (fabsf(mirrorCur - mirrorTarget) < 0.002f) {
            mirrorCur = mirrorTarget;
        } else {
            float d = dt / 0.9f;
            if (mirrorCur < mirrorTarget) mirrorCur = std::min(mirrorTarget, mirrorCur + d);
            else mirrorCur = std::max(mirrorTarget, mirrorCur - d);
        }
        float e = smooth01(mirrorCur);
        auto applyMir = [&](std::vector<std::pair<TransformManager::Instance, mat4f>>& list, float sign) {
            for (auto& kv : list) {
                if (!kv.first) continue;
                float px = (sign > 0.0f ? 0.805f : -0.805f);
                float restTx = kv.second[3][0], restTy = kv.second[3][1], restTz = kv.second[3][2];
                mat4f rot = matMul(matRotY(0.98f * e * sign), matRotZ(0.1f * e * sign));
                mat4f m = matMul(matT(px, 1.0f, 0.805f), matMul(rot, matT(restTx - px, restTy - 1.0f, restTz - 0.805f)));
                tm.setTransform(kv.first, m);
            }
        };
        applyMir(mirrorLNodes, 1.0f);
        applyMir(mirrorRNodes, -1.0f);
    }
}

void RStar3dState::refreshCarTransform() {
    if (!engine || !rootValid || !rootTI) return;
    TransformManager& tm = engine->getTransformManager();
    float sy = (ctrlMode == "home") ? 0.87f : 1.0f;
    float ty = (ctrlMode == "home") ? -0.001653f : 0.0f;
    float rad = deg2rad(carMotionRotDeg);
    float c = cosf(rad), s = sinf(rad);
    mat4f m;
    m[0][0] = c * sy; m[0][1] = 0.0f; m[0][2] = -s * sy; m[0][3] = 0.0f;
    m[1][0] = 0.0f; m[1][1] = sy; m[1][2] = 0.0f; m[1][3] = 0.0f;
    m[2][0] = s * sy; m[2][1] = 0.0f; m[2][2] = c * sy; m[2][3] = 0.0f;
    m[3][0] = carMotionX; m[3][1] = ty; m[3][2] = carMotionZ; m[3][3] = 1.0f;
    tm.setTransform(rootTI, m);
}

void RStar3dState::applyBody(const std::string& keyIn, bool on) {
    std::string k = keyIn;
    if (k == "trunk") k = "Trunk_Body";
    else if (k == "sunroof" || k == "Roof_Sunroof") k = "Roof_Sunroof";
    else if (k == "LF" || k == "RF" || k == "LB" || k == "RB") k = "Door_" + k;
    auto setIdx = [&](int i, bool v) { if (rig[i].valid) rig[i].target = v ? 1.0f : 0.0f; };
    if (k == "Door_LF") setIdx(0, on);
    else if (k == "Door_RF") setIdx(1, on);
    else if (k == "Door_LB") setIdx(2, on);
    else if (k == "Door_RB") setIdx(3, on);
    else if (k == "Trunk_Body") setIdx(4, on);
    else if (k == "Roof_Sunroof") setIdx(5, on);
    else if (k == "door" || k == "doors") { setIdx(0, on); setIdx(1, on); setIdx(2, on); setIdx(3, on); }
}

void RStar3dState::toggleAllBody() {
    bool anyOpen = (rig[0].target > 0.5f || rig[1].target > 0.5f || rig[2].target > 0.5f ||
                    rig[3].target > 0.5f || rig[4].target > 0.5f || rig[5].target > 0.5f);
    float v = anyOpen ? 0.0f : 1.0f;
    for (int i = 0; i < 6; ++i) if (rig[i].valid) rig[i].target = v;
}

void RStar3dState::setCtrlMode(const std::string& modeIn, double nowSec) {
    std::string m = (modeIn == "body" || modeIn == "cabin") ? modeIn : "home";
    ctrlMode = m;
    // Java applyCtrlMode：无条件停走秀、清位移、停自动旋转与相机过渡
    introActive = false;
    introKey.clear();
    introExpMul = 1.0f;
    carMotionX = 0.0f; carMotionZ = 0.0f; carMotionRotDeg = 0.0f;
    camAnimActive = false;
    autoSpin = false;
    pitchOffset = 0.0f;
    pausedFlag = false; // FIX5_WAKE_RENDER：切车控/座舱/首页立即唤醒渲染，防止空页面冻屏
    nextActResetSec = 0.0;

    if (m == "body") {
        setCabinCutaway(false);
        applyScene("ctrlBody");
        setFov(52.0f);
        camFov = 52.0f;
        setLampMode("drl", nowSec);
    } else if (m == "cabin") {
        setCabinCutaway(true);
        applyScene("ctrlCabin");
        setFov(42.0f);
        camFov = 42.0f;
        setLampMode("drl", nowSec);
    } else {
        setCabinCutaway(false);
        std::string hk = homeStageKey.empty() ? "nightLake" : homeStageKey;
        if (hk == "ctrlBody" || hk == "ctrlCabin") hk = "nightLake";
        applyScene(hk);
        applyViewPreset(homeViewKey.empty() ? "three" : homeViewKey, true, nowSec);
        setLampMode("drl", nowSec);
    }
    updateCabinLightLevel();
    refreshCarTransform();
    updateCameraPose();
    applyExposure();
}

void RStar3dState::applyAct(const std::string& key, double nowSec) {
    // 12 种灯效模式直接切
    static const char* lampKeys[12] = {"low", "off", "drl", "brake", "hazard", "left", "right", "leftlow", "breath", "unlock", "lock", "welcome"};
    for (int i = 0; i < 12; ++i) {
        if (key == lampKeys[i]) {
            setLampMode(key, nowSec);
            if (key == "brake") { postActLampMode = "drl"; nextActResetSec = nowSec + 1.7; }
            else if (key == "unlock" || key == "welcome" || key == "lock") { postActLampMode = "drl"; nextActResetSec = nowSec + 5.4; }
            else nextActResetSec = 0.0;
            return;
        }
    }
    if (key == "door-open") { applyBody("door", true); return; }
    if (key == "door-close") { applyBody("door", false); return; }
    if (key == "door") {
        bool anyDoor = rig[0].target > 0.5f || rig[1].target > 0.5f || rig[2].target > 0.5f || rig[3].target > 0.5f;
        applyBody("door", !anyDoor);
        return;
    }
    if (key == "trunk-open") { applyBody("Trunk_Body", true); return; }
    if (key == "trunk-close") { applyBody("Trunk_Body", false); return; }
    if (key == "trunk") { applyBody("Trunk_Body", rig[4].target < 0.5f); return; }
    if (key == "roof-open") { applyBody("Roof_Sunroof", true); return; }
    if (key == "roof-close") { applyBody("Roof_Sunroof", false); return; }
    if (key == "sunroof") { applyBody("Roof_Sunroof", rig[5].target < 0.5f); return; }
    if (key == "win-open") { winTarget = 1.0f; return; }
    if (key == "win-vent") { winTarget = 1.0f / 3.0f; return; }
    if (key == "win-close") { winTarget = 0.0f; return; }
    if (key == "mirror-fold" || key == "mirror") { mirrorTarget = 1.0f; return; }
    if (key == "mirror-unfold" || key == "mirror-open") { mirrorTarget = 0.0f; return; }
    if (key == "all-open") { for (auto& r : rig) if (r.valid) r.target = 1.0f; return; }
    if (key == "all-close") { for (auto& r : rig) if (r.valid) r.target = 0.0f; return; }
}

void RStar3dState::playIntro(const std::string& keyIn, double nowSec) {
    std::string key = keyIn;
    if (key == "exit") key = "rightout";
    if (key == "stop" || key == "off") {
        introActive = false;
        introExpMul = 1.0f;
        carMotionX = carMotionZ = carMotionRotDeg = 0.0f;
        refreshCarTransform();
        applyExposure();
        return;
    }
    int found = -1;
    for (int i = 0; i < rstar3d::kIntroCount; ++i) {
        if (key == rstar3d::kIntros[i].key) { found = i; break; }
    }
    if (found < 0) return;
    nextActResetSec = 0.0;
    introKey = key;
    introActive = true;
    prevMotionX = carMotionX; prevMotionZ = carMotionZ;
    introStartSec = nowSec;
    introLastCue = -1;
    introExpMul = 1.0f;
    camAnimActive = false;
    updateIntro(nowSec);
}

void RStar3dState::updateIntro(double nowSec) {
    if (!introActive) return;
    int idx = -1;
    for (int i = 0; i < rstar3d::kIntroCount; ++i) if (introKey == rstar3d::kIntros[i].key) { idx = i; break; }
    if (idx < 0) { introActive = false; introExpMul = 1.0f; applyExposure(); return; }
    const auto& spec = rstar3d::kIntros[idx];
    float t = (float)std::max(0.0, nowSec - introStartSec);
    float dur = std::max(0.1f, spec.dur);

    // 1. 触发 cues
    for (int c = 0; c < spec.cueCount; ++c) {
        if (c <= introLastCue) continue;
        const auto& cue = spec.cues[c];
        if (t >= cue.t) {
            std::string kind = cue.kind ? cue.kind : "";
            std::string val = cue.val ? cue.val : "";
            if (kind == "mode") {
                nextActResetSec = 0.0;
                setLampMode(val, nowSec);
            } else if (kind == "act") {
                applyAct(val, nowSec);
            } else if (kind == "scene") {
                applyScene(val);
            }
            introLastCue = c;
        }
    }

    // 2. cam 插值（{t, p0, p1, p2, p3, fov}）
    if (spec.camCount > 0) {
        float vOut[5] = {4.5f, 2.5f, 0.6f, 0.7f, 34.0f};
        if (t <= spec.cam[0][0] || spec.camCount == 1) {
            for (int k = 0; k < 5; ++k) vOut[k] = spec.cam[0][k + 1];
        } else if (t >= spec.cam[spec.camCount - 1][0]) {
            for (int k = 0; k < 5; ++k) vOut[k] = spec.cam[spec.camCount - 1][k + 1];
        } else {
            for (int c = 0; c < spec.camCount - 1; ++c) {
                float t0 = spec.cam[c][0], t1 = spec.cam[c + 1][0];
                if (t >= t0 && t <= t1) {
                    float u = (t1 - t0) > 0.0001f ? smooth01((t - t0) / (t1 - t0)) : 1.0f;
                    for (int k = 0; k < 5; ++k) vOut[k] = lerpf(spec.cam[c][k + 1], spec.cam[c + 1][k + 1], u);
                    break;
                }
            }
        }
        // 保持 introActive 计算机位（直接赋 yaw/pitch/dist/target/fov）
        float p0 = vOut[0], p1 = vOut[1], p2 = vOut[2], p3 = vOut[3], fov = vOut[4];
        yaw = rad2deg(atan2f(p1, p0));
        float hp = hypotf(p1, p0);
        pitch = rad2deg(atan2f(p2 - p3, std::max(0.001f, hp)));
        dist = 1.9f * sqrtf(hp * hp + (p2 - p3) * (p2 - p3));
        target[0] = 0.0f;
        target[1] = 2.0f * dist * tanf(deg2rad(fov * 0.5f)) * 0.064f + 0.73f;
        target[2] = 0.0f;
        setFov(fov);
        pitchOffset = 0.0f;
    }

    // 3. exp 插值
    if (spec.expCount > 0) {
        float e = 1.0f;
        if (t <= spec.exp[0][0]) e = spec.exp[0][1];
        else if (t >= spec.exp[spec.expCount - 1][0]) e = spec.exp[spec.expCount - 1][1];
        else {
            for (int c = 0; c < spec.expCount - 1; ++c) {
                float t0 = spec.exp[c][0], t1 = spec.exp[c + 1][0];
                if (t >= t0 && t <= t1) {
                    float u = (t1 - t0) > 0.0001f ? (t - t0) / (t1 - t0) : 1.0f;
                    e = lerpf(spec.exp[c][1], spec.exp[c + 1][1], u);
                    break;
                }
            }
        }
        introExpMul = std::max(0.0f, e);
    }
    applyExposure();

    // 4. motion（{t, carZ, carX, rotDeg}）
    if (spec.motionCount > 0) {
        float mz = 0, mx = 0, mr = 0;
        if (t <= spec.motion[0][0]) { mz = spec.motion[0][1]; mx = spec.motion[0][2]; mr = spec.motion[0][3]; }
        else if (t >= spec.motion[spec.motionCount - 1][0]) {
            int l = spec.motionCount - 1;
            mz = spec.motion[l][1]; mx = spec.motion[l][2]; mr = spec.motion[l][3];
        } else {
            for (int c = 0; c < spec.motionCount - 1; ++c) {
                float t0 = spec.motion[c][0], t1 = spec.motion[c + 1][0];
                if (t >= t0 && t <= t1) {
                    float u = (t1 - t0) > 0.0001f ? smooth01((t - t0) / (t1 - t0)) : 1.0f;
                    mz = lerpf(spec.motion[c][1], spec.motion[c + 1][1], u);
                    mx = lerpf(spec.motion[c][2], spec.motion[c + 1][2], u);
                    mr = lerpf(spec.motion[c][3], spec.motion[c + 1][3], u);
                    break;
                }
            }
        }
        float dz = mz - prevMotionZ;
        carMotionZ = mz; carMotionX = mx; carMotionRotDeg = mr;
        prevMotionX = mx; prevMotionZ = mz;
        // 车轮按行驶纵向位移滚动（半径约 0.35m），前轮随转向角偏转
        wheelRollAng -= dz / 0.32830614f;
        wheelSteerAng = deg2rad(clampf(mr, -40.0f, 40.0f)) * 0.75f;
        applyWheels();
        refreshCarTransform();
    }

    if (t >= dur) {
        introActive = false;
        introExpMul = 1.0f;
        carMotionX = carMotionZ = carMotionRotDeg = 0.0f;
        refreshCarTransform();
        setLampMode("drl", nowSec);
        applyExposure();
    }
}

// 轻量 JSON 解析（针对 setState 的车控 JSON 键值，支持 string / number / bool / 简单数组）
static std::unordered_map<std::string, std::string> parseFlatJson(const std::string& json) {
    std::unordered_map<std::string, std::string> out;
    size_t i = 0, n = json.size();
    auto skipWs = [&]() { while (i < n && (json[i] == ' ' || json[i] == '\n' || json[i] == '\t' || json[i] == '\r')) ++i; };
    while (i < n) {
        skipWs();
        if (i >= n || json[i] != '"') { ++i; continue; }
        ++i;
        std::string key;
        while (i < n && json[i] != '"') { if (json[i] == '\\' && i + 1 < n) ++i; key.push_back(json[i]); ++i; }
        if (i < n) ++i;
        skipWs();
        if (i >= n || json[i] != ':') continue;
        ++i; skipWs();
        std::string val;
        if (i < n && json[i] == '"') {
            ++i;
            while (i < n && json[i] != '"') { if (json[i] == '\\' && i + 1 < n) ++i; val.push_back(json[i]); ++i; }
            if (i < n) ++i;
        } else if (i < n && json[i] == '[') {
            size_t start = i;
            int depth = 0;
            while (i < n) {
                if (json[i] == '[') ++depth;
                else if (json[i] == ']') { --depth; if (depth == 0) { ++i; break; } }
                ++i;
            }
            val = json.substr(start, i - start);
        } else {
            while (i < n && json[i] != ',' && json[i] != '}' && json[i] != ' ' && json[i] != '\n') { val.push_back(json[i]); ++i; }
        }
        out[key] = val;
    }
    return out;
}

void RStar3dState::applyExternalState(const std::string& json) {
    auto kv = parseFlatJson(json);
    double nowSec = CACurrentMediaTime();
    auto itPaint = kv.find("paint");
    if (itPaint != kv.end() && !itPaint->second.empty()) {
        bool matte = (kv.count("matte") && (kv["matte"] == "true" || kv["matte"] == "1"));
        setPaint(itPaint->second, matte);
    }
    auto itMatte = kv.find("matte");
    if (itMatte != kv.end() && itPaint == kv.end()) setPaint(curPaintHex, itMatte->second == "true" || itMatte->second == "1");
    auto itTrim = kv.find("trim");
    if (itTrim != kv.end()) setInterior(interiorIndexForString(itTrim->second));
    auto itSun = kv.find("sunroof");
    if (itSun != kv.end()) applyBody("Roof_Sunroof", itSun->second == "true" || itSun->second == "1");
    auto itTrunk = kv.find("trunk");
    if (itTrunk != kv.end()) applyBody("Trunk_Body", itTrunk->second == "true" || itTrunk->second == "1");
    auto itDoor = kv.find("door");
    if (itDoor != kv.end() && (itDoor->second == "true" || itDoor->second == "false" || itDoor->second == "1" || itDoor->second == "0")) {
        applyBody("door", itDoor->second == "true" || itDoor->second == "1");
    }
    auto itDoors = kv.find("doors");
    if (itDoors != kv.end()) {
        const std::string& ds = itDoors->second;
        const char* tags[4] = {"LF", "RF", "LB", "RB"};
        for (int i = 0; i < 4; ++i) {
            if (ds.find(tags[i]) != std::string::npos) applyBody(tags[i], true);
        }
    }
    auto itLamp = kv.find("lampMode");
    if (itLamp != kv.end() && !itLamp->second.empty()) setLampMode(itLamp->second, nowSec);
    (void)nowSec;
}

void RStar3dState::applyWheels() {
    if (!engine) return;
    TransformManager& tm = engine->getTransformManager();
    mat4f rx = matRotX(wheelRollAng);
    const char* ks[4] = {"LF", "RF", "LB", "RB"};
    for (int i = 0; i < 4; ++i) {
        std::string key(ks[i]);
        auto rit = wheelRollTis.find(key);
        if (rit != wheelRollTis.end() && rit->second) tm.setTransform(rit->second, rx);
        if (endsWith(key, "F")) {
            auto kit = wheelKnuckleTis.find(key);
            auto krest = wheelKnuckleRest.find(key);
            if (kit != wheelKnuckleTis.end() && kit->second && krest != wheelKnuckleRest.end()) {
                const mat4f& r = krest->second;
                mat4f m = matMul(matT(r[3][0], r[3][1], r[3][2]), matRotY(wheelSteerAng));
                tm.setTransform(kit->second, m);
            }
        }
    }
}

void RStar3dState::updateTyreGlowNow() {
    float pulse = 0.65f + 0.35f * sinf((float)simClock * 4.5f);
    for (int i = 0; i < 4; ++i) {
        for (MaterialInstance* mi : tyreMIs[i]) {
            if (tyreWarn[i]) {
                setI(mi, "emissiveIndex", -1);
                setF3(mi, "emissiveFactor", 1.0f, 0.16f, 0.03f);
                setF(mi, "emissiveStrength", 1.6f * pulse);
            } else {
                setI(mi, "emissiveIndex", -1);
                setF3(mi, "emissiveFactor", 0.0f, 0.0f, 0.0f);
                setF(mi, "emissiveStrength", 0.0f);
            }
        }
    }
}

bool RStar3dState::setup(CAMetalLayer* layer) {
    if (engineReady) return true;
    if (!layer) return false;
    metalLayer = layer;
    layer.opaque = NO;
    layer.backgroundColor = UIColor.clearColor.CGColor;
    layer.presentsWithTransaction = NO;
    if (@available(iOS 13.0, *)) {
        layer.colorspace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    }

    rstarTracePoint("SETUP:before Engine::create");
    Engine* eng = Engine::create(Engine::Backend::METAL);
    if (!eng) { rstarTracePoint("SETUP:Engine::create failed"); return false; }
    rstarTracePoint("SETUP:Engine created");
    engine = eng;
    renderer = engine->createRenderer();
    scene = engine->createScene();
    camera = engine->createCamera(utils::EntityManager::get().create());
    view = engine->createView();
    rstarTracePoint("SETUP:before createSwapChain");

    swapChain = engine->createSwapChain((__bridge void*)layer, filament::SwapChain::CONFIG_TRANSPARENT);
    rstarTracePoint("SETUP:after createSwapChain");
    if (!renderer || !scene || !camera || !view || !swapChain) return false;

    filament::Renderer::ClearOptions clearOpts;
    clearOpts.clearColor = math::double4(0.0, 0.0, 0.0, 0.0);
    clearOpts.clear = true;
    renderer->setClearOptions(clearOpts);

    view->setScene(scene);
    view->setCamera(camera);
    view->setBlendMode(filament::BlendMode::TRANSLUCENT);
    view->setSampleCount(4);
    view->setAntiAliasing(View::AntiAliasing::FXAA);
    view->setPostProcessingEnabled(true);
    view->setShadowingEnabled(false);

    filament::BloomOptions bloom;
    bloom.enabled = true;
    bloom.strength = 0.12f;
    bloom.levels = 5;
    bloom.threshold = true;
    view->setBloomOptions(bloom);

    colorGrading = filament::ColorGrading::Builder()
        .contrast(1.03f)
        .saturation(1.04f)
        .build(*engine);
    if (colorGrading) view->setColorGrading(colorGrading);

    // 采样器初始化
    sampLinear = TextureSampler(TextureSampler::MinFilter::LINEAR, TextureSampler::MagFilter::LINEAR, TextureSampler::WrapMode::CLAMP_TO_EDGE);
    sampMip = TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR, TextureSampler::MagFilter::LINEAR, TextureSampler::WrapMode::CLAMP_TO_EDGE);
    sampFlake = TextureSampler(TextureSampler::MinFilter::LINEAR_MIPMAP_LINEAR, TextureSampler::MagFilter::LINEAR, TextureSampler::WrapMode::REPEAT);

    rstarTracePoint("SETUP:before load lamp textures");
    texIntBase = loadTexturePNG("r3d_hl_int_base.png", true, false);
    texIntDrl = loadTexturePNG("r3d_hl_int_drl.png", true, false);
    texIntLow = loadTexturePNG("r3d_hl_int_low.png", true, false);
    texChromeBase = loadTexturePNG("r3d_hl_chrome_base.png", true, true);
    texChromeEmis = loadTexturePNG("r3d_hl_chrome_emis.png", true, true);
    texFlakeNormal = loadTexturePNG("r3d_flake_normal.png", false, true);
    rstarTracePoint("SETUP:lamp textures done");

    loadLampTiming();
    rstarTracePoint("SETUP:lamp timing done");
    setupIBL();
    rstarTracePoint("SETUP:IBL done");
    setupSceneLights();
    rstarTracePoint("SETUP:lights done");

    setPaint(curPaintHex, false);
    setInterior(0);
    applyScene("studio");
    applyViewPreset("three", true, CACurrentMediaTime());
    updateCameraPose();
    rstarTracePoint("SETUP:before loadModel");

    bool okModel = loadModel();
    rstarTracePoint("SETUP:after loadModel");
    setPaint(curPaintHex, false);
    rstarTracePoint("SETUP:setPaint 2nd done");
    setInterior(curInteriorIdx);
    setLampMode("drl", CACurrentMediaTime());
    rstarTracePoint("SETUP:all done");

    engineReady = true;
    return okModel || engineReady;
}

void RStar3dState::renderAtNow(double nowSec) {
    if (!engineReady || !renderer || !view || !swapChain) return;
    if (lastFrameSec <= 0.0) lastFrameSec = nowSec;
    float dt = (float)std::min(0.1, std::max(0.0, nowSec - lastFrameSec));
    lastFrameSec = nowSec;
    simClock += dt;

    if (!pausedFlag) {
        if (introActive) updateIntro(nowSec);

        if (camAnimActive && !introActive) {
            float u = clamp01((float)(nowSec - camAnimStartSec) / camAnimDur);
            float e = smooth01(u);
            yaw = lerpf(fromYaw, toYaw, e);
            pitch = lerpf(fromPitch, toPitch, e);
            dist = lerpf(fromDist, toDist, e);
            target[1] = lerpf(fromTargetY, toTargetY, e);
            target[0] = lerpf(fromTargetX, toTargetX, e);
            target[2] = lerpf(fromTargetZ, toTargetZ, e);
            setFov(lerpf(fromFov, toFov, e));
            if (u >= 1.0f) camAnimActive = false;
        }

        updateBodyRig(dt);
        if (!introActive && (fabsf(wheelSteerAng) > 0.0004f || wheelSteerAng != 0.0f)) {
            float stepBack = dt * 5.5f * wheelSteerAng;
            wheelSteerAng -= stepBack;
            if (fabsf(wheelSteerAng) < 0.0005f) wheelSteerAng = 0.0f;
            applyWheels();
        }
        stepLamps(nowSec);
        updateTyreGlowNow();
        updateCtrlTyreWaveAnim();
        updateCabinLightLevel();
        // t79：推进 nightShadow 行驶路面与车轮滚动（roadRollDelta 已含 dt * ROAD_SPEED / WHEEL_R 方向）
        float roadRollDelta = 0.0f;
        rstar3d::stages::updatePerFrame(stageCtx, stageReg, currentScene, ctrlMode, introActive, dt, roadRollDelta);
        if (fabsf(roadRollDelta) > 1e-7f) {
            wheelRollAng = fmodf(wheelRollAng + roadRollDelta, 6.283185307179586f);
            applyWheels();
        }
        updateCameraPose();

        // 始终同步 surface viewport 与相机纵横比（若尺寸变化）
        CAMetalLayer* layer = metalLayer;
        if (layer) {
            CGSize ds = layer.drawableSize;
            if (ds.width > 1.0 && ds.height > 1.0) {
                static CGSize lastDs = CGSizeZero;
                if (lastDs.width != ds.width || lastDs.height != ds.height) {
                    lastDs = ds;
                    view->setViewport(filament::Viewport(0, 0, (uint32_t)ds.width, (uint32_t)ds.height));
                    setFov(camFov);
                }
            }
        }

        static int sRenderTraceCount = 0;
        bool doTrace = (sRenderTraceCount < 3) && rstarTraceEnabled();
        if (doTrace) rstarTracePoint("RENDER:before beginFrame");
        if (renderer->beginFrame(swapChain)) {
            if (doTrace) rstarTracePoint("RENDER:before render");
            renderer->render(view);
            if (doTrace) rstarTracePoint("RENDER:before endFrame");
            renderer->endFrame();
            if (doTrace) rstarTracePoint("RENDER:after endFrame");
            if (doTrace) sRenderTraceCount++;
        } else if (doTrace) {
            rstarTracePoint("RENDER:beginFrame returned false");
            sRenderTraceCount++;
        }
    }
}

// 在 ObjC 包装类扩展中声明：- (void)onSnapshotCaptured:(UIImage *)img finishedReadbackForState:(void *)statePtr;

void RStar3dState::requestSnapshot(double nowSec) {
    rstarTracePoint("SNAP:enter");
    if (!engineReady || !engine || !renderer || !view || readbackInFlight) return;
    if (nowSec - lastReadbackReqSec < 0.15) return;
    CAMetalLayer* layer = metalLayer;
    if (!layer) return;

    uint32_t w = (uint32_t)std::max(1.0, (double)layer.drawableSize.width);
    uint32_t h = (uint32_t)std::max(1.0, (double)layer.drawableSize.height);
    if (w < 2 || h < 2) return;
    float scale = 1.0f;
    if (w > 1280 || h > 1280) scale = 1280.0f / (float)std::max(w, h);
    w = (uint32_t)std::max(2.0, floor((double)w * scale));
    h = (uint32_t)std::max(2.0, floor((double)h * scale));

    if (!offRT || offW != w || offH != h) {
        rstarTracePoint("SNAP:create offRT");
        if (offRT) { engine->destroy(offRT); offRT = nullptr; }
        if (offTex) { engine->destroy(offTex); offTex = nullptr; }
        // usage 必须同时含 BLIT_SRC 与 BLIT_DST（满足 MetalDriver blit/resolve 对 dst 的硬 Precondition）
        offTex = Texture::Builder()
            .width(w).height(h).levels(1)
            .sampler(Texture::Sampler::SAMPLER_2D)
            .format(Texture::InternalFormat::RGBA8)
            .usage(Texture::Usage(backend::TextureUsage::COLOR_ATTACHMENT | backend::TextureUsage::BLIT_SRC | backend::TextureUsage::BLIT_DST))
            .build(*engine);
        if (!offTex) { rstarTracePoint("SNAP:offTex build failed"); return; }
        offRT = RenderTarget::Builder()
            .texture(RenderTarget::AttachmentPoint::COLOR0, offTex)
            .build(*engine);
        if (!offRT) { rstarTracePoint("SNAP:offRT build failed"); return; }
        offW = w; offH = h;
        rstarTracePoint("SNAP:offRT created");
    }

    const size_t bytes = (size_t)w * (size_t)h * 4;
    void* pixels = malloc(bytes);
    if (!pixels) return;

    // ctx 仅保存弱引用 owner（由 ARC 管理生命周期），绝不在驱动回调线程解引用裸 C++ State 指针
    struct SnapshotCtx {
        __weak id owner;
    };
    SnapshotCtx* ctx = new SnapshotCtx();
    ctx->owner = snapshotOwnerRef;

    lastReadbackReqSec = nowSec;
    readbackInFlight = true;

    RenderTarget* prevRT = view->getRenderTarget();
    filament::Viewport prevVp = view->getViewport();
    uint8_t prevSamples = view->getSampleCount();
    bool prevPP = view->isPostProcessingEnabled();

    // 离屏回读期间关闭后处理与 MSAA，避免在单 COLOR0（无 DEPTH 附件）离屏 RT 上触发内部 resolve/后处理链异常
    view->setSampleCount(1);
    view->setPostProcessingEnabled(false);
    updateCameraPose();
    view->setRenderTarget(offRT);
    view->setViewport(filament::Viewport(0, 0, w, h));
    rstarTracePoint("SNAP:before beginFrame");

    backend::PixelBufferDescriptor pbd(
        pixels, bytes,
        backend::PixelDataFormat::RGBA, backend::PixelDataType::UBYTE,
        +[](void* buf, size_t sz, void* user) {
            // 此释放回调由 Filament/Metal 在完成帧后调用；pixels 内存所有权仅在此处释放一次（或移交 NSData）
            SnapshotCtx* c = static_cast<SnapshotCtx*>(user);
            id strongOwner = nil;
            if (c) {
                strongOwner = c->owner; // 强引用持有至主线程 block 执行结束
                c->owner = nil;
                delete c;
            }
            NSData* data = nil;
            if (buf && sz > 0) {
                data = [[NSData alloc] initWithBytesNoCopy:buf length:sz freeWhenDone:YES];
            } else if (buf) {
                free(buf);
            }
            id ownerToCall = strongOwner;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ownerToCall) {
                    [ownerToCall rstar_completeSnapshotData:data];
                }
            });
        }, ctx);

    bool started = renderer->beginFrame(swapChain);
    if (started) {
        rstarTracePoint("SNAP:before render");
        renderer->render(view);
        rstarTracePoint("SNAP:before readPixels");
        renderer->readPixels(offRT, 0, 0, w, h, std::move(pbd));
        rstarTracePoint("SNAP:before endFrame");
        renderer->endFrame();
        rstarTracePoint("SNAP:after endFrame");
        // 注意：started==true 时 pbd 已 move 给引擎，绝不可再手动 free(pixels)！
    } else {
        // started==false 时 pbd 未 move，离开作用域析构时会自动通过回调释放 pixels 并复位 readbackInFlight，此处绝不可手动 free！
        rstarTracePoint("SNAP:beginFrame false");
    }

    // 恢复屏幕渲染参数（无论 beginFrame 是否成功都必须恢复）
    view->setRenderTarget(prevRT);
    view->setViewport(prevVp);
    view->setSampleCount(prevSamples);
    view->setPostProcessingEnabled(prevPP);
}

} // namespace

#pragma mark - RStarMetalView (透明 CAMetalLayer 宿主)

@interface RStarMetalView : UIView
@end

@implementation RStarMetalView
+ (Class)layerClass {
    return [CAMetalLayer class];
}
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = YES;
        self.userInteractionEnabled = NO;
        CAMetalLayer* l = (CAMetalLayer*)self.layer;
        l.opaque = NO;
        l.backgroundColor = UIColor.clearColor.CGColor;
        l.framebufferOnly = NO;
        l.pixelFormat = MTLPixelFormatBGRA8Unorm;
        l.drawableSize = self.bounds.size;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CAMetalLayer* l = (CAMetalLayer*)self.layer;
    CGFloat scale = self.window.screen.nativeScale ?: UIScreen.mainScreen.nativeScale;
    if (scale <= 0) scale = 2.0;
    l.contentsScale = scale;
    l.drawableSize = CGSizeMake(self.bounds.size.width * scale, self.bounds.size.height * scale);
}
@end

#pragma mark - RStarCar3dCore ObjC 包装



@implementation RStarCar3dCore {
    RStarMetalView* _metalView;
    std::unique_ptr<RStar3dState> _state;
}

- (UIView*)metalView { return _metalView; }

- (instancetype)init {
    self = [super init];
    if (self) {
        _metalView = [[RStarMetalView alloc] initWithFrame:CGRectMake(0, 0, 320, 320)];
        _metalView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _state = std::make_unique<RStar3dState>();
        _state->snapshotOwnerRef = self;
        _state->setup((CAMetalLayer*)_metalView.layer);
    }
    return self;
}

- (void)dealloc {
    // Filament 引擎与资源由 Car3dBridge.shared 单例在 App 生命周期内常驻持有；
    // 析构时不逐个销毁内部句柄，避免驱动层析构顺序触发断言，交由系统进程回收。
    _state.reset();
}

- (void)rstar_handleSnapshotImage:(UIImage*)img {
    if (_state && img) {
        _state->lastSnapshotImage = img;
    }
}

- (void)rstar_completeSnapshotData:(NSData*)data {
    // 始终在主线程执行，安全复位标志并生成缓存 UIImage
    if (!self || !_state) return;
    _state->readbackInFlight = false;
    if (!data || data.length == 0) return;
    uint32_t w = 0, h = 0;
    if (_state->offW > 0 && _state->offH > 0) {
        w = _state->offW; h = _state->offH;
    }
    if (w == 0 || h == 0 || data.length != (NSUInteger)w * h * 4) return;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGImageRef cg = provider ? CGImageCreate(w, h, 8, 32, (size_t)w * 4, cs,
        (CGBitmapInfo)(kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast), provider, nullptr, false, kCGRenderingIntentDefault) : nullptr;
    UIImage* img = nil;
    if (cg) {
        img = [UIImage imageWithCGImage:cg scale:1.0 orientation:UIImageOrientationUp];
        CGImageRelease(cg);
    }
    if (provider) CGDataProviderRelease(provider);
    if (cs) CGColorSpaceRelease(cs);
    if (img) _state->lastSnapshotImage = img;
}

- (void)renderFrame {
    if (!_state) return;
    _state->renderAtNow(CACurrentMediaTime());
    // 自动低频刷新离屏 3D 帧缓存（用于弹窗磨砂即时合成），避免每次临时同步阻塞
    double now = CACurrentMediaTime();
    static double sLastAutoSnap = 0.0;
    if (now - sLastAutoSnap > 0.35 && !_state->readbackInFlight) {
        sLastAutoSnap = now;
        _state->requestSnapshot(now);
    }
}

- (void)requestSnapshotRefresh {
    if (_state) _state->requestSnapshot(CACurrentMediaTime());
}

- (UIImage*)snapshotImage {
    if (!_state || !_state->lastSnapshotImage) return nil;
    return _state->lastSnapshotImage;
}

- (BOOL)modelReady { return _state && _state->modelLoaded; }
- (BOOL)introRunning { return _state && _state->introActive; }
- (BOOL)paused { return _state && _state->pausedFlag; }
- (BOOL)acOn { return _state && _state->acFlowOn; }
- (float)acTemp { return _state ? _state->acTemp : 24.0f; }
- (NSString*)ctrlModeKey { return _state ? [NSString stringWithUTF8String:_state->ctrlMode.c_str()] : @"home"; }

- (NSString*)getOrbitAngles {
    if (!_state) return @"0,0";
    int yi = (((int)llroundf(_state->yaw)) % 360 + 360) % 360;
    float p = clampf(_state->pitch + _state->pitchOffset, -8.0f, 54.0f);
    int pi = (int)llroundf(p);
    return [NSString stringWithFormat:@"%d,%d", yi, pi];
}

- (void)orbitStart {
    if (_state) { _state->camAnimActive = false; _state->introActive = false; }
}
- (void)orbitEnd {}
- (void)orbitDragDx:(double)dx dy:(double)dy {
    if (!_state) return;
    // 若首页 H5 正在纵向滚屏且未授权拖拽，抑制纵向俯仰抖动，保留横向 360° 环视
    double useDy = dy;
    if (!_state->homeDragAllowed && fabs(dy) > fabs(dx)) useDy = dy * 0.15;
    _state->yaw += (float)dx * 0.35f;
    _state->pitch = clampf(_state->pitch + (float)useDy * 0.28f, -8.0f, 72.0f);
}
- (void)pinchZoomScale:(double)s {
    if (!_state) return;
    if (s > 0.3 && s < 3.0) {
        _state->dist = clampf(_state->dist / (float)s, 4.5f, 26.0f);
    } else {
        _state->dist = clampf(_state->dist + (float)s * 0.01f, 4.5f, 26.0f);
    }
}
- (void)playActKey:(NSString*)key {
    if (_state && key) _state->applyAct(std::string(key.UTF8String ?: ""), CACurrentMediaTime());
}
- (void)playIntroKey:(NSString*)key {
    if (_state && key) _state->playIntro(std::string(key.UTF8String ?: ""), CACurrentMediaTime());
}
- (void)setAcOn:(BOOL)on temp:(double)temp {
    if (!_state) return;
    _state->acFlowOn = on;
    _state->acTemp = (float)temp;
}
- (void)setBodyKey:(NSString*)key on:(BOOL)on {
    if (_state && key) _state->applyBody(std::string(key.UTF8String ?: ""), on);
}
- (void)setCtrlModeKey:(NSString*)mode {
    if (_state) _state->setCtrlMode(mode ? std::string(mode.UTF8String ?: "") : std::string("home"), CACurrentMediaTime());
}
- (void)setPaintHex:(NSString*)hex matte:(BOOL)matte {
    if (_state && hex) _state->setPaint(std::string(hex.UTF8String ?: ""), matte);
}
- (void)setPitchOffset:(double)pitchOffset {
    if (_state) _state->pitchOffset = clampf((float)pitchOffset, -20.0f, 45.0f);
}
- (void)setSceneKey:(NSString*)key {
    if (!_state || !key) return;
    std::string k = key.UTF8String ?: "";
    if (k == "home") { _state->setCtrlMode("home", CACurrentMediaTime()); return; }
    // Java applySceneKey：仅在首页模式下应用场景，不劫持 setCtrlMode，也不污染首页舞台记忆
    if (_state->ctrlMode == "home" && k != "ctrlBody" && k != "ctrlCabin") {
        _state->applyScene(k);
    }
}
- (void)setStateJson:(NSString*)json {
    if (_state && json) _state->applyExternalState(std::string(json.UTF8String ?: ""));
}
- (void)setTrimKey:(NSString*)trim {
    if (_state && trim) _state->setInterior(_state->interiorIndexForString(std::string(trim.UTF8String ?: "")));
}
- (void)setTyreGlowA:(BOOL)a b:(BOOL)b c:(BOOL)c d:(BOOL)d sim:(BOOL)sim {
    if (!_state) return;
    _state->tyreWarn[0] = a; _state->tyreWarn[1] = b; _state->tyreWarn[2] = c; _state->tyreWarn[3] = d;
    _state->tyreSimMode = sim;
    _state->updateTyreGlowNow();
    _state->updateCtrlTyreWaveAnim();
}
- (void)setViewKey:(NSString*)key instant:(BOOL)instant {
    if (!_state || !key) return;
    std::string k = key.UTF8String ?: "";
    // Java applyView：只在首页模式应用视角预设（"cabin"/"top" 是视角预设 key，不再劫持成切座舱模式）
    if (_state->ctrlMode == "home") {
        _state->applyViewPreset(k, instant, CACurrentMediaTime());
    }
}
- (void)setYaw:(double)deg instant:(BOOL)instant {
    if (!_state) return;
    std::string k = "yaw:" + std::to_string((int)llround(deg));
    _state->applyViewPreset(k, instant, CACurrentMediaTime());
}
- (void)toggleAllBody {
    if (_state) _state->toggleAllBody();
}
- (void)homeScrollOk:(BOOL)ok y:(double)y mx:(double)mx {
    if (!_state) return;
    // 对应 Android HomeScrollProxy.onJsInfo：记录首页滚动授权与位移，用于拖拽时区分横向旋转与纵向滚屏
    _state->homeDragAllowed = ok;
    _state->homeScrollY = (float)y;
    _state->homeScrollMx = (float)mx;
}
- (void)setPausedFlag:(BOOL)paused {
    if (!_state) return;
    // t68 防半路冻死保护：原生 intro 出场/离场走秀（含 rightturn 3.55s / rightout）期间拒绝空闲休眠暂停
    if (paused && _state->introActive) return;
    // t79：夜·暗影（TeslaStage）在首页/车控页可见时保持动态路面与车轮滚动，拒绝进入空闲休眠
    if (paused && _state->currentScene == "nightShadow" && _state->ctrlMode == "home") return;
    _state->pausedFlag = paused;
}
- (void)setThemeLightFlag:(BOOL)light {
    if (_state) _state->themeLight = light;
}

@end
