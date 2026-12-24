#include "Car3dHeadLamp.h"

#import <UIKit/UIKit.h>
#import <TargetConditionals.h>

#include <filament/Material.h>
#include <math/mat3.h>
#include <math/vec3.h>
#include <math/vec4.h>

#include <cmath>
#include <cstring>
#include <string>
#include <unordered_map>
#include <vector>

using namespace filament;

namespace rstar3d {
namespace headlamp {

namespace {

inline bool hasParam(MaterialInstance* mi, const char* p) {
    return mi && mi->getMaterial() && mi->getMaterial()->hasParameter(p);
}

inline void setF(MaterialInstance* mi, const char* p, float v) {
    if (hasParam(mi, p)) mi->setParameter(p, v);
}

inline void setI(MaterialInstance* mi, const char* p, int32_t v) {
    if (hasParam(mi, p)) mi->setParameter(p, v);
}

inline void setColor(MaterialInstance* mi, const char* p, float r, float g, float b, float a) {
    if (!hasParam(mi, p)) return;
    const Material* mat = mi->getMaterial();
    static std::unordered_map<std::string, int> sCache;
    std::string key = std::to_string(reinterpret_cast<uintptr_t>(mat)) + "|" + p;
    int comps = 4;
    auto it = sCache.find(key);
    if (it != sCache.end()) {
        comps = it->second;
    } else {
        size_t cnt = mat->getParameterCount();
        std::vector<Material::ParameterInfo> infos(cnt);
        size_t got = mat->getParameters(infos.data(), cnt);
        for (size_t i = 0; i < got; ++i) {
            if (infos[i].name && !infos[i].isSampler && strcmp(infos[i].name, p) == 0) {
                using PT = decltype(infos[i].type);
                if (infos[i].type == PT::FLOAT3) comps = 3;
                else if (infos[i].type == PT::FLOAT4) comps = 4;
                break;
            }
        }
        sCache[key] = comps;
    }
    if (comps == 3) mi->setParameter(p, math::float3(r, g, b));
    else mi->setParameter(p, math::float4(r, g, b, a));
}

inline void setF3(MaterialInstance* mi, const char* p, float r, float g, float b) { setColor(mi, p, r, g, b, 1.0f); }
inline void setF4(MaterialInstance* mi, const char* p, float r, float g, float b, float a) { setColor(mi, p, r, g, b, a); }

inline void setTex(MaterialInstance* mi, const char* p, Texture* t, TextureSampler s) {
    if (mi && t && hasParam(mi, p)) mi->setParameter(p, t, s);
}

} // anonymous namespace

bool applyFront(MaterialInstance* mi, const char* miName, const char* lampMode, float gain,
                Texture* chromeBase, Texture* chromeEmis,
                Texture* intBase, Texture* intDrl, Texture* intLow,
                TextureSampler clampSampler, TextureSampler mipSampler) {
    if (!mi || !miName || !lampMode) return false;
    std::string mn(miName);
    std::string lm(lampMode);
    bool off = (lm == "off");
    bool lowLike = (lm == "low" || lm == "unlock" || lm == "welcome" || lm == "leftlow");

    if (mn == "MI_HeadLampGlass") {
        setF(mi, "emissiveStrength", 0.0f);
        return true;
    }
    if (mn == "MI_HeadLampChrome") {
        // 三段日行灯外弧饰条与透镜 U 型白框/下沿细白灯带（1024² 熏黑底 + 灯带自发光遮罩）
        if (chromeBase) {
            setTex(mi, "baseColorMap", chromeBase, mipSampler);
            setI(mi, "baseColorIndex", 0);
        }
        if (chromeEmis) {
            setTex(mi, "emissiveMap", chromeEmis, mipSampler);
            setI(mi, "emissiveIndex", off ? -1 : 0);
        } else {
            setI(mi, "emissiveIndex", -1);
        }
        float bf = off ? 0.50f : 1.0f;
        setF4(mi, "baseColorFactor", bf * 0.95f, bf * 0.98f, bf * 1.02f, 1.0f);
        setF3(mi, "emissiveFactor", 0.86f, 0.94f, 1.0f);
        float es = off ? 0.0f : std::min(3.8f, (lowLike ? gain * 2.55f : gain * 2.60f));
        setF(mi, "emissiveStrength", es);
        return true;
    }
    if (mn == "MI_HeadLampDrl") {
        // Lamp_Int prim#1 双透镜外侧小侧耳：暗枪灰金属件，避免透镜右侧外凸白块
        float bf = off ? 0.08f : 0.14f;
        setI(mi, "baseColorIndex", -1);
        setI(mi, "emissiveIndex", -1);
        setF4(mi, "baseColorFactor", bf * 0.92f, bf * 0.96f, bf * 1.04f, 1.0f);
        setF3(mi, "emissiveFactor", 0.86f, 0.94f, 1.0f);
        setF(mi, "emissiveStrength", off ? 0.0f : std::min(0.28f, gain * 0.18f));
        return true;
    }
    if (mn == "MI_HeadLampInt" || mn.find("Car_Int") != std::string::npos) {
        Texture* emTex = lowLike ? intLow : intDrl;
        setTex(mi, "baseColorMap", intBase, clampSampler);
        setTex(mi, "emissiveMap", emTex, clampSampler);
        setI(mi, "baseColorIndex", intBase ? 0 : -1);
        setI(mi, "emissiveIndex", (off || !emTex) ? -1 : 0);
        setF(mi, "metallicFactor", 0.06f);
        setF(mi, "roughnessFactor", 0.14f);
        float bf = off ? 0.35f : 1.0f;
        setF4(mi, "baseColorFactor", bf * 0.96f, bf * 0.99f, bf * 1.02f, 1.0f);
        setF3(mi, "emissiveFactor", 0.85f, 0.94f, 1.0f);
        float es = off ? 0.0f : std::min(6.4f, (lowLike ? gain * 5.0f : gain * 4.7f));
        setF(mi, "emissiveStrength", es);
        return true;
    }
    return false;
}

void applyTurnSlice(MaterialInstance* mi, bool off, float powv, float sweepS,
                    float baseGain, float trim, float albTrim) {
    if (!mi) return;
    float s = sweepS < 0.0f ? 0.0f : (sweepS > 1.0f ? 1.0f : sweepS);
    bool amber = !off && s > 0.03f;
    float alb = std::min(1.0f, albTrim * powv);
    setI(mi, "baseColorIndex", off ? -1 : 0);
    setF4(mi, "baseColorFactor", alb, alb, alb, 1.0f);
    if (amber) {
        setI(mi, "emissiveIndex", -1);
        setF3(mi, "emissiveFactor", 1.0f, 0.54f, 0.04f);
        setF(mi, "emissiveStrength", 4.6f * s * powv + 0.5f * baseGain * powv);
    } else {
        setI(mi, "emissiveIndex", off ? -1 : 0);
        setF3(mi, "emissiveFactor", powv, powv, powv);
        setF(mi, "emissiveStrength", baseGain * powv * (trim > 0.0f ? 0.94f : 0.0f));
    }
}

void applyStopLamp(MaterialInstance* mi, bool on, float gain) {
    if (!mi) return;
    setF(mi, "emissiveStrength", on ? std::min(2.8f, std::max(2.2f, 0.72f * gain)) : 0.0f);
    if (on) setF4(mi, "baseColorFactor", 0.9f, 0.04f, 0.03f, 1.0f);
    else setF4(mi, "baseColorFactor", 0.035f, 0.008f, 0.008f, 1.0f);
}

} // namespace headlamp
} // namespace rstar3d
