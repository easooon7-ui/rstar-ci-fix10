// FilamentBridge.h - R星车控 iOS Filament Metal 3D 核心桥接头文件（路线 B）
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// R星车控 iOS Filament 1.74 3D 引擎核心封装（纯 ObjC 头文件，Swift 可直接调用）。
/// 渲染表面为透明 `CAMetalLayer`，位于 `metalStageView` 内（层级低于原生 `ModalBlurOverlay`）。
@interface RStarCar3dCore : NSObject

@property (nonatomic, readonly) UIView *metalView;
@property (nonatomic, readonly) BOOL modelReady;
@property (nonatomic, readonly) BOOL introRunning;
@property (nonatomic, readonly) BOOL paused;
@property (nonatomic, readonly) BOOL acOn;
@property (nonatomic, readonly) float acTemp;
@property (nonatomic, readonly, copy) NSString *ctrlModeKey;

- (instancetype)init;

/// 驱动一帧渲染（主线程 CADisplayLink 调用）
- (void)renderFrame;

/// 触发离屏 RenderTarget 回读，异步更新 threeDFrameProvider 可用的真实 3D 帧缓存
- (void)requestSnapshotRefresh;

/// 获取最近一次成功回读的 3D 车模渲染帧（供弹窗磨砂二次合成）
- (nullable UIImage *)snapshotImage;

- (NSString *)getOrbitAngles;

- (void)orbitStart;
- (void)orbitEnd;
- (void)orbitDragDx:(double)dx dy:(double)dy;
- (void)pinchZoomScale:(double)s;

- (void)playActKey:(NSString *)key;
- (void)playIntroKey:(NSString *)key;
- (void)setAcOn:(BOOL)on temp:(double)temp;
- (void)setBodyKey:(NSString *)key on:(BOOL)on;
- (void)setCtrlModeKey:(NSString *)mode;
- (void)setPaintHex:(NSString *)hex matte:(BOOL)matte;
- (void)setPitchOffset:(double)pitchOffset;
- (void)setSceneKey:(NSString *)key;
- (void)setStateJson:(NSString *)json;
- (void)setTrimKey:(NSString *)trim;
- (void)setTyreGlowA:(BOOL)a b:(BOOL)b c:(BOOL)c d:(BOOL)d sim:(BOOL)sim;
- (void)setViewKey:(NSString *)key instant:(BOOL)instant;
- (void)setYaw:(double)deg instant:(BOOL)instant;
- (void)toggleAllBody;
- (void)homeScrollOk:(BOOL)ok y:(double)y mx:(double)mx;

- (void)setPausedFlag:(BOOL)paused;
- (void)setThemeLightFlag:(BOOL)light;

@end

NS_ASSUME_NONNULL_END
