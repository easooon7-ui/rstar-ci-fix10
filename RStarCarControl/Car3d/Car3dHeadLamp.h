#ifndef RSTAR_CAR3D_HEAD_LAMP_H
#define RSTAR_CAR3D_HEAD_LAMP_H

#include <filament/MaterialInstance.h>
#include <filament/Texture.h>
#include <filament/TextureSampler.h>

namespace rstar3d {
namespace headlamp {

// 1:1 移植 Android Car3dHeadLamp.applyFront：前大灯三段日行灯/双透镜白框/侧耳暗枪灰动态材质参数
// 返回 true 表示该材质实例已由本模块接管并设置 emissiveStrength
bool applyFront(filament::MaterialInstance* mi, const char* miName, const char* lampMode, float gain,
                filament::Texture* chromeBase, filament::Texture* chromeEmis,
                filament::Texture* intBase, filament::Texture* intDrl, filament::Texture* intLow,
                filament::TextureSampler clampSampler, filament::TextureSampler mipSampler);

// 流水转向灯切片（TurnSlice_L1..R6）琥珀色动态自发光与分段流光公式
void applyTurnSlice(filament::MaterialInstance* mi, bool off, float powv, float sweepS,
                    float baseGain, float trim, float albTrim);

// 刹车灯高亮红动态材质（STOP 组）
void applyStopLamp(filament::MaterialInstance* mi, bool on, float gain);

} // namespace headlamp
} // namespace rstar3d

#endif
