/*
 * R星车控 iOS JS Bridge Shim
 * 通过 WKUserScript(source:injectionTime: .atDocumentStart, forMainFrameOnly: true) 注入主 WebView。
 * 约定（IOS_PORT_SPEC 第 2 章）：
 *  - window.Android 严格 45 个方法（不含 btCar、不含极验 gt4Notify）；
 *  - window.Car3d 包含全部 29 个方法（28 核心 + homeScrollInfo），且全部为普通可写属性与普通 function，
 *    支持前端 index.html 启动时 `window.Car3d = wrapped`（`wrapped[nk] = raw[nk].bind(raw)`）自由覆盖包装；
 *  - window.GlassNav 严格 8 个方法；window.ModalGlass 严格 2 个方法；
 *  - 异步 (:V) 方法走 window.webkit.messageHandlers.<name>.postMessage({m, a})；
 *  - 同步方法采用「原生 __rstarSyncBridge 推送热缓存 + window.prompt('__rstar_sync__:...') 同步读取」双机制，
 *    原生 WKUIDelegate 返回原始值字符串（String 直返不加引号，布尔返回 'true'/'false'）。
 */
(function () {
  var root = (typeof window !== 'undefined' && window) ? window : (typeof globalThis !== 'undefined' ? globalThis : this);

  if (root.__rstarBridgeCache == null || typeof root.__rstarBridgeCache !== 'object') {
    root.__rstarBridgeCache = {};
  }
  var __cache = root.__rstarBridgeCache;

  // 原生状态变化时主动调用该接口刷新 JS 内存热缓存
  root.__rstarSyncBridge = function (name, val) {
    try {
      if (name != null) {
        __cache[String(name)] = (val == null) ? '' : String(val);
      }
    } catch (e) {}
  };

  function __post(bridgeName, method, args) {
    try {
      var handlers = root.webkit && root.webkit.messageHandlers;
      if (handlers && handlers[bridgeName] && typeof handlers[bridgeName].postMessage === 'function') {
        handlers[bridgeName].postMessage({ m: method, a: args || [] });
      }
    } catch (e) {}
  }

  function __convert(rawStr, retType) {
    var s = (rawStr == null) ? '' : String(rawStr);
    if (retType === 'Z') {
      return s === 'true' || s === '1';
    }
    if (retType === 'I') {
      var iv = parseInt(s, 10);
      return isNaN(iv) ? 0 : iv;
    }
    if (retType === 'D' || retType === 'F') {
      var dv = parseFloat(s);
      return isNaN(dv) ? 0 : dv;
    }
    return s;
  }

  function __sync(bridgeName, method, args, retType, cacheFirst) {
    var hasCache = false;
    var cachedVal = '';
    try {
      if (Object.prototype.hasOwnProperty.call(__cache, method) && __cache[method] !== '' && __cache[method] != null) {
        hasCache = true;
        cachedVal = __cache[method];
      }
    } catch (e) {}

    // 纯缓存型（cfg/licStatus/ngStatus/ngInfo/ngVehicles/vehRaw）优先返回非空热缓存，
    // 同时异步向原生发一次刷新请求促使原生主动推缓存；首次缓存未就绪则走下方 prompt 同步兜底。
    if (cacheFirst && hasCache) {
      __post(bridgeName, '__cacheRefresh__', [method]);
      return __convert(cachedVal, retType);
    }

    var promptVal = null;
    var gotPrompt = false;
    try {
      if (typeof root.prompt === 'function') {
        var payload = JSON.stringify({ b: bridgeName, m: method, a: args || [] });
        promptVal = root.prompt('__rstar_sync__:' + payload, '');
        if (promptVal !== null && promptVal !== undefined) {
          gotPrompt = true;
        }
      }
    } catch (e1) {
      gotPrompt = false;
    }

    if (gotPrompt) {
      var pv = String(promptVal);
      // 一次性消费型 widgetCmd 不写入缓存；非空结果写入热缓存供后续兜底
      if (method !== 'widgetCmd' && pv !== '') {
        try { __cache[method] = pv; } catch (e2) {}
      }
      if (cacheFirst && pv === '' && hasCache && method !== 'widgetCmd' && method !== 'myLoc' && method !== 'licStatus' && method !== 'cfg') {
        return __convert(cachedVal, retType);
      }
      return __convert(pv, retType);
    }

    if (hasCache) {
      return __convert(cachedVal, retType);
    }
    return __convert('', retType);
  }

  var AndroidBridge = {
    askPlate: function () {
      __post('android', 'askPlate', Array.prototype.slice.call(arguments));
    },
    bottomGap: function () {
      return __sync('android', 'bottomGap', Array.prototype.slice.call(arguments), 'S', false);
    },
    btAsk: function () {
      __post('android', 'btAsk', Array.prototype.slice.call(arguments));
    },
    btDkProbe: function () {
      __post('android', 'btDkProbe', Array.prototype.slice.call(arguments));
    },
    btFocus: function () {
      __post('android', 'btFocus', Array.prototype.slice.call(arguments));
    },
    btGattDump: function () {
      __post('android', 'btGattDump', Array.prototype.slice.call(arguments));
    },
    btKey: function () {
      return __sync('android', 'btKey', Array.prototype.slice.call(arguments), 'S', false);
    },
    btList: function () {
      return __sync('android', 'btList', Array.prototype.slice.call(arguments), 'S', false);
    },
    btScanning: function () {
      return __sync('android', 'btScanning', Array.prototype.slice.call(arguments), 'S', false);
    },
    btStart: function () {
      __post('android', 'btStart', Array.prototype.slice.call(arguments));
    },
    btStartFor: function () {
      __post('android', 'btStartFor', Array.prototype.slice.call(arguments));
    },
    btState: function () {
      return __sync('android', 'btState', Array.prototype.slice.call(arguments), 'S', false);
    },
    btStop: function () {
      __post('android', 'btStop', Array.prototype.slice.call(arguments));
    },
    btStopFor: function () {
      __post('android', 'btStopFor', Array.prototype.slice.call(arguments));
    },
    cfg: function () {
      return __sync('android', 'cfg', Array.prototype.slice.call(arguments), 'S', true);
    },
    dk: function () {
      return __sync('android', 'dk', Array.prototype.slice.call(arguments), 'S', false);
    },
    dkble: function () {
      return __sync('android', 'dkble', Array.prototype.slice.call(arguments), 'S', false);
    },
    dkblePoll: function () {
      return __sync('android', 'dkblePoll', Array.prototype.slice.call(arguments), 'S', false);
    },
    logoutClear: function () {
      __post('android', 'logoutClear', Array.prototype.slice.call(arguments));
    },
    myLoc: function () {
      return __sync('android', 'myLoc', Array.prototype.slice.call(arguments), 'S', false);
    },
    ngCtrl: function () {
      __post('android', 'ngCtrl', Array.prototype.slice.call(arguments));
    },
    ngInfo: function () {
      return __sync('android', 'ngInfo', Array.prototype.slice.call(arguments), 'S', true);
    },
    ngRefresh: function () {
      __post('android', 'ngRefresh', Array.prototype.slice.call(arguments));
    },
    ngStatus: function () {
      return __sync('android', 'ngStatus', Array.prototype.slice.call(arguments), 'S', true);
    },
    ngTripReq: function () {
      __post('android', 'ngTripReq', Array.prototype.slice.call(arguments));
    },
    ngTrips: function () {
      __post('android', 'ngTrips', Array.prototype.slice.call(arguments));
    },
    ngVehicles: function () {
      return __sync('android', 'ngVehicles', Array.prototype.slice.call(arguments), 'S', true);
    },
    open: function () {
      __post('android', 'open', Array.prototype.slice.call(arguments));
    },
    pickAvatar: function () {
      __post('android', 'pickAvatar', Array.prototype.slice.call(arguments));
    },
    pwLogin: function () {
      __post('android', 'pwLogin', Array.prototype.slice.call(arguments));
    },
    set: function () {
      __post('android', 'set', Array.prototype.slice.call(arguments));
    },
    smsLogin: function () {
      __post('android', 'smsLogin', Array.prototype.slice.call(arguments));
    },
    smsSend: function () {
      __post('android', 'smsSend', Array.prototype.slice.call(arguments));
    },
    startCaptcha: function () {
      __post('android', 'startCaptcha', Array.prototype.slice.call(arguments));
    },
    sysDark: function () {
      return __sync('android', 'sysDark', Array.prototype.slice.call(arguments), 'Z', false);
    },
    top: function () {
      return __sync('android', 'top', Array.prototype.slice.call(arguments), 'S', false);
    },
    vehRaw: function () {
      return __sync('android', 'vehRaw', Array.prototype.slice.call(arguments), 'S', true);
    },
    vib: function () {
      __post('android', 'vib', Array.prototype.slice.call(arguments));
    },
    webGet: function () {
      __post('android', 'webGet', Array.prototype.slice.call(arguments));
    },
    widgetCmd: function () {
      return __sync('android', 'widgetCmd', Array.prototype.slice.call(arguments), 'S', false);
    },
    licStatus: function () {
      return __sync('android', 'licStatus', Array.prototype.slice.call(arguments), 'S', true);
    },
    licActivate: function () {
      __post('android', 'licActivate', Array.prototype.slice.call(arguments));
    },
    licRenew: function () {
      __post('android', 'licRenew', Array.prototype.slice.call(arguments));
    },
    licUnbind: function () {
      __post('android', 'licUnbind', Array.prototype.slice.call(arguments));
    },
    licRestore: function () {
      __post('android', 'licRestore', Array.prototype.slice.call(arguments));
    }
  };

  var AndroidExport = AndroidBridge;

  var Car3dBridge = {
    getOrbitAngles: function () {
      return __sync('car3d', 'getOrbitAngles', Array.prototype.slice.call(arguments), 'S', false);
    },
    isReady: function () {
      return __sync('car3d', 'isReady', Array.prototype.slice.call(arguments), 'Z', false);
    },
    isAnimating: function () {
      return __sync('car3d', 'isAnimating', Array.prototype.slice.call(arguments), 'Z', false);
    },
    orbitDrag: function () {
      __post('car3d', 'orbitDrag', Array.prototype.slice.call(arguments));
    },
    orbitEnd: function () {
      __post('car3d', 'orbitEnd', Array.prototype.slice.call(arguments));
    },
    orbitStart: function () {
      __post('car3d', 'orbitStart', Array.prototype.slice.call(arguments));
    },
    pinchZoom: function () {
      __post('car3d', 'pinchZoom', Array.prototype.slice.call(arguments));
    },
    ping: function () {
      __post('car3d', 'ping', Array.prototype.slice.call(arguments));
    },
    playAct: function () {
      __post('car3d', 'playAct', Array.prototype.slice.call(arguments));
    },
    playIntro: function () {
      __post('car3d', 'playIntro', Array.prototype.slice.call(arguments));
    },
    setAc: function () {
      __post('car3d', 'setAc', Array.prototype.slice.call(arguments));
    },
    setBackdropBlur: function () {
      __post('car3d', 'setBackdropBlur', Array.prototype.slice.call(arguments));
    },
    setBody: function () {
      __post('car3d', 'setBody', Array.prototype.slice.call(arguments));
    },
    setCtrlMode: function () {
      __post('car3d', 'setCtrlMode', Array.prototype.slice.call(arguments));
    },
    setModalBlurRect: function () {
      __post('car3d', 'setModalBlurRect', Array.prototype.slice.call(arguments));
    },
    setPaint: function () {
      __post('car3d', 'setPaint', Array.prototype.slice.call(arguments));
    },
    setPaused: function () {
      __post('car3d', 'setPaused', Array.prototype.slice.call(arguments));
    },
    setPitch: function () {
      __post('car3d', 'setPitch', Array.prototype.slice.call(arguments));
    },
    setRect: function () {
      __post('car3d', 'setRect', Array.prototype.slice.call(arguments));
    },
    setScene: function () {
      __post('car3d', 'setScene', Array.prototype.slice.call(arguments));
    },
    setState: function () {
      __post('car3d', 'setState', Array.prototype.slice.call(arguments));
    },
    setThemeLight: function () {
      __post('car3d', 'setThemeLight', Array.prototype.slice.call(arguments));
    },
    setTrim: function () {
      __post('car3d', 'setTrim', Array.prototype.slice.call(arguments));
    },
    setTyreGlow: function () {
      __post('car3d', 'setTyreGlow', Array.prototype.slice.call(arguments));
    },
    setView: function () {
      __post('car3d', 'setView', Array.prototype.slice.call(arguments));
    },
    setViewInstant: function () {
      __post('car3d', 'setViewInstant', Array.prototype.slice.call(arguments));
    },
    setYaw: function () {
      __post('car3d', 'setYaw', Array.prototype.slice.call(arguments));
    },
    toggleAllBody: function () {
      __post('car3d', 'toggleAllBody', Array.prototype.slice.call(arguments));
    },
    homeScrollInfo: function () {
      __post('car3d', 'homeScrollInfo', Array.prototype.slice.call(arguments));
    }
  };

  var GlassNavBridge = {
    onDirty: function () {
      __post('glassNav', 'onDirty', Array.prototype.slice.call(arguments));
    },
    onKeyboard: function () {
      __post('glassNav', 'onKeyboard', Array.prototype.slice.call(arguments));
    },
    onPlusIcon: function () {
      __post('glassNav', 'onPlusIcon', Array.prototype.slice.call(arguments));
    },
    onScroll: function () {
      __post('glassNav', 'onScroll', Array.prototype.slice.call(arguments));
    },
    onTab: function () {
      __post('glassNav', 'onTab', Array.prototype.slice.call(arguments));
    },
    onTheme: function () {
      __post('glassNav', 'onTheme', Array.prototype.slice.call(arguments));
    },
    onVisible: function () {
      __post('glassNav', 'onVisible', Array.prototype.slice.call(arguments));
    },
    tabGeom: function () {
      return __sync('glassNav', 'tabGeom', Array.prototype.slice.call(arguments), 'S', false);
    }
  };

  var ModalGlassBridge = {
    capture: function () {
      __post('modalGlass', 'capture', Array.prototype.slice.call(arguments));
    },
    setModalOpen: function () {
      __post('modalGlass', 'setModalOpen', Array.prototype.slice.call(arguments));
    }
  };

  root.Android = AndroidExport;
  root.Car3d = Car3dBridge;
  root.GlassNav = GlassNavBridge;
  root.ModalGlass = ModalGlassBridge;

  // 兼容纯 Node vm 自检沙箱（sandbox 未预置 window 属性时 Object.keys(sandbox.Android) 也可取到）
  if (typeof globalThis !== 'undefined' && root !== globalThis) {
    try {
      if (typeof globalThis.Android === 'undefined') {
        globalThis.Android = AndroidExport;
        globalThis.Car3d = Car3dBridge;
        globalThis.GlassNav = GlassNavBridge;
        globalThis.ModalGlass = ModalGlassBridge;
      }
    } catch (e3) {}
  }
})();
