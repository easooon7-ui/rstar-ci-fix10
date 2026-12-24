/* v60 · 首页新滚动
   目标：页头随页面滚出；视频吸顶后收成圆角卡片，高度略高于蓝牙钥匙卡；
   内容按正常滚动继续上移，到卡片底边用真实 alpha mask 渐隐。 */
(function(){
  var home = document.getElementById('pHome');
  if(!home) return;
  var head = home.querySelector('.home-head');
  var hero = home.querySelector('.hero');
  var stat = home.querySelector('.stat-row');
  var flow = home.querySelector('.home-flow');
  var gap = document.getElementById('heroGap');
  var quick = home.querySelector('.quick-card');
  var tail = document.getElementById('dockTail');
  var topShade = document.getElementById('dockTopShade');
  var btk = document.getElementById('btkCard');
  var dockStat = document.getElementById('heroDockStat');
  if(!hero || !flow) return;
  if(topShade){ topShade.style.height = '0px'; topShade.style.display = 'none'; }

  var S = {
    ready:false, on:false, y0:0, y1:0,
    heroH:0, cardH:0, topStart:0, topEnd:0, quickH:0, autoY:0, maxY:0, moduleGap:11, gridDocTop:0,
    wStart:0, wEnd:0,
    radius:0, raf:0, watch:0, appliedY:-1,
    done:false, TOPDUR:560, DUR:1000,
    statDocTop:0, statH:0, P2a:0, maskOn:false, hold:0, holdEnd:null,
    flowKids:[], lastMaskY:-999, lastMaskT:0, chromeLight:null,
    spinVid:null, vTop:-9999, vObj:-9999, vScale:-1, dockO:-1,
    heroT:null, heroClip:'', holdSet:null, snapArmed:false, snapDone:false, snapTimer:0, autoTimer:0, wasTop:null,
    starOn:null,
    cssMode:false, cssScroll:false, cssVidFail:false,
    animRaf:0, animFrom:0, animTo:0, animT0:0, animDur:0, autoLocked:false, lockY:0, frozen:false, freezeOverflow:'', freezeTimer:0, touchSeq:0, touchStartScroll:0, blockAutoTop:false, startAtDock:false, startTY:0, pullExpand:false, docked:false,
    home3DPaused:false, lastVisCheck:0
  };
  var BAND = 170;
  var touching = false;
  try{
    S.cssMode = !!(window.CSS && CSS.supports && CSS.supports('animation-timeline','scroll()'));
  }catch(e){ S.cssMode = false; }

  function num(v,d){ v = parseFloat(v); return isNaN(v) ? d : v; }
  function clamp(v,a,b){ return v < a ? a : (v > b ? b : v); }
  function isLight(){ return document.body.classList.contains('light'); }

  /* b730 · 方案1：hero 改为 CSS 绝对定位贴顶 -21，不再按页头高度 headH
     计算负 margin 覆写内联样式。旧逻辑在首帧 CSS 兜底与 JS 真实 headH
     之间两次切换基准，会把车控行及下方模块整体上拉一截；此处停用写入，
     hero 定位完全由 home-dock2.css 的 b730 规则固定。 */
  function fixHeroTopNow(){
    /* 已停用：不再写 hero margin-top */
  }
  /* 解析阶段同步执行：首帧绘制前就到位，进入首页不会看到上跳 */
  fixHeroTopNow();

  function measure(){
    if(S.on) return;
    try{
      var y = home.scrollTop || 0;
      var W = home.clientWidth || document.documentElement.clientWidth || 1080;
      if(!W) return;
      var cs = getComputedStyle(home);
      var padL = num(cs.paddingLeft,0);
      var padR = num(cs.paddingRight,0);
      var padTop = num(cs.paddingTop,0);
      var rem = num(getComputedStyle(document.documentElement).fontSize,16);
      var safe = Math.max(0, padTop - rem * 2.2);
      var headR = head ? head.getBoundingClientRect() : null;
      var heroR = hero.getBoundingClientRect();
      var btkR = btk ? btk.getBoundingClientRect() : null;
      var quickR = quick ? quick.getBoundingClientRect() : null;
      var statR = stat ? stat.getBoundingClientRect() : null;

      /* b730 · hero 定位由 CSS 绝对定位固定，不再在 measure 里按 headH 校正 */

      S.heroH = Math.round(heroR.height);
      if(!S.heroH) return;
      S.y0 = headR ? Math.round(headR.bottom + y) : 0;
      S.cardH = Math.round(btkR ? btkR.height : Math.round(W * 0.30));
      S.quickH = quickR ? Math.round(quickR.height) : 0;
      /* b354：独立续航行已移除，用快捷车控卡作为首屏内容锚点 */
      S.statDocTop = statR ? Math.round(statR.top + y) : (quickR ? Math.round(quickR.top + y) : 0);
      S.statH = statR ? Math.round(statR.height) : 0;
      S.flowKids = [];
      if(flow){
        var fk = flow.children || [];
        for(var fi=0; fi<fk.length; fi++){
          var fe = fk[fi];
          if(!fe || fe.classList.contains('flow-veil')) continue;
          var fr = fe.getBoundingClientRect();
          if(!fr.height) continue;
          S.flowKids.push({el:fe, top:Math.round(fr.top + y), h:Math.round(fr.height)});
        }
      }
      var dg = home.querySelector('.hgrid'), dc = home.querySelector('.hcard');
      if(dg && dc){
        var dgr = dg.getBoundingClientRect(), dcr = dc.getBoundingClientRect();
        S.moduleGap = Math.max(0, Math.round((dcr.top - dgr.bottom) * 10) / 10);
        S.gridDocTop = Math.round((dgr.top + y) * 10) / 10;
      }
      S.D = Math.max(210, Math.min(360, Math.round(S.cardH * 0.78)));
      S.y1 = S.y0 + S.D;
      /* b368：视频卡一旦开始向外变大，松手就补完整个回顶动画（不只是接近满屏的最后一小段） */
      S.returnY = Math.max(S.y0 + 2, Math.round(S.y1 - Math.max(8, S.D * 0.04)));
      /* b356：轻扫自动停靠再往前走一段，让车控按钮整行藏进卡片底边渐隐，只留最小视频卡和下方模块 */
      S.autoY = S.y1 + S.quickH + 30;
      /* b435 · 下滑停点：车控按钮行顶边落在视频卡底边下方 12px 左右（与其他模块间距一致） */
      var qDocTop = S.flowKids.length ? S.flowKids[0].top : S.statDocTop;
      S.stopY = Math.round((S.autoY || S.y1) - Math.max(0, S.gridDocTop - qDocTop));
      S.maxY = Math.max(0, home.scrollHeight - home.clientHeight);
      /* b363：卡片展开到接近满屏（视频重新铺满宽度）时，松手自动补完回到初始态 */
      /* sticky 的 top 以滚动容器的 padding 边为基准；负值要再减去 padTop，视频才会先跟着页面走，到页头完全出去时刚好停住 */
      S.topStart = -S.y0 - Math.round(padTop);
      /* 停靠终点的圆角卡片不顶屏幕：落在状态栏下方约 10px */
      S.topEnd = -Math.round(padTop) + Math.round(safe + 10);
      S.wStart = Math.round(W);
      S.wEnd = Math.round(W - padL - padR);
      S.padL = Math.round(padL);
      S.padTop = Math.round(padTop);
      S.radius = Math.round(rem * 2.4);
      /* 视觉收缩用 clip-path，hero 布局高度始终 720；gap 不再补高，避免每帧改布局 */
      S.vOff = document.body.classList.contains('light') ? -Math.round(W * 0.079) : 0;
      S.ready = !!(S.y0 > 0 && S.heroH > 0 && S.wEnd > 0);
      /* b460 · hero 改回常规流，不再写吸顶 top */
    }catch(e){ S.ready = false; }
  }

  function dockVideo(){
    var vids = hero.querySelectorAll('video');
    var W = home.clientWidth || document.documentElement.clientWidth || 1080;
    var light = isLight();
    var lightH = Math.round(W * 1.079);
    for(var i=0;i<vids.length;i++){
      var v = vids[i];
      try{
        v.style.setProperty('position','absolute','important');
        v.style.setProperty('left','0','important');
        v.style.setProperty('right','auto','important');
        v.style.setProperty('top','0','important');
        v.style.setProperty('width','100%','important');
        /* 浅色沿用初始 1.079 倍视频高度，停靠时只裁切不缩放 */
        v.style.setProperty('height', light ? (lightH+'px') : '100%','important');
        v.style.setProperty('object-fit', light ? 'fill' : 'cover','important');
        v.style.setProperty('object-position','50% 60%','important');
        v.style.setProperty('-webkit-mask-image','none','important');
        v.style.setProperty('mask-image','none','important');
        if(v.id === 'spinVid') v.style.setProperty('opacity','1','important');
      }catch(e){}
    }
  }

  /* 回到首页初始态时恢复 b342 的 v243 视频几何，避免初始车模从 b342 的 fill 变成 cover */
  function restoreVideo(){
    var vids = hero.querySelectorAll('video');
    var W = home.clientWidth || document.documentElement.clientWidth || 1080;
    var light = isLight();
    var H = light ? W : (Math.round(W*0.9375) + Math.round(W*0.055));
    var S = light ? Math.round(W*0.079) : Math.round(H*0.084);
    for(var i=0;i<vids.length;i++){
      var v = vids[i];
      try{
        v.style.setProperty('position','absolute','important');
        v.style.setProperty('right','auto','important');
        v.style.setProperty('object-fit','fill','important');
        v.style.removeProperty('object-position');
        v.style.removeProperty('transform');
        v.style.removeProperty('transform-origin');
        v.style.setProperty('-webkit-mask-image','none','important');
        v.style.setProperty('mask-image','none','important');
        if(light){
          v.style.setProperty('left','0','important');
          v.style.setProperty('width','100%','important');
          v.style.setProperty('height',H+'px','important');
          v.style.setProperty('top',(-S)+'px','important');
        }else{
          var BW = Math.round(H * 4 / 3);
          v.style.setProperty('left','calc(50% - '+(BW/2)+'px)','important');
          v.style.setProperty('width',BW+'px','important');
          v.style.setProperty('height',H+'px','important');
          v.style.setProperty('top','0px','important');
        }
        if(v.id === 'spinVid') v.style.setProperty('opacity','1','important');
      }catch(e){}
    }
  }
  /* hblur 三层在停靠态是 display:none，但之前仍在后台解码 1080p，直接停掉 */
  function quietBlurVids(){
    var vids = hero ? hero.querySelectorAll('video') : [];
    for(var i=0;i<vids.length;i++){
      var v = vids[i];
      if(v.id === 'spinVid') continue;
      try{
        v.autoplay = false;
        v.removeAttribute('autoplay');
        v.preload = 'none';
        v.pause();
      }catch(e){}
    }
  }

  function enter(){
    if(!S.ready) measure();
    if(!S.ready) return;
    S.on = true;
    S.done = false;
    var yEnter = home.scrollTop || 0;
    if(yEnter <= S.y0 + 24){ S.snapArmed = true; S.snapDone = false; }
    S.spinVid = document.getElementById('spinVid');
    quietBlurVids();
    S.maskOn = false;
    S.hold = 0;
    S.holdEnd = null;
    S.P2a = Math.max(90, Math.round(S.cardH * 0.30));
    home.classList.add('dock');
    hero.classList.add('dock');
    hero.classList.remove('starOn');
    S.starOn = false;
    if(S.cssMode){
      hero.classList.add('cssScroll');
      try{
        hero.style.setProperty('--xrHeroDy', (S.topEnd - S.topStart) + 'px');
        var sideEnd = Math.max(0, Math.round((S.wStart - S.wEnd) / 2));
        hero.style.setProperty('--xrHeroSide', sideEnd + 'px');
        hero.style.setProperty('--xrHeroClip', (S.heroH - S.cardH) + 'px');
        hero.style.setProperty('--xrHeroBr', S.radius + 'px');
        hero.style.setProperty('--xrHeroRange', S.D + 'px');
        hero.style.setProperty('--xrHeroStart', S.y0 + 'px');
        hero.style.setProperty('--xrHeroEnd', S.y1 + 'px');
        applyVideoVars(isLight());
      }catch(e){}
    }
    dockVideo();
    if(S.cssMode && S.spinVid){
      requestAnimationFrame(function(){
        if(!S.on || !S.cssMode || S.cssVidFail) return;
        try{
          var vs = getComputedStyle(S.spinVid);
          if(vs.animationName.indexOf('xrVidShrink') < 0 || (vs.translate === 'none' && vs.scale === 'none')){
            S.cssVidFail = true;
            S.spinVid.style.setProperty('animation-name','none','important');
            schedule();
          }
        }catch(e){}
      });
    }
    S.chromeLight = null;
    S.lastMaskT = 0;
    S.vTop = -9999; S.vObj = -9999; S.vScale = -1; S.dockO = -1; S.vCss = false; S.cssVidFail = false;
    S.heroT = null; S.heroClip = ''; S.holdSet = null;

    /* 不随每帧变化的样式只写一次，避免滚动时反复触发大区域重绘 */
    try{
      hero.style.setProperty('top', S.topStart + 'px','important');
      hero.style.setProperty('position','sticky','important');
      hero.style.removeProperty('z-index');
      hero.style.setProperty('overflow','hidden','important');
      hero.style.setProperty('left','0px','important');
      hero.style.setProperty('width', S.wStart + 'px','important');
      hero.style.setProperty('height', S.heroH + 'px','important');
      hero.style.setProperty('margin-left', (-S.padL) + 'px','important');
      hero.style.setProperty('margin-right', (-S.padL) + 'px','important');
      if(!S.cssMode){
        hero.style.setProperty('transform','translate3d(0,0,0)','important');
        hero.style.setProperty('clip-path','none','important');
        hero.style.setProperty('-webkit-clip-path','none','important');
        hero.style.setProperty('border-radius','0px','important');
        hero.style.setProperty('border-radius','0px','important');
      }else{
        try{
          hero.style.removeProperty('transform');
          hero.style.removeProperty('-webkit-transform');
          hero.style.removeProperty('clip-path');
          hero.style.removeProperty('-webkit-clip-path');
        }catch(e){}
      }
      hero.style.setProperty('pointer-events','none','important');
      hero.style.setProperty('will-change','transform, clip-path','important');
    }catch(e){}
    if(gap) gap.style.height = '0px';
    if(tail) tail.style.height = '0px';
    if(stat){
      stat.style.position = 'relative';
      stat.style.zIndex = '1';
      stat.style.transformOrigin = '';
      stat.style.opacity = '1';
      stat.style.visibility = 'visible';
      stat.style.willChange = 'transform';
    }
    if(flow) flow.style.willChange = 'transform';
    var sv0 = document.getElementById('spinVid');
    if(sv0){
      S.spinVid = sv0;
      try{
        sv0.style.setProperty('width','100%','important');
        sv0.style.setProperty('height','100%','important');
        sv0.style.setProperty('object-fit','cover','important');
        sv0.style.setProperty('transform-origin','50% 70%','important');
        sv0.style.setProperty('opacity','1','important');
        sv0.style.setProperty('visibility','visible','important');
      }catch(e){}
    }
  }

  function applyVideoVars(lightV){
    var v = S.spinVid;
    if(!v) return;
    try{
      var v0 = lightV ? S.vOff : 0;
      var v1 = -(S.heroH - S.cardH) * 0.707 - (lightV ? 32 : 0);
      v.style.setProperty('--xrVidY0', v0.toFixed(2) + 'px');
      v.style.setProperty('--xrVidX1', (lightV ? 0 : -10).toFixed(2) + 'px');
      v.style.setProperty('--xrVidY1', v1.toFixed(2) + 'px');
      v.style.setProperty('--xrVidS1', (lightV ? 1 : 0.91).toFixed(3));
      v.style.setProperty('--xrHeroStart', S.y0 + 'px');
      v.style.setProperty('--xrHeroEnd', S.y1 + 'px');
    }catch(e){}
  }

  function applyHeroChrome(light){
    try{
      hero.style.setProperty('background', light ? '#FFFFFF' : 'transparent','important');
      hero.style.setProperty('box-shadow','none','important');
      S.chromeLight = light;
    }catch(e){}
  }

  function exit(){
    dockLock(false);
    stopAutoAnim();
    freezeScroll(false);
    S.autoLocked = false;
    home.classList.remove('dock');
    home.classList.remove('heroTop');
    hero.classList.remove('dock');
    hero.classList.remove('cssScroll');
    hero.classList.remove('starOn');
    S.starOn = false;
    try{
      hero.style.removeProperty('--xrHeroDy');
      hero.style.removeProperty('--xrHeroSide');
      hero.style.removeProperty('--xrHeroClip');
      hero.style.removeProperty('--xrHeroBr');
      hero.style.removeProperty('--xrHeroRange');
      hero.style.removeProperty('--xrHeroStart');
      hero.style.removeProperty('--xrHeroEnd');
      if(S.spinVid){
        S.spinVid.style.removeProperty('--xrVidY0');
        S.spinVid.style.removeProperty('--xrVidX1');
        S.spinVid.style.removeProperty('--xrVidY1');
        S.spinVid.style.removeProperty('--xrVidS1');
        S.spinVid.style.removeProperty('--xrHeroStart');
        S.spinVid.style.removeProperty('--xrHeroEnd');
        S.spinVid.style.removeProperty('animation-name');
      }
      S.vCss = false;
      S.cssVidFail = false;
    }catch(e){}
    if(gap) gap.style.height = '0px';
    if(tail) tail.style.height = '0px';
    if(topShade){ topShade.style.height = '0px'; topShade.style.display = 'none'; }
    if(flow) flow.style.transform = '';
    if(stat){
      stat.style.opacity = '1';
      stat.style.visibility = 'visible';
      stat.style.transform = '';
      stat.style.transformOrigin = '';
      stat.style.position = '';
      stat.style.zIndex = '';
      clearStatMask();
    }
    if(dockStat){
      dockStat.style.opacity = '0';
      dockStat.style.visibility = 'hidden';
      dockStat.style.transform = 'translateY(.8rem) scale(.97)';
    }
    clearMasks();
    clearStatMask();
    clearSnap();
    clearAuto();
    restoreVideo();
    var props = ['position','top','left','width','height','margin-left','margin-right','border-radius','box-shadow','background','overflow','z-index','transform','will-change','clip-path','-webkit-clip-path','pointer-events'];
    for(var i=0;i<props.length;i++){
      try{ hero.style.removeProperty(props[i]); }catch(e){}
    }
    if(S.ready) hero.style.setProperty('top', S.topStart + 'px', 'important');
    S.on = false;
    S.done = false;
    S.ready = false;
    S.maskOn = false;
    S.hold = 0;
    S.holdEnd = null;
    S.snapArmed = false;
    S.snapDone = true;
    S.lastMaskY = -999;
    S.lastMaskT = 0;
    S.chromeLight = null;
  }

  function clearMasks(){
    if(!flow) return;
    var kids = flow.children || [];
    for(var i=0;i<kids.length;i++){
      var el = kids[i];
      if(!el || !el.style) continue;
      try{
        el.style.removeProperty('-webkit-mask-image');
        el.style.removeProperty('mask-image');
      }catch(e){}
      try{ el.__dockMask = ''; }catch(e){}
      try{ el.__dockVis = ''; el.style.removeProperty('visibility'); }catch(e){}
    }
  }

  function clearStatMask(){
    if(!stat) return;
    try{
      stat.style.removeProperty('-webkit-mask-image');
      stat.style.removeProperty('mask-image');
    }catch(e){}
    stat.__dockMask = '';
    try{ stat.__dockVis = ''; stat.style.visibility = 'visible'; }catch(e){}
  }

  function setDockVis(el, on){
    var v = on ? 'visible' : 'hidden';
    if(el.__dockVis === v) return;
    el.__dockVis = v;
    try{ el.style.visibility = v; }catch(e){}
  }

  /* 续航行不被压缩：整行随页面自然上滑，进入卡片底边时用 alpha mask 渐隐 */
  function paintStat(cb, y){
    if(!stat || !S.statH) return;
    var top = S.statDocTop - y + S.hold;
    var a = cb - top;
    var m = null;
    if(top >= cb){
      setDockVis(stat, true);
      m = '';
    }else if(a >= S.statH){
      setDockVis(stat, false);
      if(stat.__dockMask !== 'COVER'){
        stat.__dockMask = 'COVER';
        try{
          stat.style.removeProperty('-webkit-mask-image');
          stat.style.removeProperty('mask-image');
        }catch(e){}
      }
      return;
    }else{
      setDockVis(stat, true);
      if(a < 0) a = 0;
      var b = a + BAND;
      m = 'linear-gradient(to bottom, rgba(0,0,0,0) 0px, rgba(0,0,0,0) ' + a.toFixed(1) + 'px, rgba(0,0,0,1) ' + b.toFixed(1) + 'px 100%)';
    }
    if(stat.__dockMask === m) return;
    stat.__dockMask = m;
    try{
      if(m){
        stat.style.setProperty('-webkit-mask-image', m, 'important');
        stat.style.setProperty('mask-image', m, 'important');
      }else{
        stat.style.removeProperty('-webkit-mask-image');
        stat.style.removeProperty('mask-image');
      }
    }catch(e){}
  }

  /* 内容卡片顶部的真实 alpha 渐隐：卡片进入视频底边后，顶部 170px 渐渐透明 */
  function paintFlow(cb, y){
    if(!flow || !S.flowKids.length) return;
    var kids = S.flowKids;
    for(var i=0;i<kids.length;i++){
      var k = kids[i], el = k.el;
      var top = k.top - y + S.hold;
      var a = cb - top;
      var m = null;
      if(top >= cb){
        setDockVis(el, true);
        m = '';
      }else if(a >= k.h){
        setDockVis(el, false);
        if(el.__dockMask !== 'COVER'){
          el.__dockMask = 'COVER';
          try{
            el.style.removeProperty('-webkit-mask-image');
            el.style.removeProperty('mask-image');
          }catch(e){}
        }
        continue;
      }else{
        setDockVis(el, true);
        if(a < 0) a = 0;
        var b = a + BAND;
        m = 'linear-gradient(to bottom, rgba(0,0,0,0) 0px, rgba(0,0,0,0) ' + a.toFixed(1) + 'px, rgba(0,0,0,1) ' + b.toFixed(1) + 'px 100%)';
      }
      if(el.__dockMask === m) continue;
      el.__dockMask = m;
      try{
        if(m){
          el.style.setProperty('-webkit-mask-image', m, 'important');
          el.style.setProperty('mask-image', m, 'important');
        }else{
          el.style.removeProperty('-webkit-mask-image');
          el.style.removeProperty('mask-image');
        }
      }catch(e){}
    }
  }

  function clearSnap(){
    if(S.snapTimer){ clearTimeout(S.snapTimer); S.snapTimer = 0; }
  }
  function clearAuto(){
    if(S.autoTimer){ clearTimeout(S.autoTimer); S.autoTimer = 0; }
  }
  function stopAutoAnim(){
    if(S.animRaf){ cancelAnimationFrame(S.animRaf); S.animRaf = 0; }
  }
  /* 停靠动画期间冻住原生滚动，切断松手后的惯性，避免越过终点再被拉回造成抖动 */
  function freezeScroll(on){
    if(!home) return;
    if(S.freezeTimer){ clearTimeout(S.freezeTimer); S.freezeTimer = 0; }
    if(on){
      if(S.frozen) return;
      S.freezeOverflow = home.style.overflowY;
      home.style.overflowY = 'hidden';
      S.frozen = true;
    }else if(S.frozen){
      home.style.overflowY = S.freezeOverflow || '';
      S.frozen = false;
    }
  }
  function thawLater(ms){
    if(S.freezeTimer) clearTimeout(S.freezeTimer);
    S.freezeTimer = setTimeout(function(){
      S.freezeTimer = 0;
      freezeScroll(false);
    }, ms || 650);
  }

  /* 自己算终点与时长，逐帧写入 scrollTop；结束时钉死坐标，避免惯性继续滑 */
  function dockLock(on){
    if(!hero) return;
    if(on){ if(!hero.classList.contains('dockLock')) hero.classList.add('dockLock'); }
    else if(hero.classList.contains('dockLock')) hero.classList.remove('dockLock');
  }

  function runAutoScroll(target){
    stopAutoAnim();
    clearAuto();
    freezeScroll(true);
    var max = S.maxY || Math.max(0, home.scrollHeight - home.clientHeight);
    target = Math.round(Math.max(0, Math.min(target, max)));
    if(target === 0) dockLock(false);
    var from = home.scrollTop || 0;
    var dist = target - from;
    if(Math.abs(dist) < 1.5){
      home.scrollTop = target;
      S.autoLocked = true;
      S.lockY = target;
      thawLater(650);
      return;
    }
    S.animFrom = from;
    S.animTo = target;
    var ad = Math.abs(dist);
    var back = target === 0;
    /* b363：首次上滑更快收进停靠位；回顶时反而放慢，完整播完下滑展开动画 */
    S.animDur = back
      ? Math.min(460, Math.max(240, Math.round(150 + ad * .9)))
      : Math.min(200, Math.round(46 + ad * .36));
    S.animT0 = (window.performance && performance.now) ? performance.now() : Date.now();
    S.autoLocked = true;
    S.lockY = from;
    var maxStep = back ? 20 : (ad > 180 ? 28 : 24);
    var lastY = from;
    var step = function(now){
      var t = (now - S.animT0) / S.animDur;
      if(t < 0) t = 0;
      if(t > 1) t = 1;
      var e;
      if(back) e = t * t * (3 - 2 * t);
      else e = 1 - Math.pow(1 - t, 3);
      var vy = t < 1 ? S.animFrom + (S.animTo - S.animFrom) * e : S.animTo;
      /* 单帧位移上限：上滑允许更快，回顶放慢，主线程偶发卡顿时也不会瞬移 */
      if(vy > lastY + maxStep) vy = lastY + maxStep;
      else if(vy < lastY - maxStep) vy = lastY - maxStep;
      if(Math.abs(S.animTo - vy) <= 1) vy = S.animTo;
      lastY = vy;
      S.lockY = vy;
      S.autoLocked = true;
      home.scrollTop = vy;
      if(Math.abs(S.animTo - vy) > 0){
        S.animRaf = requestAnimationFrame(step);
      }else{
        S.animRaf = 0;
        /* 动画期间跳过 mask 重建；结束时补一帧，避免松手后第一段停靠掉帧 */
        schedule();
        thawLater(650);
      }
    };
    S.animRaf = requestAnimationFrame(step);
  }

  /* b356：首次从顶部轻扫一下，自动补完整段停靠，最终停在按钮整行藏进渐隐处 */
  function autoDockToEnd(){
    S.autoTimer = 0;
    if(!S.snapArmed || S.snapDone || !quick){ freezeScroll(false); S.autoLocked = false; return; }
    var y = home.scrollTop || 0;
    if(y < 24 || y > S.y1 + 300){ freezeScroll(false); S.autoLocked = false; return; }
    S.snapDone = true;
    S.snapArmed = false;
    freezeScroll(true);
    runAutoScroll(S.autoY || S.y1);
  }

  /* b368：视频卡开始向外变大即自动补完，直接回到初始满屏状态 */
  function autoReturnTop(){
    S.autoTimer = 0;
    if(!S.snapDone || S.animRaf) return;
    var y = home.scrollTop || 0;
    if(y <= 1 || y >= (S.returnY || S.y1)) return;
    freezeScroll(true);
    S.autoLocked = true;
    S.lockY = y;
    runAutoScroll(0);
  }

  function scheduleAutoTop(){
    if(!S.snapDone || S.animRaf) return;
    var y = home.scrollTop || 0;
    if(y <= 1 || y >= (S.returnY || S.y1)){ clearAuto(); return; }
    clearAuto();
    S.autoTimer = setTimeout(autoReturnTop, 90);
  }

  function scheduleAutoDock(){
    if(!S.snapArmed || S.snapDone) return;
    var y = home.scrollTop || 0;
    if(y < 24 || y > S.y1 + 300){
      clearAuto();
      return;
    }
    clearAuto();
    S.autoTimer = setTimeout(autoDockToEnd, 80);
  }

  /* 从首页顶部第一次上滑：卡片停稳后继续滑到车控按钮整行藏进渐隐处 */
  function snapToControls(){
    S.snapTimer = 0;
    if(!S.snapArmed || S.snapDone || !quick || !hero) return;
    var y = home.scrollTop || 0;
    var max = S.maxY || Math.max(0, home.scrollHeight - home.clientHeight);
    var target = Math.round(Math.min(S.autoY || S.y1, max));
    S.snapDone = true;
    S.snapArmed = false;
    if(target > y + 20) runAutoScroll(target);
  }

  function apply(){
    S.raf = 0;
    try{
      var topY = home.scrollTop || 0;
      if(S.autoLocked && !touching && Math.abs(topY - S.lockY) > .5){
        home.scrollTop = S.lockY;
        return;
      }
      if(S.wasTop === null) S.wasTop = topY < 1;
      if(topY < 1){ dockLock(false); clearSnap(); clearAuto(); stopAutoAnim(); freezeScroll(false); S.autoLocked = false; S.wasTop = true; S.snapArmed = true; S.snapDone = false; }
      else if(S.wasTop){ S.wasTop = false; S.snapArmed = true; S.snapDone = false; }
      if(!home.classList.contains('on')){
        if(S.on) exit(); else clearMasks();
        return;
      }
      if(!S.ready){
        if(S.on) exit();
        measure();
      }
      if(!S.ready) return;
      /* b460 · 去掉上下滑时车模模块的收缩/放大、停靠锁定：首帧版式校正后直接结束 */
      return;
    }catch(e){}
  }

  /* b741 · hero 完全滚出视口后暂停首页 3D；原生 3D 或未挂载 iframe 时直接跳过，避免每帧强制布局 */
  function syncHome3D(){
    if(window.Car3d) return;
    var f = document.getElementById('car3dVid');
    if(!f || !hero || !f.getAttribute('src')) return;
    var homeOn = home.classList.contains('on');
    var r = hero.getBoundingClientRect();
    var vh = window.innerHeight || document.documentElement.clientHeight || 932;
    var visible = homeOn && r.bottom > 0 && r.top < vh;
    var wantPause = !visible;
    if(wantPause === S.home3DPaused) return;
    S.home3DPaused = wantPause;
    try{
      if(f.contentWindow) f.contentWindow.postMessage({type: wantPause ? 'car3d-pause' : 'car3d-resume'}, '*');
    }catch(e){}
  }

  /* b1114 · 事件驱动替代永动 60/120fps rAF：仅滚动/切页/可见性变化时同步 3D 与停靠，静止期零帧率消耗 */
  function syncCheck(){
    if(document.hidden) return;
    try{
      var y = home.scrollTop || 0;
      if(y !== S.appliedY){ schedule(); }
      syncHome3D();
    }catch(e){}
  }

  function schedule(){
    if(!S.raf) S.raf = requestAnimationFrame(function(){
      apply();
      syncHome3D();
    });
  }

  function rebuild(){
    if(S.on) exit();
    S.ready = false;
    schedule();
    setTimeout(function(){ if(S.on) return; S.ready = false; schedule(); }, 240);
    setTimeout(function(){ if(S.on) return; S.ready = false; schedule(); }, 900);
  }

  home.addEventListener('scroll', function(){
    if(S.autoLocked && !touching){
      var y = home.scrollTop || 0;
      if(y > S.lockY + .5 || y < S.lockY - .5){
        home.scrollTop = S.lockY;
        return;
      }
    }
    schedule();
  }, {passive:true});
  home.addEventListener('touchstart', function(e){
    touching = true;
    S.touchSeq++;
    S.touchStartScroll = home ? (home.scrollTop || 0) : 0;
    /* b422 · 停靠位附近一整段都算“可展开区”，不用精确摸到 321 那个点 */
    S.startAtDock = !!S.docked && S.touchStartScroll >= (S.stopY || S.y1) - 2 && S.touchStartScroll <= (S.stopY || S.y1) + 60;
    S.pullExpand = false;
    try{ S.startTY = e.touches[0].clientY; }catch(err){}
    S.blockAutoTop = false;
    S.holdLocked = false;
    S.autoLocked = false;
    stopAutoAnim();
    freezeScroll(false);
    clearAuto();
  }, {passive:true});
  home.addEventListener('touchmove', function(e){
    if(S.animRaf || !S.startAtDock || S.pullExpand) return;
    var tk = e.touches || [];
    if(!tk.length) return;
    if(tk[0].clientY - (S.startTY || tk[0].clientY) > 4){
      S.pullExpand = true;
      dockLock(false);
      freezeScroll(true);
      runAutoScroll(0);
    }
  }, {passive:true});
  home.addEventListener('touchend', function(e){
    touching = false;
    if(!S.on){ return; }   /* b460 · 停靠逻辑已停用：松手不再钉住/吸附 */
    var y = home.scrollTop || 0;
    var seq = S.touchSeq;
    /* b422 · 有些 WebView 对 10px 以内的小幅下拉不派发 touchmove，抬指时补一次判定 */
    var endY = 0;
    try{ endY = e.changedTouches && e.changedTouches[0] ? e.changedTouches[0].clientY : 0; }catch(err){}
    if(S.startAtDock && !S.pullExpand && endY - (S.startTY || endY) > 3 && y <= (S.stopY || S.y1) + 2){
      S.pullExpand = true;
      dockLock(false);
      freezeScroll(true);
      runAutoScroll(0);
      return;
    }
    var swipedUp = y > (S.touchStartScroll || 0) + 6;
    if(swipedUp && S.snapDone && y > 1 && y < (S.returnY || S.y1)) S.blockAutoTop = true;
    if(S.snapArmed && !S.snapDone && y >= 24 && y <= S.y1 + 300){
      freezeScroll(true);
      /* 松手后先钉住当前位置，再由吸附动画收进终点 */
      S.autoLocked = true;
      S.lockY = y;
    }else if(S.snapDone && !swipedUp && y > 1 && y < (S.returnY || S.y1)){
      setTimeout(autoReturnTop, 0);
    }
    setTimeout(function(){
      if(seq !== S.touchSeq) return;
      if(S.animRaf) return;
      if(!S.snapArmed || S.snapDone){ freezeScroll(false); S.autoLocked = false; return; }
      if((home.scrollTop || 0) < 24){ freezeScroll(false); S.autoLocked = false; return; }
      autoDockToEnd();
    }, 0);
  }, {passive:true});
  home.addEventListener('touchcancel', function(){ touching = false; freezeScroll(false); }, {passive:true});
  home.addEventListener('wheel', function(){
    S.autoLocked = false;
    stopAutoAnim();
    freezeScroll(false);
    clearAuto();
  }, {passive:true});
  window.addEventListener('resize', rebuild);
  try{
    new MutationObserver(function(){
      if(!home.classList.contains('on')){
        if(S.on) exit();
        clearMasks();
      }
      syncHome3D();
    }).observe(home,{attributes:true,attributeFilter:['class']});
    var bodyLight = isLight();
    new MutationObserver(function(){
      var nowLight = isLight();
      /* body 上还有滚动状态类，只在深浅色真正切换时才重建 */
      if(nowLight === bodyLight) return;
      bodyLight = nowLight;
      if(home.classList.contains('on')){
        if(S.on) exit();
        S.ready = false;
        schedule();
      }
    }).observe(document.body,{attributes:true,attributeFilter:['class']});
  }catch(e){}
  setTimeout(function(){ if(S.on) return; S.ready=false; measure(); apply(); quietBlurVids(); syncHome3D(); }, 0);
  setTimeout(function(){ if(S.on) return; S.ready=false; measure(); apply(); quietBlurVids(); syncHome3D(); }, 300);
  setTimeout(function(){ if(S.on) return; S.ready=false; measure(); apply(); quietBlurVids(); syncHome3D(); }, 900);
  document.addEventListener('visibilitychange', syncCheck);
  try{
    if(window.IntersectionObserver && hero){
      new IntersectionObserver(function(){ syncHome3D(); }, { threshold:[0, 0.01] }).observe(hero);
    }
  }catch(e){}
  /* 已移除 1s 轮询，仅依赖事件驱动与首帧布局校正 */
})();


















