/* ================= 星瑞 · 主逻辑 ================= */
var CFG = {};
var BUSY = false;
var PEND = null;
var ASSERT = {};
var AWAY = null;    /* 一键离车串行队列 */
/* 模拟模式：按钮只播动画/本地反馈，不向车端下发原生指令 */
var SIM_MODE = (function(){ try{ return localStorage.getItem('xr_sim_mode') === '1'; }catch(e){ return false; } })();
try{ document.body.classList.toggle('sim-on', SIM_MODE); }catch(e){}
/* ================= P3 授权（卡密+VIN+Ed25519 票据）：未激活仅模拟演示，真实控车/蓝牙钥匙弹 #licDlg ================= */
var LIC = { state:'none', exp:0, grace:3, plan:'', feat:'', vin:'', cardKey:'', lastOnlineAt:0, cardId:'', envOk:true, hasTicket:false, needRenew:false, loading:false, _loadingAct:'', _wasOk:false, _bound:false, _restoreTriedAt:0 };
var LIC_CODE_MSG = {
  NOT_LICENSED:'当前功能需要激活授权',
  INVALID_CARD:'卡密格式不正确，应为 RSTAR-XXXX-XXXX-XXXX-XXXX',
  INVALID_VIN:'当前车辆 VIN 无效，请先登录车主账号并同步车辆',
  NETWORK:'无法连接授权服务器，请检查网络后重试',
  CARD_NOT_FOUND:'卡密不存在，请核对后重试',
  CARD_REVOKED:'该卡密已被吊销，无法使用',
  CARD_STATUS:'本机授权已失效，请重新激活卡密',
  VIN_MISMATCH:'该卡密已绑定其他车辆（一车一码），无法在本车使用',
  MAX_DEVICES:'授权设备数已达上限，请先在旧设备上解绑本机',
  DEVICE_COOLDOWN:'本机授权状态已变更，请重新激活卡密',
  TICKET_EXPIRED:'授权已失效，请重新激活',
  TICKET_INVALID:'票据无效，请重新激活',
  ENV_INVALID:'运行环境校验异常，请在官方版本中使用',
  NOT_BOUND:'本机授权已解除，请重新激活卡密',
  TICKET_REVOKED:'授权已失效，请重新激活卡密',
  NO_TICKET:'本机尚未激活授权',
  SERVER_ERROR:'授权服务器暂时不可用，请稍后重试'
};
function licReadCfg(){
  /* 优先实时读取原生票据状态（激活/解绑后立即生效）；只有原生桥不可用或返回异常时，才退回启动时缓存的 CFG。
     之前直接读 CFG.authState 会把刚激活成功的 active 覆盖回启动时的旧值 none，导致激活后仍显示未激活并弹回弹窗。 */
  try{
    if(window.Android && typeof Android.licStatus === 'function'){
      var j = JSON.parse(Android.licStatus());
      if(j && j.ok){ licApplyStatus(j); return LIC.state; }
    }
  }catch(eLive){}
  try{
    if(CFG){
      if(CFG.authState) LIC.state = String(CFG.authState);
      if(CFG.authExp !== undefined) LIC.exp = +CFG.authExp || 0;
      if(CFG.authGraceDays !== undefined) LIC.grace = +CFG.authGraceDays || 0;
    }
  }catch(e){}
  return LIC.state;
}
function licIsOk(){ return LIC.state === 'active' || LIC.state === 'grace'; }
function licApplyStatus(j){
  if(!j) return;
  LIC.state = String(j.state || j.authState || 'none');
  LIC.exp = +j.exp || 0;
  LIC.grace = (j.grace === undefined ? 3 : +j.grace);
  LIC.plan = j.plan || ''; LIC.feat = j.feat || ''; LIC.vin = j.vin || '';
  LIC.cardKey = j.cardKey || '';
  LIC.lastOnlineAt = +j.lastOnlineAt || 0; LIC.cardId = j.cardId || '';
  LIC.envOk = j.envOk !== false; LIC.hasTicket = !!j.hasTicket; LIC.needRenew = !!j.needRenew;
  /* 同步回 CFG，避免任何地方用启动时的旧 authState 覆盖刚刷新的状态 */
  try{
    if(CFG){ CFG.authState = LIC.state; CFG.authExp = LIC.exp; CFG.authGraceDays = LIC.grace; }
  }catch(eCF){}
}
function licStateText(st){
  switch(st){
    case 'active': return '已激活 · 真实模式可用';
    case 'grace': return '已激活 · 真实模式可用';
    case 'expired': return '授权已失效 · 仅模拟演示';
    case 'vin_mismatch': return '车辆不匹配 · 该车未授权';
    case 'env_invalid': return '运行环境异常';
    default: return '未激活 · 仅模拟演示模式';
  }
}
function licBadgeInfo(st){
  if(st === 'active') return ['已激活', 'ok'];
  if(st === 'active' || st === 'grace') return ['已激活', 'ok'];
  if(st === 'expired') return ['已失效', 'warn'];
  if(st === 'vin_mismatch') return ['VIN 不符', 'warn'];
  if(st === 'env_invalid') return ['环境异常', 'warn'];
  return ['未激活', ''];
}
function licPad2(n){ return (n < 10 ? '0' : '') + n; }
function licFmtDate(sec){
  if(!sec) return '—';
  var d = new Date(sec * 1000);
  return d.getFullYear() + '-' + licPad2(d.getMonth() + 1) + '-' + licPad2(d.getDate());
}
function licMaskVin(v){
  v = String(v || '');
  if(v.length < 8) return v || '—';
  return v.slice(0, 3) + '••••••' + v.slice(-4);
}
function licSetErr(msg, ok){
  var e = $('licErr'); if(!e) return;
  e.textContent = msg || '';
  e.className = 'lic-err' + (msg ? ' show' : '') + (ok ? ' ok' : '');
}
function syncSimBtn(){
  var sb = $('simBtn'); if(!sb) return;
  var on = !!(window.getSimMode && window.getSimMode());
  sb.classList.toggle('on', on);
  sb.setAttribute('aria-pressed', on ? 'true' : 'false');
  var lb = sb.querySelector('b'); if(lb) lb.textContent = on ? '模拟' : '真实';
}
function licPaintMeEntry(){
  var el = $('meLicSub');
  if(!el) return;
  var st = LIC.state;
  var ok = (st === 'active' || st === 'grace');
  el.classList.toggle('ok', ok);
  if(ok) el.textContent = '已激活';
  else if(st === 'expired') el.textContent = '已失效';
  else if(st === 'vin_mismatch') el.textContent = 'VIN 不符';
  else if(st === 'env_invalid') el.textContent = '环境异常';
  else el.textContent = '未激活';
}
function licPaintDlg(){
  var st = LIC.state;
  var bi = licBadgeInfo(st);
  var bd = $('licBadge'); if(bd){ bd.textContent = bi[0]; bd.className = 'lic-badge' + (bi[1] ? ' ' + bi[1] : ''); }
  var stx = $('licStateTxt'); if(stx){ stx.classList.toggle('ok', st === 'active' || st === 'grace'); }
  setT('licStateTxt', licStateText(st));
  setT('licSub', (st === 'active' || st === 'grace') ? '本机已激活 · 无需再次输入卡密' : '输入卡密，授权使用真实控车与蓝牙钥匙');
  setT('licKeyTxt', (st === 'active' || st === 'grace') ? (LIC.cardKey || '—') : '—');
  setT('licVinTxt', licMaskVin(LIC.vin || (CFG && CFG.vin) || ''));
  setT('licExpTxt', (st === 'active' || st === 'grace') ? '永久有效' : '—');
  var ab = $('licActivateBtn'); if(ab){ ab.disabled = !!LIC.loading; ab.textContent = (LIC.loading && LIC._loadingAct === 'activate') ? '正在激活…' : '立即激活'; }
  var ub = $('licUnbindBtn'); if(ub){ ub.disabled = !!LIC.loading || !LIC.hasTicket; ub.textContent = (LIC.loading && LIC._loadingAct === 'unbind') ? '正在解绑…' : '解绑本机'; }
  var tip = $('licTip');
  if(tip){
    if(st === 'active') tip.textContent = '本机已激活，真实控车、状态查询、行程与蓝牙钥匙均可用；卡密为永久授权，无需续期。';
    else if(st === 'grace') tip.textContent = '本机已激活，真实功能可用；卡密为永久授权，请保持联网以同步状态。';
    else if(st === 'expired') tip.textContent = '授权已失效：当前仅开放模拟演示模式。请输入有效卡密重新激活。';
    else if(st === 'vin_mismatch') tip.textContent = '当前登录车辆与该卡密绑定的 VIN 不一致（一车一码），真实功能已锁定。请切换到已绑定的车辆，或为新车辆购买卡密。';
    else if(st === 'env_invalid') tip.textContent = '应用完整性校验未通过，授权功能不可用。请安装官方签名版本。';
    else tip.textContent = '未激活时仅开放模拟演示：3D 车模、车漆内饰、场景与本地模拟控车均可体验；真实控车与蓝牙钥匙需输入卡密激活。';
  }
  licPaintMeEntry();
}
window.__licOpenDlg = function(reason){
  try{
    licReadCfg();
    var dlg = $('licDlg'); if(!dlg) return;
    if(reason && LIC_CODE_MSG[reason]) licSetErr(LIC_CODE_MSG[reason]);
    else licSetErr('');
    licPaintDlg();
    dlg.classList.add('on');
    /* 不自动聚焦输入框：避免键盘立刻顶起遮住“解绑本机”与底部说明 */
  }catch(e){}
};
window.__licCloseDlg = function(){
  var dlg = $('licDlg'); if(dlg) dlg.classList.remove('on');
  try{ var li = $('licInput'); if(li && document.activeElement === li) li.blur(); }catch(eC1){}
  /* 关弹窗时恢复原生玻璃底栏并清掉键盘占位 */
  try{ if(window.GlassNav && GlassNav.onKeyboard) GlassNav.onKeyboard(0); }catch(eC2){}
  try{ document.body.classList.remove('kbx'); }catch(eC3){}
  try{ document.documentElement.classList.remove('kb-open'); }catch(eC4){}
  try{ document.documentElement.style.setProperty('--kb', '0px'); }catch(eC5){}
};
window.__licCanReal = function(){
  licReadCfg();
  if(licIsOk()) return true;
  window.__licOpenDlg('NOT_LICENSED');
  try{ toast('真实控车需要激活授权'); }catch(e){}
  return false;
};
window.__licGateBle = function(){
  licReadCfg();
  if(licIsOk()) return true;
  window.__licOpenDlg('NOT_LICENSED');
  try{ toast('蓝牙钥匙需要激活授权'); }catch(e){}
  return false;
};
function licPaintBanner(){
  var el = $('licBanner'), tx = $('licBannerTx');
  if(!el || !tx) return;
  var st = LIC.state, now = Date.now();
  var show = false, txt = '', act = '';
  if(st === 'expired' || st === 'vin_mismatch'){
    txt = st === 'expired' ? '授权已失效 · 当前仅模拟演示，点击重新激活' : '该车未授权 · 当前仅模拟演示，点击激活';
    show = true; act = 'open';
  }
  el.hidden = !show;
  if(show){ tx.textContent = txt; el.setAttribute('data-act', act); }
}
function licRefresh(){
  try{
    if(window.Android && typeof Android.licStatus === 'function'){
      var j = JSON.parse(Android.licStatus());
      if(j && j.ok) licApplyStatus(j);
      else licReadCfg();
    } else licReadCfg();
  }catch(e){ licReadCfg(); }
  var ok = licIsOk();
  if(!ok){
    /* 未激活 / 被吊销 / 超宽限：自动退回模拟演示模式，并停掉蓝牙钥匙原生扫描/连接 */
    if(!SIM_MODE){ if(window.setSimMode) window.setSimMode(true); }
    else { try{ syncSimBtn(); }catch(eSB){} }
    try{ if(LIC._wasOk && window.Android && Android.btStop){ Android.btStop(); } }catch(eB){}
    /* 未激活且已有车辆 VIN：尝试用稳定设备号从云端恢复仍生效的绑定（卸载重装/重新登录免重新输卡密） */
    try{
      if(window.Android && typeof Android.licRestore === 'function'){
        var rv = String((CFG && CFG.vin) || '').replace(/[^A-Za-z0-9]/g, '').toUpperCase();
        var rt = Date.now();
        if(rv.length === 17 && (!LIC._restoreTriedAt || rt - LIC._restoreTriedAt > 15000)){
          LIC._restoreTriedAt = rt;
          Android.licRestore();
        }
      }
    }catch(eLR){}
  }
  LIC._wasOk = ok;
  licPaintDlg(); licPaintBanner();
  return LIC.state;
}
window.__licRefresh = licRefresh;
/* 回前台时原生会静默联网复核票据（renewIfNeeded），结果可能早于页面回调或先清票据后通知：
   延迟再刷一次本地状态，保证复核被服务端拒绝后界面能自动退回「未激活 · 仅模拟演示」 */
try{
  var _xrResumePrev = window.__xrResumeAll;
  window.__xrResumeAll = function(){
    try{ if(typeof _xrResumePrev === 'function') _xrResumePrev(); }catch(eRS1){}
    try{ setTimeout(function(){ try{ licRefresh(); }catch(eRS2){} }, 3200); }catch(eRS3){}
  };
}catch(eRS0){}
window.__licCb = function(jsonStr){
  var j = null;
  try{ j = (typeof jsonStr === 'string') ? JSON.parse(jsonStr) : jsonStr; }catch(e){}
  if(!j) return;
  if(LIC._actTimer){ try{ clearTimeout(LIC._actTimer); }catch(eT1){} LIC._actTimer = null; }
  if(LIC._unbindTimer){ try{ clearTimeout(LIC._unbindTimer); }catch(eT2){} LIC._unbindTimer = null; }
  LIC.loading = false; LIC._loadingAct = '';
  var act = j.action || '';
  if(j.ok){
    if(act === 'unbind'){
      try{ toast('已解绑本机 · 当前回到模拟演示模式'); }catch(e1){}
      licRefresh();
      window.__licCloseDlg && window.__licCloseDlg();
    } else if(j.silent){
      /* 回前台静默复核成功：只刷新状态，不弹 toast */
      licRefresh();
    } else {
      licRefresh();
      try{ toast(act === 'renew' ? '授权已续期' : '授权已激活 · 已切换到真实模式'); }catch(e2){}
      if(act === 'activate' || act === 'restore'){
        licSetErr('');
        window.__licCloseDlg && window.__licCloseDlg();
        if(licIsOk()) window.setSimMode(false);
        try{ syncSimBtn(); }catch(e3){}
      }
    }
  } else {
    var code = j.code || j.err || 'ERROR';
    var msg = LIC_CODE_MSG[code] || (code.indexOf('HTTP_') === 0 ? '授权服务器繁忙（' + code + '），请稍后重试' : ('操作失败（' + code + '）'));
    try{ licRefresh(); }catch(eRF){}
    licPaintDlg();
    if(!j.silent){
      licSetErr(msg);
      try{ toast(msg); }catch(e5){}
    } else if(j.cleared){
      /* 服务端判定本机授权已失效，本地票据已清除并退回模拟演示，提示一次 */
      try{ toast(msg); }catch(e6){}
    }
  }
  licPaintDlg(); licPaintBanner();
};
function licNormalizeInput(v){
  v = String(v || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
  if(v.indexOf('RSTAR') === 0) v = v.slice(5);
  v = v.slice(0, 16);
  if(!v) return '';
  var out = 'RSTAR';
  for(var i = 0; i < v.length; i += 4){ out += '-' + v.slice(i, i + 4); }
  return out;
}
function licBindDlg(){
  if(LIC._bound) return;
  var dlg = $('licDlg'); if(!dlg) return;
  LIC._bound = true;
  var c = $('licClose'); if(c) c.addEventListener('click', function(){ window.__licCloseDlg(); });
  dlg.addEventListener('click', function(e){ if(e.target === dlg) window.__licCloseDlg(); });
  var ml = $('meLic');
  if(ml) ml.addEventListener('click', function(){ try{ licReadCfg(); window.__licOpenDlg(); }catch(eML){} });
  var inp = $('licInput');
  /* 键盘弹起时收起原生液态玻璃底栏和网页底栏：玻璃条是原生悬浮窗，会压在键盘下方挡住退格/删除键 */
  function licKbBar(on){
    try{ if(window.GlassNav && GlassNav.onKeyboard) GlassNav.onKeyboard(on ? 1 : 0); }catch(eGB){}
    try{ if(on) document.body.classList.add('kbx'); else document.body.classList.remove('kbx'); }catch(eGB2){}
  }
  if(inp){
    // 输入过程中不改写输入框内容，避免打断中文输入法/移动光标；失焦或点激活时统一规范化
    inp.addEventListener('blur', function(){
      var nv = licNormalizeInput(inp.value);
      if(nv && nv !== inp.value) inp.value = nv;
      setTimeout(function(){
        try{ if(document.activeElement === inp) return; }catch(eBL){}
        licKbBar(false);
      }, 220);
    });
    // 聚焦即收起玻璃底栏，并把输入框滚到卡片可视区中间（卡片被键盘顶上去、限高后可滚动）
    inp.addEventListener('focus', function(){
      licKbBar(true);
      setTimeout(function(){
        try{ inp.scrollIntoView({ block:'center' }); }catch(eSC){ try{ inp.scrollIntoView(); }catch(eSC2){} }
      }, 320);
    });
    // 输入法完成组词后再做一次轻量清洗（只去掉空格/非法字符，不改大小写和连字符，避免打断输入）
    inp.addEventListener('compositionend', function(){
      try{
        var raw = inp.value || '';
        var clean = raw.replace(/[^A-Za-z0-9\-]/g, '');
        if(clean !== raw){ inp.value = clean; }
      }catch(eCE){}
    });
    // 回车直接提交激活
    inp.addEventListener('keydown', function(e){
      if(e && (e.key === 'Enter' || e.keyCode === 13)){
        try{ e.preventDefault(); if(ab) ab.click(); }catch(eKD){}
      }
    });
  }
  var ab = $('licActivateBtn');
  if(ab) ab.addEventListener('click', function(){
    if(LIC.loading) return;
    var key = licNormalizeInput(inp ? inp.value : '');
    if(!/^RSTAR(-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}){4}$/.test(key)){
      licSetErr('卡密格式应为 RSTAR-XXXX-XXXX-XXXX-XXXX（16 位，不含 I/O/0/1）');
      return;
    }
    if(!window.Android || typeof Android.licActivate !== 'function'){ licSetErr('当前版本不支持激活，请更新到最新版本'); return; }
    LIC.loading = true; LIC._loadingAct = 'activate'; licPaintDlg();
    licSetErr('正在连接授权服务器…', true);
    if(LIC._actTimer){ try{ clearTimeout(LIC._actTimer); }catch(eT0){} }
    try{ Android.licActivate(key); }
    catch(e){ LIC.loading = false; LIC._loadingAct = ''; licSetErr('调用激活接口失败'); licPaintDlg(); return; }
    LIC._actTimer = setTimeout(function(){ if(LIC.loading && LIC._loadingAct === 'activate'){ LIC.loading = false; LIC._loadingAct = ''; licPaintDlg(); licSetErr('激活超时，请检查网络后重试'); } }, 28000);
  });
  var ub = $('licUnbindBtn');
  if(ub) ub.addEventListener('click', function(){
    if(LIC.loading || !LIC.hasTicket) return;
    if(!window.Android || typeof Android.licUnbind !== 'function'){ licSetErr('当前版本不支持解绑'); return; }
    LIC.loading = true; LIC._loadingAct = 'unbind'; licPaintDlg();
    licSetErr('正在解绑本机…', true);
    if(LIC._unbindTimer){ try{ clearTimeout(LIC._unbindTimer); }catch(eU0){} }
    try{ Android.licUnbind(''); }
    catch(e){ LIC.loading = false; LIC._loadingAct = ''; licSetErr('调用解绑接口失败'); licPaintDlg(); return; }
    LIC._unbindTimer = setTimeout(function(){ if(LIC.loading && LIC._loadingAct === 'unbind'){ LIC.loading = false; LIC._loadingAct = ''; licPaintDlg(); licSetErr('解绑超时，请检查网络后重试'); } }, 28000);
  });
  var bn = $('licBannerBtn');
  if(bn) bn.addEventListener('click', function(){
    var el = $('licBanner'); var act = el ? el.getAttribute('data-act') : 'open';
    licReadCfg();
    if(act === 'renew' && window.Android && typeof Android.licRenew === 'function'){
      try{ toast('正在联网续期…'); Android.licRenew(); return; }catch(e){}
    }
    window.__licOpenDlg();
  });
}

function assertOf(k){
  var it = ASSERT[k];
  if(!it) return null;
  if(Date.now() > it.until){
    delete ASSERT[k];
    if(it.onFail){ try{ it.onFail(); }catch(e){} }
    return null;
  }
  return it.want;
}
function awayStep(){
  if(!AWAY) return;
  var i = AWAY.i;
  if(i >= 3){ awayEnd(true); return; }
  AWAY.i++;
  if(i === 0){
    awayLabel('正在关窗…');
    if(cmd('RWS', [{key:'rws', value:'all'}], 0, true) === false) awayEnd(false);
  } else if(i === 1){
    awayLabel('正在关空调…');
    ACON = false; AC_PEND = { want:false }; RAPID = '';
    if(cmd('RCE', [{key:'rce', value:String(PREFS.preTemp || 23)}], 60, true) === false) awayEnd(false);
  } else {
    awayLabel('正在锁车…');
    PEND = { kind:'lock', want:true, label:'车门' };
    ASSERT.lock = { want:true, until: Date.now() + 26000 };
    if(cmd('RDL', null, 0, false) === false) awayEnd(false);
  }
}
function awayLabel(t){
  var el = $('awayTx');
  if(el) el.textContent = t;
}
function awayEnd(ok){
  var b = $('awayBtn');
  if(AWAY && AWAY.t) clearTimeout(AWAY.t);
  AWAY = null;
  if(b){
    b.classList.remove('busy');
    b.classList.add(ok ? 'ok' : 'fail');
    setTimeout(function(){ b.classList.remove('ok','fail'); }, 1900);
  }
  awayLabel(ok ? '已离车' : '未完成');
  if(ok){
    toast('已离车 · 车窗已关、空调已关、车门已锁');
    try{ ctrlCarVideo('lock'); }catch(e){}
    playAct('lock');
  } else {
    toast('离车未完成，检查状态后重试');
  }
  try{ paintCtrl(); }catch(e){}
  setTimeout(function(){ awayLabel('关窗·关空调·锁车'); }, 2400);
}
function actAway(b){
  if(AWAY) return;
  var s = snap();
  if(!s.has && !SIM_MODE){ toast('暂无车辆状态，先刷新'); return; }
  if(SIM_MODE){
    var st = simState();
    WIN_KEYS.forEach(function(k){ st.clim[k] = '2'; });
    st.clim.preClimateActive = '0';
    ACON = false;
    RAPID = '';
    st.safe.doorLockStatusDriver = '1';
    btnBusy(b, null);
    try{ ctrlCarVideo('lock'); }catch(e){}
    playAct('lock');
    toast('模拟演示 · 未下发');
    setTimeout(function(){ try{ paintCtrl(); }catch(e){} }, 300);
    return;
  }
  AWAY = { i: 0, t: setTimeout(function(){ if(AWAY) awayEnd(false); }, 20000) };
  btnBusy(b, null);
  awayStep();
}
var LAST = null;
var ACON = false;
var AC_PEND = null;   /* 空调指令在途：true=正在开 */
var AC_TEMP_PEND = null; /* 温度指令在途：车端回传前保留本地乐观值 */
var AC_TEMP_LOCAL = false; /* 空调关闭时手动预选的温度，开启前不被车端旧状态覆盖 */
/* 极速模式标记：'' / 'cool18' / 'heat28'（车控页） / 'cool16' / 'heat30'（空调卡 MAX 键） */
var RAPID = '';
function acOnNow(){ var s = snap(); return !!(ACON || s.acOn); }
/* 空调开启沿用的最近设定：优先车端最近一次空调参数，其次本地预设，最后默认值 */
function acRecentTemp(){ var s = snap(); if(!isNaN(s.acTemp)) return s.acTemp; return PREFS.preTemp || 23; }
/* 座舱步进器当前显示值；空调关闭时允许先预选，开启后按这个值下发 */
function acCurrentTemp(){
  var cv = $('cabinTempVal');
  var n = cv ? parseInt(cv.textContent, 10) : NaN;
  if(n >= 16 && n <= 30) return n;
  if(PREFS.preTemp >= 16 && PREFS.preTemp <= 30) return PREFS.preTemp;
  return acRecentTemp();
}
function acRecentFan(){ var s = snap(); if(!isNaN(s.acFan)) return s.acFan; return PREFS.fan || 4; }
function acRecentDir(){ var s = snap(); return s.acDir || ''; }
/* 座舱温度数字优先显示车端回传的最后设定值；指令在途时保留本地乐观值 */
function syncCabinTempFromStatus(){
  var s = snap();
  if(!s || isNaN(s.acTemp)) return;
  if(AC_TEMP_PEND){
    if(Date.now() < AC_TEMP_PEND.until){
      if(s.acTemp === AC_TEMP_PEND.t) AC_TEMP_PEND = null;
      else return;
    } else {
      AC_TEMP_PEND = null;
    }
  }
  /* 空调关闭时用户已预选温度：车端旧温度不覆盖本地选择，等开启指令一起下发 */
  if(!acOnNow() && AC_TEMP_LOCAL){
    var localCv = $('cabinTempVal');
    if(localCv) localCv.textContent = String(PREFS.preTemp || s.acTemp);
    var localTv = $('acTempNum');
    if(localTv) localTv.textContent = String(PREFS.preTemp || s.acTemp);
    return;
  }
  if(PREFS.preTemp !== s.acTemp){
    PREFS.preTemp = s.acTemp;
    try{ savePrefs(); }catch(e){}
  }
  var cv = $('cabinTempVal');
  if(cv) cv.textContent = String(s.acTemp);
  var tv = $('acTempNum');
  if(tv) tv.textContent = String(s.acTemp);
}
/* 当前极速模式：运行期间靠 RAPID 精确记忆，重启后按温度+风量推断 */
function rapidNow(){
  if(!acOnNow()) return '';
  if(RAPID) return RAPID;
  var t = PREFS.preTemp || 23, f = PREFS.fan || 0;
  if(t === 18 && f === 7) return 'cool18';
  if(t === 28 && f === 5) return 'heat28';
  if(t === 16 && f === 7) return 'cool16';
  if(t === 30 && f === 7) return 'heat30';
  return '';
}
/* 极速制冷/制热第二下：用空调关闭指令收尾，动画反向 */
function rapidOff(b){
  ACON = false; RAPID = '';
  if(!SIM_MODE) AC_PEND = { want: false };
  else { var st = simState(); st.clim.preClimateActive = '0'; }
  try{ cmd('RCE', [{key:'rce', value: String(PREFS.preTemp || 23)}], 60, true); }catch(e){}
  playAct('ac-off');
  if(b){ try{ pillFlash(b); }catch(e){} }
  toast(SIM_MODE ? '模拟演示 · 未下发' : '空调已关闭');
  setTimeout(function(){ try{ paintCtrl(); }catch(e){} }, 260);
}
try{ window.__xrRapidNow = rapidNow; }catch(e){}
/* 车模动画：指令与动画由同一个动作函数触发，方向同源，不再读按钮文案 */
function playAct(name, mode){ try{ if(window.__xrPlayAct) window.__xrPlayAct(name, mode); }catch(e){} }
function fanRate(){
  var f = PREFS.fan || 4;
  f = Math.max(1, Math.min(7, f));
  return 0.64 + (f - 1) * 0.152;
}
var PREFS = {};

function $(id){ return document.getElementById(id); }
function setT(id, txt){ var e = $(id); if(e) e.textContent = txt; }
/* b770：续航数值从 0 递增到目标值（每次切到首页播放一次）；b830：轮询不再重置动画 */
var __rangeAnim = { raf: 0, cur: 0, last: NaN, introUntil: 0, pending: false };
function animateRangeTo(target){
  var el = $('hRangeQuick'); if(!el) return;
  var goal = (target === undefined || target === null || isNaN(target)) ? NaN : Math.max(0, Math.round(target));
  __rangeAnim.last = goal;
  cancelAnimationFrame(__rangeAnim.raf);
  if(isNaN(goal)){ el.textContent = '--'; __rangeAnim.cur = 0; return; }
  var from = 0, dur = 800, start = 0;
  function step(ts){
    if(!start) start = ts;
    var k = Math.min(1, (ts - start) / dur);
    var ease = 1 - Math.pow(1 - k, 3);
    __rangeAnim.cur = Math.round(from + (goal - from) * ease);
    el.textContent = String(__rangeAnim.cur);
    if(k < 1){ __rangeAnim.raf = requestAnimationFrame(step); }
    else { __rangeAnim.cur = goal; el.textContent = String(goal); }
  }
  __rangeAnim.raf = requestAnimationFrame(step);
}
/* 只在真正进入首页时播一次 0→续航；数据刷新走静态赋值，避免每次轮询都从 0 重来 */
function rangeIntro(){
  if(isNaN(__rangeAnim.last)) return;
  __rangeAnim.pending = false;
  __rangeAnim.introUntil = Date.now() + 900;
  animateRangeTo(__rangeAnim.last);
}
function setCls(id, cls){ var e = $(id); if(e) e.className = cls; }

function toast(msg, kind){
  var t = $('toast');
  if(!t) return;
  if(!kind){
    if(/失败|未|失效|拒绝|超时|异常/.test(msg)) kind = 'bad';
    else if(/已|成功|完成/.test(msg)) kind = 'ok';
  }
  t.textContent = msg;
  t.className = 'show' + (kind ? ' ' + kind : '');
  clearTimeout(t._h); t._h = setTimeout(function(){ t.className = ''; }, 2400);
}
function buzz(ms){
  if(Array.isArray(ms)){
    var at = 0, seq = ms;
    for(var i = 0; i < seq.length; i++){
      (function(delay, dur){
        if(dur > 0) setTimeout(function(){ buzz(dur); }, delay);
      })(at, seq[i]);
      at += seq[i];
    }
    return;
  }
  var d = Math.max(1, Math.min(120, ms || 10));
  try{
    if(window.Android && Android.vib){ Android.vib(d); return; }
  }catch(e){}
  try{ if(navigator.vibrate) navigator.vibrate(d); }catch(e2){}
}

/* ---------- 页面切换 ---------- */
function navState(){
  if(!window.__NAV__) window.__NAV__ = { stack: [], cur: '', quiet: false };
  return window.__NAV__;
}

function showPage(id){
  try{ window.__tabLockUntil = Date.now() + 220; }catch(e){}
  var ns = navState();
  if(!ns.quiet && ns.cur && ns.cur !== id){
    ns.stack.push(ns.cur);
    if(ns.stack.length > 12) ns.stack.shift();
  }
  ns.cur = id;
  var hv = document.getElementById('spinVid');
  if(hv){ if(id === 'pHome'){ try{ hv.play(); }catch(e){} } else { try{ hv.pause(); }catch(e){} } }
  var cv = document.getElementById('ctrlVid');
  if(cv && id !== 'pCtrl'){ try{ ctrlCarVideo('idle'); }catch(e){} }
  if(id !== 'pCtrl'){ try{ ctrlAcClean(); }catch(e){} }
  /* t36：离页到无车模页时，在 .page.on 切换前同步隐藏原生车模并清空 lastNativeRectSig */
  /* tcb20：首页→车控时原生先 resize 再渲染新姿态，会把首页 3/4 姿态旧帧残留约 80ms；进车控前同样先隐藏，走 230ms 统一显影 */
  var _fromHome = false;
  try{ var _hp = document.getElementById('pHome'); _fromHome = !!(_hp && _hp.classList.contains('on')); }catch(eFH){}
  if(id !== 'pHome' && (id !== 'pCtrl' || _fromHome)){
    try{
      if(window.__hideNative3dNow) window.__hideNative3dNow();
      else if(window.Car3d && typeof window.Car3d.setRect === 'function') window.Car3d.setRect(0, 0, 0, 0, false);
    }catch(eHide){}
  }
  document.querySelectorAll('.page').forEach(function(p){
    p.classList.toggle('on', p.id === id);
  });
  /* t36：先把目标页滚动归零，再计算 rect 喂给原生，避免旧 scrollTop 造成车模 y 轴二次跳变 */
  var PG = document.getElementById(id);
  if(PG){
    try{ PG.scrollTop = 0; }catch(e){}
    var box0 = PG.querySelector('.ac-body, .bt-c, .tdetail-body');
    if(box0){ try{ box0.scrollTop = 0; }catch(e1){} }
    /* 有些 WebView 需要等布局完成后再置一次（display:none → block 的同一帧） */
    requestAnimationFrame(function(){
      try{ if(PG.scrollTop) PG.scrollTop = 0; }catch(e2){}
    });
  }
  /* t36：删除绕过 lastNativeMode 缓存的重复 setCtrlMode，统一由 index __syncNative3dRectNow() 内部单次下发模式并紧跟正确 rect */
  try{ if(window.__syncNative3dRectNow) window.__syncNative3dRectNow(); }catch(e4){}
  /* b1138：续航滚动动画仅首次进首页播放，切 Tab 返回首页直接静态呈现，不再重播动画 */
  if(id === 'pHome'){
    if(!window.__xrRangeIntroPlayed){
      window.__xrRangeIntroPlayed = true;
      __rangeAnim.pending = true;
      rangeIntro();
    }
  } else { __rangeAnim.pending = false; cancelAnimationFrame(__rangeAnim.raf); }
  /* 隐藏页的 3D iframe 暂停渲染，避免后台 WebView 空转占 GPU / 内存 */
  try{
    /* 切到车控页时若 3D 尚未加载，立即懒加载（懒加载优先于开场后的预载） */
    if(id === 'pCtrl' && window.__loadCtrl){ try{ window.__loadCtrl(); }catch(e0){} }
    var vf3d = document.getElementById('car3dVid');
    var cf3d = document.getElementById('car3dCtrl');
    function _3dmsg(f, m){ try{ if(f && f.contentWindow) f.contentWindow.postMessage(m, '*'); }catch(e){} }
    _3dmsg(vf3d, { type: id === 'pHome' ? 'car3d-resume' : 'car3d-pause' });
    _3dmsg(cf3d, { type: id === 'pCtrl' ? 'car3d-resume' : 'car3d-pause' });
    if(id === 'pCtrl'){
      if(window.__armCtrlFallback){ try{ window.__armCtrlFallback(); }catch(e1){} }
      if(window.__xrPushTyre){ try{ window.__xrPushTyre(); }catch(e2){} }
    }
  }catch(e){}
  document.querySelectorAll('.tab').forEach(function(t){
    t.classList.toggle('on', t.dataset.tab === id);
  });
  document.body.classList.toggle('on-me', id === 'pMe');
  try{ layoutTabZones(); }catch(e){}
  setTimeout(function(){ try{ layoutTabZones(); }catch(e){} }, 160);
}
function layoutTabZones(){
  var bar = document.getElementById('tabbar'); if(!bar) return;
  var barRect = bar.getBoundingClientRect();
  var navTop = barRect.top;
  var plus = document.getElementById('navPlus');
  if(plus){
    var plusRect = plus.getBoundingClientRect();
    if(plusRect.height > 0) navTop = Math.min(navTop, plusRect.top);
  }
  if(barRect.height > 0 || (plus && plus.getBoundingClientRect().height > 0)){
    document.documentElement.style.setProperty('--tabbar-top', (window.innerHeight - navTop) + 'px');
  }
  var tabs = bar.querySelectorAll('.tab'); if(tabs.length < 3) return;
  var w = bar.clientWidth || 620;
  var pad = w * 0.0530, ws = w * 0.3723;
  var inW = w - pad * 2, rest = Math.max(0, (inW - ws) * 0.5);
  var cur = navState().cur, k = cur === 'pCtrl' ? 1 : (cur === 'pMe' ? 2 : 0);
  var a = [];
  for(var i=0;i<3;i++){
    if(i < k) a[i] = pad + rest * (i + 0.5);
    else if(i === k) a[i] = pad + rest * k + ws * 0.5;
    else a[i] = pad + rest * k + ws + rest * (i - k - 0.5);
  }
  window.__tabA = a;
  var c0 = (a[0] + a[1]) * 0.5, c1 = (a[1] + a[2]) * 0.5;
  tabs[0].style.setProperty('left','0px','important');
  tabs[0].style.setProperty('width',c0+'px','important');
  tabs[1].style.setProperty('left',c0+'px','important');
  tabs[1].style.setProperty('width',(c1-c0)+'px','important');
  tabs[2].style.setProperty('left',c1+'px','important');
  tabs[2].style.setProperty('width',(w-c1)+'px','important');
}
window.addEventListener('resize', function(){ try{ layoutTabZones(); }catch(e){} });
document.querySelectorAll('.tab').forEach(function(t){
  t.onclick = function(){ showPage(t.dataset.tab); };
});
(function(){
  var tb = document.getElementById('tabbar'); if(!tb || tb.__cap) return;
  tb.__cap = 1;
  function pickTab(x, a){
    var i = x < (a[0] + a[1]) * 0.5 ? 0 : (x < (a[1] + a[2]) * 0.5 ? 1 : 2);
    return i;
  }
  function goTab(i){
    var id = i === 0 ? 'pHome' : (i === 1 ? 'pCtrl' : 'pMe');
    try{ if(window.GlassNav && GlassNav.onTab) GlassNav.onTab(id); }catch(e){}
    showPage(id);
  }
  tb.addEventListener('touchend', function(e){
    var now = Date.now();
    var t = e.changedTouches && e.changedTouches[0];
    if(!t) return;
    if(window.__tgMoved || window.__tgMulti) return;
    if(window.__tgT0 && now - window.__tgT0 > 350) return;
    if(window.__tgScrollT && now - window.__tgScrollT < 250) return;
    if(now < (window.__tabLockUntil || 0)){ e.preventDefault(); window.__tgHandled = true; return; }
    var a = window.__tabA;
    if(!a || a.length < 3) return;
    var r = tb.getBoundingClientRect();
    if(t.clientY < r.top - 12 || t.clientY > r.bottom + 12) return;
    var i = pickTab(t.clientX - r.left, a);
    e.preventDefault(); window.__tgHandled = true;
    if((i === 0 && navState().cur === 'pHome') || (i === 1 && navState().cur === 'pCtrl') || (i === 2 && navState().cur === 'pMe')) return;
    goTab(i);
  }, {passive:false});
  tb.addEventListener('click', function(e){
    if(window.__tgHandled){ window.__tgHandled = false; e.preventDefault(); e.stopPropagation(); return; }
    var a = window.__tabA;
    if(!a || a.length < 3) return;
    var r = tb.getBoundingClientRect();
    var i = pickTab(e.clientX - r.left, a);
    e.preventDefault(); e.stopPropagation();
    if((i === 0 && navState().cur === 'pHome') || (i === 1 && navState().cur === 'pCtrl') || (i === 2 && navState().cur === 'pMe')) return;
    goTab(i);
  }, true);
})();
document.querySelectorAll('[data-go]').forEach(function(b){
  b.onclick = function(){ showPage(b.dataset.go); };
});
showPage('pHome');

/* ---------- 工具 ---------- */
function jwtExp(t){
  try{
    var p = t.split('.')[1].replace(/-/g,'+').replace(/_/g,'/');
    while(p.length % 4) p += '=';
    return JSON.parse(atob(p)).exp || 0;
  }catch(e){ return 0; }
}
function fmtPlate(p){
  if(!p) return '—';
  p = String(p).replace(/\s+/g,'');
  var m = p.match(/^(.{2})(.*)$/);
  return m ? m[1] + ' · ' + m[2] : p;
}

/* ---------- 偏好 ---------- */
function loadPrefs(){
  var d = { quickUnlock:1, care:1, preTemp:23, fan:4, fan7:1 };
  try{
    var s = JSON.parse(localStorage.getItem('prefs') || '{}');
    if(s && s.fan7 === undefined && s.fan !== undefined){
      var of = parseInt(s.fan, 10);
      s.fan = (of === 1 ? 1 : (of === 3 ? 7 : 4));
    }
    for(var k in d){ if(s[k] !== undefined) d[k] = s[k]; }
  }catch(e){}
  PREFS = d; paintPrefs();
}
function savePrefs(){
  try{ localStorage.setItem('prefs', JSON.stringify(PREFS)); }catch(e){}
  paintPrefs();
}
function paintPrefs(){
  var a = $('swLockV'), b = $('swCareV'), c = $('preTempV');
  if(a){ a.className = 'switch' + (PREFS.quickUnlock ? ' on' : ''); }
  if(b){ b.className = 'switch' + (PREFS.care ? ' on' : ''); }
  if(c){ c.textContent = PREFS.preTemp + '℃'; }
}
function bindPrefs(){
  var l = $('swLock');
  if(l) l.onclick = function(){
    PREFS.quickUnlock = PREFS.quickUnlock ? 0 : 1; savePrefs();
    toast(PREFS.quickUnlock ? '已开启一键解锁' : '已关闭一键解锁');
  };
  var c = $('swCare');
  if(c) c.onclick = function(){
    PREFS.care = PREFS.care ? 0 : 1; savePrefs();
    toast(PREFS.care ? '已开启保养提醒' : '已关闭保养提醒');
  };
  var t = $('swTemp');
  if(t) t.onclick = function(){
    PREFS.preTemp = PREFS.preTemp >= 26 ? 20 : PREFS.preTemp + 2; savePrefs();
    toast('空调预设 ' + PREFS.preTemp + '℃');
  };
}

/* ---------- 我的页 ---------- */
function maskPhone(p){
  p = String(p || '').replace(/\D/g, '');
  if(p.length < 7) return p || '未绑定手机号';
  return p.slice(0, 3) + '****' + p.slice(-4);
}
/* 车牌打码：保留省+字母与末 2 位，中间用 * 盖住（我的页用） */
function maskPlate(p){
  if(!p) return '—';
  var s = String(p).replace(/\s+/g, '').replace(/·/g, '').toUpperCase();
  if(s.length <= 5) return s;
  return s.slice(0, 3) + new Array(s.length - 4).join('*') + s.slice(-2);
}
/* --- 隐私脱敏（默认开启） --- */
function maskVin(v){
  var s = String(v || '').replace(/\s+/g, '').toUpperCase();
  if(!s) return '—';
  if(s.length <= 8) return s.slice(0, 2) + '****';
  return s.slice(0, 4) + '****' + s.slice(-4);
}
function maskId(v){
  var s = String(v || '');
  if(!s) return '—';
  if(s.length <= 6) return s.slice(0, 2) + '**';
  return s.slice(0, 6) + '**' + s.slice(-2);
}
function maskSensitiveJson(t){
  var s = String(t || '');
  s = s.replace(/"vin"\s*:\s*"([A-Za-z0-9]{8,20})"/g, function(_, v){ return '"vin":"' + maskVin(v) + '"'; });
  s = s.replace(/"plate(No)?"\s*:\s*"([^"]{5,12})"/g, function(_, k, v){ return '"plate' + (k || '') + '":"' + maskPlate(v) + '"'; });
  s = s.replace(/"userId"\s*:\s*"([A-Za-z0-9]{4,24})"/g, function(_, v){ return '"userId":"' + maskId(v) + '"'; });
  s = s.replace(/"deviceId"\s*:\s*"([A-Za-z0-9]{8,40})"/g, function(_, v){ return '"deviceId":"' + v.slice(0, 8) + '…"'; });
  s = s.replace(/"temId"\s*:\s*"([A-Za-z0-9]{8,40})"/g, function(_, v){ return '"temId":"' + v.slice(0, 4) + '…' + v.slice(-4) + '"'; });
  s = s.replace(/"(latitude|longitude)"\s*:\s*"?(-?\d+\.\d+)"?/g, function(_, k, v){ return '"' + k + '":"' + Number(v).toFixed(2) + '"'; });
  return s;
}

/* 退出登录 / 清除本机数据：把账号相关的内容一并清干净
   保留：外观主题、偏好设置、手机号打码开关、各通知开关（这些是本机偏好，不属于账号） */
var ACCOUNT_SP = ['token','userId','clientId','accToken','txCookie','vin','plate','series',
  'carName','phone','demo','autoAuth','autoCode','autoPhone',
  'vehModel','vehModelCode','vehColor','vehColorCode','vehEngine'];
function clearAccountData(){
  /* b1124 · 退出登录时同步断开蓝牙、停广播并清除本机旧账号的数字钥匙物料，避免换号串钥匙 */
  try{
    if(typeof Android !== 'undefined' && Android.dkble){
      Android.dkble('stopScan', '{}');
      Android.dkble('disconnect', '{}');
      Android.dkble('stopAdvertise', '{}');
    }
  }catch(eBle){}
  try{ if(typeof Android !== 'undefined' && Android.dk) Android.dk('wipe', ''); }catch(eDk){}
  try{ if(window.__xrResetBleAcct) window.__xrResetBleAcct(); }catch(eRst){}
  try{ if(typeof Android !== 'undefined' && Android.logoutClear) Android.logoutClear(); }catch(e){}
  for(var i = 0; i < ACCOUNT_SP.length; i++){
    try{ Android.set(ACCOUNT_SP[i], ''); }catch(e1){}
  }
  try{
    var keep = {};
    ['xr_theme','prefs','xr_phone_hide','car3dPaint','car3dMatte','car3dTrim','car3dScene','car3dView','car3dYaw','car3dPitch','xr_snap_home_v2','xr_snap_ctrl_v2'].forEach(function(k){ keep[k] = localStorage.getItem(k); });
    for(var j = 0; j < localStorage.length; j++){
      var kk = localStorage.key(j);
      if(kk && kk.indexOf('notify_') === 0) keep[kk] = localStorage.getItem(kk);
    }
    localStorage.clear();
    Object.keys(keep).forEach(function(k){
      if(keep[k] !== null && keep[k] !== undefined) localStorage.setItem(k, keep[k]);
    });
  }catch(e2){}
  window.XR_GUEST = false;
  CFG = {};
  try{ CFG = JSON.parse(Android.cfg()) || {}; }catch(e3){ CFG = {}; }
  CFG.token = ''; CFG.tokenState = 'no';
  LOC = { lat: null, lon: null };
  try{
    var lm = $('locMap'); if(lm) lm.classList.add('empty');
    var ll = document.querySelector('.loc-line'); if(ll) ll.classList.add('guest');
    setT('locV', '未连接车辆'); setT('locT', '登录后查看定位');
  }catch(e4){}
  try{ TripLog.renderCard(); }catch(e5){}
  try{ paintMe(); }catch(e6){}
}
var APP_VER = '1.0';
var APP_BUILD = '1.0';

var CMDNAME = { RDU:'解锁', RDL:'锁车', RTU:'后备箱', RWS:'车窗', RCE:'空调', RES:'发动机', RHL:'鸣笛闪灯' };

function relTime(t){
  var d = Date.now() - (+t || 0);
  if(!t || d < 0) return '';
  if(d < 60000) return '刚刚';
  if(d < 3600000) return Math.floor(d / 60000) + ' 分钟前';
  if(d < 86400000) return Math.floor(d / 3600000) + ' 小时前';
  if(d < 604800000) return Math.floor(d / 86400000) + ' 天前';
  var dt = new Date(+t);
  return (dt.getMonth() + 1) + ' 月 ' + dt.getDate() + ' 日';
}
function lastCmdObj(){
  try{ return JSON.parse(localStorage.getItem('lastCmd') || 'null'); }catch(e){ return null; }
}
function lsSize(){
  var n = 0;
  try{
    for(var i = 0; i < localStorage.length; i++){
      var k = localStorage.key(i);
      n += (k || '').length + (localStorage.getItem(k) || '').length;
    }
  }catch(e){}
  return n;
}
function cacheText(){
  var b = lsSize();
  if(b >= 1048576) return (b / 1048576).toFixed(1) + ' MB';
  if(b >= 1024) return Math.round(b / 1024) + ' KB';
  return b + ' B';
}
function row2(k, v){
  return '<div class="isrow"><span>' + k + '</span><s>' + v + '</s></div>';
}
function stObj(){ return (LAST && LAST.vehicleStatus) ? LAST.vehicleStatus : {}; }
/* 平台代号 → 中文车型名（可继续扩充）；未命中的代号直接显示原码，不做猜测 */
var SERIES_NAME = { 'FS11':'星瑞', 'SS11':'星瑞L', 'KX11':'星越L' };
var CW_ENGINE = { 'ICE':'燃油', 'EV':'纯电', 'PHEV':'插电混动', 'HEV':'油电混动', 'REEV':'增程' };
function vinYear(vin){
  var s = String(vin || '').trim().toUpperCase();
  if(s.length < 11) return '';
  var c = s.charAt(9);                       /* VIN 第 10 位 = 法规车型年款码 */
  if(c >= '1' && c <= '9') return 2000 + parseInt(c, 10);
  var m = {A:2010,B:2011,C:2012,D:2013,E:2014,F:2015,G:2016,H:2017,J:2018,K:2019,
           L:2020,M:2021,N:2022,P:2023,R:2024,S:2025,T:2026,V:2027,W:2028,X:2029,Y:2030};
  return m[c] || '';
}
function carBase(){
  var code = String((CFG && CFG.series) || '').trim();
  var key = code.split('-')[0].toUpperCase();
  var mapped = SERIES_NAME[key] || '';
  var vm = String((CFG && CFG.vehModel) || '').trim();
  /* 已知车系优先显示中文车系名（FS11→星瑞），云端完整销售名只作未知车系兜底 */
  if(mapped) return mapped;
  if(vm) return vm;
  return code || '星瑞';
}
/* 本机自定义车辆名称（留空就用云端车型名） */
function carNick(){
  try{ return String(localStorage.getItem('carNick') || '').trim(); }catch(e){ return ''; }
}
function carBaseShow(){ return carNick() || carBase(); }
function carTitle(){
  var t = carBaseShow();
  var col = vehColorName();
  if(col) return t + ' · ' + col;
  var y = modelYear(CFG && CFG.vin);
  return y ? (t + ' · ' + y + ' 款') : t;
}
/* VIN 第 10 位是法规车型年款；国内宣传口径普遍比它晚一年（编码 2022 → 23 款） */
function modelYear(vin){
  var y = vinYear(vin);
  return y ? (y + 1) : 0;
}
/* 首页车头那一行：年款在前（"23款星瑞 · 石青"），符合国内叫法 */
function homeCarName(){
  var y = modelYear(CFG && CFG.vin);
  var head = y ? ((y % 100) + '款') : '';
  var nm = carBaseShow();
  var col = vehColorName();
  return (head ? (head + nm) : nm) + (col ? (' · ' + col) : '');
}

/* ---------- 我的：头像（跟随车身色 / 自定义照片）/ 车主姓名 / 车辆名称 ---------- */
/* 车身色关键词 → 头像底色；识别不到就用品牌金兜底 */
var CAR_TONES = [
  { re:/石青|青绿|青色|松石|孔雀/, c:'linear-gradient(135deg,#A8E3D4,#2E8B7B)', t:'#06231E' },
  { re:/墨|玄|黑|夜/,            c:'linear-gradient(135deg,#5A6068,#15171A)', t:'#F3F5F8' },
  { re:/白|雪|珍珠/,             c:'linear-gradient(135deg,#F5F7FA,#C3CAD4)', t:'#151A21' },
  { re:/银|灰|钛/,               c:'linear-gradient(135deg,#DFE4EA,#8E97A3)', t:'#12161B' },
  { re:/红|赤|焰|丹|绯/,         c:'linear-gradient(135deg,#FFC9C9,#C8332F)', t:'#2B0508' },
  { re:/蓝|海|天青|星/,          c:'linear-gradient(135deg,#B7DBFF,#3C7FD6)', t:'#06182B' },
  { re:/绿|松|森|翡翠/,          c:'linear-gradient(135deg,#CBE9B4,#4C8B3F)', t:'#0F2608' },
  { re:/紫|罗兰/,                c:'linear-gradient(135deg,#D9CCFF,#6B4FD8)', t:'#160A33' },
  { re:/黄|金|香槟|琥珀/,        c:'linear-gradient(135deg,#FFE7A8,#E0A32A)', t:'#2A1B00' }
];
function lsGet(k, def){ try{ var v = localStorage.getItem(k); return (v === null || v === undefined) ? def : v; }catch(e){ return def; } }
function carTone(){
  var s = vehColorName() + ' ' + String((CFG && CFG.vehColorCode) || '');
  for(var i = 0; i < CAR_TONES.length; i++){ if(CAR_TONES[i].re.test(s)) return CAR_TONES[i]; }
  return { c:'linear-gradient(135deg,#8FEBDD,#3FD0BE)', t:'#0D0D0D' };
}
function avatarImg(){ return String(lsGet('xr_avatar_img', '') || ''); }
function applyAvatar(){
  var el = $('meAv'); if(!el) return;
  var img = avatarImg();
  var old = el.querySelector('.meaim');
  if(img){
    el.textContent = '';
    /* 用真实 <img> 铺满圆形区域，避免 background 简写被主题规则或解析差异吃掉 */
    el.style.setProperty('background', '#000', 'important');
    el.style.setProperty('position', 'relative', 'important');
    el.style.setProperty('overflow', 'hidden', 'important');
    el.style.setProperty('padding', '0', 'important');
    el.style.setProperty('color', 'transparent', 'important');
    var im = document.createElement('img');
    im.className = 'meaim';
    im.alt = '';
    im.src = img;
    im.style.cssText = 'position:absolute;left:0;top:0;width:100%;height:100%;'
      + 'object-fit:cover;object-position:center;display:block;border:0;';
    el.appendChild(im);
    return;
  }
  if(old && old.parentNode) old.parentNode.removeChild(old);
  var nm = String(lsGet('userName', '') || '').trim();
  var t = carTone();
  el.textContent = (nm || '车主').charAt(0) || '车';
  /* 线上有 body.light .mea{background:#fff !important} 这类规则，必须用内联 important 才压得住 */
  el.style.setProperty('background', t.c, 'important');
  el.style.setProperty('color', t.t, 'important');
}
function editAvatar(){
  var img = avatarImg();
  var ch = (String(lsGet('userName', '') || '').trim() || '车主').charAt(0);
  var t = carTone();
  var prev = img
    ? ('<div class="avprev" style="background:url(\'' + img + '\') center/cover no-repeat"></div>')
    : ('<div class="avprev" style="background:' + t.c + ';color:' + t.t + '">' + ch + '</div>');
  infoOpen('头像', img ? '当前：自定义照片' : ('跟随车身色 · ' + (vehColorName() || '默认')),
    prev
    + '<div class="isnote">没有照片时，头像底色自动取车身色（当前识别到「'
      + (vehColorName() || '未知') + '」），字取车主姓名的第一个字。'
      + '<br>照片只存本机，不上传。</div>'
    + '<div class="edbtns"><button class="edbtn" onclick="uploadAvatar()">从相册选照片</button></div>'
    + (img ? '<div class="edbtns"><button class="edbtn ghost" onclick="resetAvatar()">恢复跟随车身色</button></div>' : ''));
}
function uploadAvatar(){
  try{
    if(window.Android && Android.pickAvatar){ Android.pickAvatar(); return; }
  }catch(e){}
  toast('当前版本不支持选图');
}
/* ---- 头像裁切（前端预览框：任意方向拖动 + 双指缩放，确认后生成 480px 方图） ---- */
var AVG = { k:1, tx:0, ty:0, w0:0, h0:0, base:1, D:0, C:0, t0:null, k0:1, d0:0 };
/* 最小缩放：整张图刚好与裁切圈同宽同高（可以继续缩小到裁切框大小） */
function avMin(){ return (AVG.D && AVG.C) ? (AVG.C / AVG.D) : 0.68; }
function avClampK(v){ return Math.max(avMin(), Math.min(3.2, v)); }
/* free=true：拖拽中不夹取，允许任意方向；松手后再回弹到合法范围 */
function avRender(free){
  var img = $('acImg'); if(!img || !AVG.D) return;
  var wd = AVG.w0 * AVG.base, hd = AVG.h0 * AVG.base;
  if(!free){
    /* 边界按“圆形裁切圈直径”算，而不是整个预览框，四周留出的余量更大 */
    var mx = Math.max(0, (wd * AVG.k - AVG.C) / 2);
    var my = Math.max(0, (hd * AVG.k - AVG.C) / 2);
    AVG.tx = Math.max(-mx, Math.min(mx, AVG.tx));
    AVG.ty = Math.max(-my, Math.min(my, AVG.ty));
    img.style.transition = 'transform .24s cubic-bezier(.2,.9,.3,1)';
  } else {
    img.style.transition = 'none';
  }
  img.style.transform = 'translate(' + AVG.tx + 'px,' + AVG.ty + 'px) scale(' + AVG.k + ')';
}
function avClose(){
  var el = $('avCrop'); if(el && el.parentNode) el.parentNode.removeChild(el);
  AVG.w0 = 0; AVG.D = 0; AVG.C = 0; AVG.t0 = null;
  try{ document.body.classList.remove('kbx'); }catch(e){}
  try{ if(window.GlassNav && GlassNav.onKeyboard) GlassNav.onKeyboard(0); }catch(e){}
  try{ document.body.style.overflow = ''; }catch(e){}
}
function avatarCropCancel(){ avClose(); }
function avatarRepick(){ avClose(); setTimeout(uploadAvatar, 60); }
window.__avatarRaw = function(uri){
  if(!uri) return;
  avClose();
  var d = document.createElement('div');
  d.id = 'avCrop'; d.className = 'avcrop';
  d.innerHTML =
    '<div class="avcrop-wrap">'
    + '<div class="avcrop-hd">调整头像</div>'
    + '<div class="avcrop-tip">任意方向拖动 · 双指缩放 · 松手自动吸附</div>'
    + '<div class="avcrop-stage" id="acStage"><img id="acImg" alt=""><div class="ac-ring"></div></div>'
    + '<div class="avcrop-btns">'
    + '<button class="acb gh" onclick="avatarCropCancel()">取消</button>'
    + '<button class="acb gh" onclick="avatarRepick()">换一张</button>'
    + '<button class="acb gold" onclick="avatarCropDone()">使用</button>'
    + '</div></div>';
  document.body.appendChild(d);
  /* 裁切期间先把悬浮玻璃条撤掉，否则它会压在弹层下半屏 */
  try{ document.body.classList.add('kbx'); }catch(e){}
  try{ if(window.GlassNav && GlassNav.onKeyboard) GlassNav.onKeyboard(1); }catch(e){}
  var st = $('acStage'), img = $('acImg');
  if(!st || !img) return;
  var wrap = d.querySelector('.avcrop-wrap');
  var availW = 300;
  if(wrap){
    var pl = parseFloat(window.getComputedStyle(wrap).paddingLeft) || 0;
    var pr = parseFloat(window.getComputedStyle(wrap).paddingRight) || 0;
    availW = Math.max(180, wrap.clientWidth - pl - pr);
  }
  var availH = Math.max(180, window.innerHeight - 320);
  AVG.D = Math.min(availW, availH);
  AVG.C = AVG.D * 0.68;
  st.style.width = AVG.D + 'px'; st.style.height = AVG.D + 'px';
  img.onload = function(){
    AVG.w0 = img.naturalWidth || img.width;
    AVG.h0 = img.naturalHeight || img.height;
    /* 铺满预览框（任何方向拖都不会露出黑边），边界夹取按圆形裁切圈算 */
    AVG.base = Math.max(AVG.D / AVG.w0, AVG.D / AVG.h0);
    var wd = AVG.w0 * AVG.base, hd = AVG.h0 * AVG.base;
    img.style.width = wd + 'px'; img.style.height = hd + 'px';
    img.style.marginLeft = (-wd / 2) + 'px'; img.style.marginTop = (-hd / 2) + 'px';
    AVG.k = avClampK(1); AVG.tx = 0; AVG.ty = 0;
    avRender();
  };
  img.src = uri;

  function dist(a, b){
    var dx = a.clientX - b.clientX, dy = a.clientY - b.clientY;
    return Math.sqrt(dx * dx + dy * dy);
  }
  st.addEventListener('touchstart', function(e){
    if(e.touches.length === 2){
      AVG.k0 = AVG.k; AVG.d0 = dist(e.touches[0], e.touches[1]);
    } else if(e.touches.length === 1){
      AVG.t0 = { x:e.touches[0].clientX, y:e.touches[0].clientY, tx:AVG.tx, ty:AVG.ty, k:AVG.k };
    }
  }, { passive:true });
  st.addEventListener('touchmove', function(e){
    if(e.touches.length === 2 && AVG.d0 > 0){
      e.preventDefault();
      var dd = dist(e.touches[0], e.touches[1]);
      AVG.k = avClampK(AVG.k0 * dd / AVG.d0);
      avRender(true);
    } else if(e.touches.length === 1 && AVG.t0){
      e.preventDefault();
      AVG.tx = AVG.t0.tx + (e.touches[0].clientX - AVG.t0.x);
      AVG.ty = AVG.t0.ty + (e.touches[0].clientY - AVG.t0.y);
      avRender(true);
    }
  }, { passive:false });
  st.addEventListener('touchend', function(){
    AVG.t0 = null;
    AVG.k = avClampK(AVG.k);
    avRender();
  }, { passive:true });
  /* 桌面/模拟器也能拖（只绑一次，避免反复开窗叠加监听） */
  st.addEventListener('mousedown', function(e){
    AVG.t0 = { x:e.clientX, y:e.clientY, tx:AVG.tx, ty:AVG.ty, k:AVG.k };
    e.preventDefault();
  });
  if(!AVG.mb){
    AVG.mb = 1;
    document.addEventListener('mousemove', function(e){
      if(!AVG.t0 || !$('acStage')) return;
      AVG.tx = AVG.t0.tx + (e.clientX - AVG.t0.x);
      AVG.ty = AVG.t0.ty + (e.clientY - AVG.t0.y);
      avRender(true);
    });
    document.addEventListener('mouseup', function(){
      if(!$('acStage')) return;
      AVG.t0 = null; AVG.k = avClampK(AVG.k); avRender();
    });
  }
  st.addEventListener('wheel', function(e){
    e.preventDefault();
    AVG.k = avClampK(AVG.k - e.deltaY / 900);
    avRender();
  }, { passive:false });
};
function avatarCropDone(){
  var img = $('acImg');
  if(!img || !AVG.w0 || !AVG.C){ return; }
  var r = AVG.base * AVG.k;
  var src = AVG.C / r;
  var sx = AVG.w0 / 2 + (0 - AVG.C / 2 - AVG.tx) / r;
  var sy = AVG.h0 / 2 + (0 - AVG.C / 2 - AVG.ty) / r;
  sx = Math.max(0, Math.min(AVG.w0 - src, sx));
  sy = Math.max(0, Math.min(AVG.h0 - src, sy));
  var cv = document.createElement('canvas');
  cv.width = 480; cv.height = 480;
  var cx = cv.getContext('2d');
  cx.drawImage(img, sx, sy, src, src, 0, 0, 480, 480);
  var uri;
  try{ uri = cv.toDataURL('image/jpeg', 0.86); }
  catch(e){ toast('裁切失败'); return; }
  try{ localStorage.setItem('xr_avatar_img', uri); }
  catch(e){ toast('这张图太大 · 换一张'); return; }
  avClose();
  applyAvatar();
  try{
    var sh = $('infoSheet');
    if(sh && sh.classList.contains('on')) editAvatar();
  }catch(e){}
  toast('头像已更新', 'ok');
}
window.__avatarPick = function(uri){
  /* 老入口，兼容直接给成品图 */
  if(!uri) return;
  try{ localStorage.setItem('xr_avatar_img', uri); }
  catch(e){ toast('这张图太大 · 换一张小点的'); return; }
  applyAvatar(); infoClose(); toast('头像已更新', 'ok');
};
function resetAvatar(){
  try{ localStorage.removeItem('xr_avatar_img'); }catch(e){}
  applyAvatar(); infoClose(); toast('已恢复跟随车身色', 'ok');
}
function editName(){
  var cur = String(lsGet('userName', '') || '').replace(/"/g, '&quot;');
  infoOpen('车主姓名', '本机保存 · 不上传',
    '<input class="edinput" id="edName" maxlength="12" value="' + cur + '" placeholder="车主" autocomplete="off"/>'
    + '<div class="isnote">改完车主姓名，头像首字会跟着变。</div>'
    + '<div class="edbtns"><button class="edbtn ghost" onclick="infoClose()">取消</button>'
    + '<button class="edbtn" onclick="saveName()">保存</button></div>', 'edit');
  setTimeout(function(){ try{ var i = $('edName'); if(i){ i.focus(); i.select(); } }catch(e){} }, 160);
}
function saveName(){
  var i = $('edName'); var v = i ? String(i.value || '').trim() : '';
  try{ localStorage.setItem('userName', v); }catch(e){}
  applyAvatar(); paintMe(); infoClose(); toast('车主姓名已保存', 'ok');
}
function editCarName(){
  var cur = carNick().replace(/"/g, '&quot;');
  var ph = carBase();
  infoOpen('车辆名称', '只改本机显示名',
    '<input class="edinput" id="edCar" maxlength="14" value="' + cur + '" placeholder="' + ph + '" autocomplete="off"/>'
    + '<div class="isnote">留空则用云端车型名「' + ph + '」；年款与颜色不受影响。</div>'
    + '<div class="edbtns"><button class="edbtn ghost" onclick="infoClose()">取消</button>'
    + '<button class="edbtn" onclick="saveCarName()">保存</button></div>', 'edit');
  setTimeout(function(){ try{ var i = $('edCar'); if(i){ i.focus(); i.select(); } }catch(e){} }, 160);
}
function saveCarName(){
  var i = $('edCar'); var v = i ? String(i.value || '').trim() : '';
  try{
    if(v) localStorage.setItem('carNick', v); else localStorage.removeItem('carNick');
  }catch(e){}
  paintMe(); infoClose(); toast('车辆名称已更新', 'ok');
}
/* ---------- 绑定车牌：改用同款弹层（原来走原生 AlertDialog，风格不统一） ---------- */
var PLATE_RE = /^[京津沪渝冀豫云辽黑湘皖鲁新苏浙赣鄂桂甘晋蒙陕吉闽贵粤青藏川宁琼][A-Z][A-Z0-9]{5,6}$/;
function editPlate(){
  var cur = String((CFG && CFG.plate) || '').replace(/"/g, '&quot;');
  infoOpen('绑定车牌', '省份简称 + 字母 + 号码',
    '<input class="edinput" id="edPlate" maxlength="8" value="' + cur + '" placeholder="京A12345" autocomplete="off"/>'
    + '<div class="isnote">只用于本机显示与记录，不上传。示例：京A12345、沪AD12345（新能源 6 位）。</div>'
    + '<div class="edbtns"><button class="edbtn ghost" onclick="infoClose()">取消</button>'
    + '<button class="edbtn" onclick="savePlate()">保存</button></div>', 'edit');
  setTimeout(function(){ try{ var i = $('edPlate'); if(i){ i.focus(); i.select(); } }catch(e){} }, 160);
}
function savePlate(){
  var i = $('edPlate');
  var v = i ? String(i.value || '').toUpperCase().replace(/[^A-Z0-9\u4e00-\u9fa5]/g, '') : '';
  if(!PLATE_RE.test(v)){ toast('车牌格式不对 · 例：京A12345'); return; }
  CFG.plate = v;
  try{ if(window.Android && Android.set) Android.set('plate', v); }catch(e){}
  paintMe(); infoClose(); toast('车牌已更新', 'ok');
}
/* ---------- 键盘避让：输入框获得焦点时把弹层提到上半屏，并临时撤掉底部玻璃条 ---------- */
(function(){
  var tKb = null, tBar = null;
  function applyKb(on){
    var el = document.getElementById('infoSheet');
    if(el){ if(on) el.classList.add('kb'); else el.classList.remove('kb'); }
    /* 锁住页面滚动，避免 WebView 为了"露出输入框"再滚一次，形成二次跳动 */
    try{ document.body.style.overflow = on ? 'hidden' : ''; }catch(e0){}
  }
  function applyBar(on){
    /* on=true 表示“键盘在” → 撤掉玻璃条与 HTML 导航 */
    try{ if(window.GlassNav && GlassNav.onKeyboard) GlassNav.onKeyboard(on ? 1 : 0); }catch(e1){}
    try{
      if(on) document.body.classList.add('kbx');
      else document.body.classList.remove('kbx');
    }catch(e2){}
  }
  function avScrollInput(){
    try{
      var inp = document.querySelector('.edinput:focus');
      if(!inp) return;
      var box = inp.parentNode;
      while(box && box !== document.body){
        var st = window.getComputedStyle(box);
        if(/(auto|scroll)/.test(st.overflowY) && box.scrollHeight > box.clientHeight + 4) break;
        box = box.parentNode;
      }
      if(!box || box === document.body) return;
      var r = inp.getBoundingClientRect(), br = box.getBoundingClientRect();
      var over = r.bottom - (br.bottom - 12);
      if(over > 0) box.scrollTop += over;
      else if(r.top < br.top + 10) box.scrollTop -= (br.top + 10 - r.top);
    }catch(e){}
  }
  function kbOn(on){
    if(tKb) clearTimeout(tKb);
    if(tBar) clearTimeout(tBar);
    if(on){
      /* 弹层整体不再上移；只隐藏底部导航，再把输入框滚到弹层可视区内 */
      applyBar(true);
      applyKb(true);
      tKb = setTimeout(avScrollInput, 260);
    } else {
      applyKb(false);
      tBar = setTimeout(function(){ applyBar(false); }, 220);
    }
  }
  function isEd(t){
    return !!(t && t.className && String(t.className).indexOf('edinput') >= 0);
  }
  document.addEventListener('focusin', function(e){ if(isEd(e.target)) kbOn(true); }, true);
  document.addEventListener('focusout', function(e){
    if(isEd(e.target)) setTimeout(function(){ kbOn(false); }, 120);
  }, true);
  window.__kbHide = function(){ kbOn(false); };
})();
/* 配置代号 "FS11-A1(20TD-7DCT)" → 只取括号里的动力段，并统一成 2.0TD · 7DCT 这种写法 */
function vehPower(){
  var c = String((CFG && CFG.vehModelCode) || '');
  var m = c.match(/\(([^)]+)\)/);
  var p = m ? m[1] : '';
  if(!p) return '';
  return p.replace(/^20TD/i, '2.0TD').replace(/-/g, ' · ');
}
/* 云端给的是 "preface石青" 这种"英文前缀+中文色名"，把前缀剥掉 */
function vehColorName(){
  var c = String((CFG && CFG.vehColor) || '').trim();
  return c.replace(/^[A-Za-z\s]+/, '') || c;
}
function carInfoHtml(raw){
  var v = stObj(), b = v.basicVehicleStatus || {}, ad = v.additionalVehicleStatus || {};
  var m = ad.maintenanceStatus || {}, r = ad.runningStatus || {};
  var odo = num(m.odometer), dte = num(b.distanceToEmpty), dsv = num(m.distanceToService), fl = num(r.fuelLevel);
  var h = '';
  h += row2('车型', carBase());
  h += row2('配置', vehPower() || '—');
  h += row2('平台代号', String(CFG.series || '').split('(')[0] || '—');
  h += row2('年款', modelYear(CFG.vin) ? (modelYear(CFG.vin) + ' 款' + (vinYear(CFG.vin) ? ('（法规 ' + vinYear(CFG.vin) + '）') : '')) : '—');
  h += row2('颜色', vehColorName() ? (vehColorName() + (CFG.vehColorCode ? (' · ' + CFG.vehColorCode) : '')) : '—');
  h += row2('动力类型', CW_ENGINE[String(CFG.vehEngine || '').toUpperCase()] || CFG.vehEngine || '—');
  /* b1109 · 能力矩阵：MOLO 车辆详情把这四项摆在明面上，避免对不支持的功能做无效入口 */
  h += row2('TSP 协议通道', 'SNC');
  h += row2('数字钥匙代数', 'DK15 · 蓝牙近场');
  h += row2('近场能力', '蓝牙解闭锁 · PE 使能 · RPA');
  h += row2('本车不支持', '驻车拍照 · 外放电');
  h += row2('车牌', CFG.plate ? (raw ? CFG.plate : maskPlate(CFG.plate)) : '—');
  h += row2('VIN', raw ? (CFG.vin || '—') : maskVin(CFG.vin));
  h += row2('总里程', isNaN(odo) ? '--' : (comma(Math.round(odo)) + ' km'));
  h += row2('剩余续航', isNaN(dte) ? '--' : (Math.round(dte) + ' km'));
  h += row2('油量', isNaN(fl) ? '--' : ((fl <= 50.5 ? fl : fl / 100 * 50).toFixed(1) + ' L'));
  h += row2('距下次保养', isNaN(dsv) ? '--' : (comma(Math.round(dsv)) + ' km'));
  h += '<div class="isnote">数据由车云接口实时拉取，下拉首页可刷新。'
    + (CFG.ngDiag ? ('<br><span style="opacity:.72;font-size:.86em">' + (raw ? String(CFG.ngDiag) : maskSensitiveJson(String(CFG.ngDiag))).slice(0, 560) + '</span>') : '')
    + (CFG.ngKeys ? ('<br><a href="javascript:;" onclick="copyKeys()" style="color:inherit;opacity:.8;font-size:.9em;text-decoration:underline">车况字段明细 · 点此复制</a>') : '')
    + '<br><a href="javascript:;" onclick="copyVehRaw()" style="color:inherit;opacity:.8;font-size:.9em;text-decoration:underline">车辆档案原始数据 · 点此复制</a>'
    + '</div>';
  return h;
}

/* 复制云端车辆档案 + 车况的完整原始 JSON（用于确认有没有年款/配置/颜色字段） */
function copyVehRaw(){
  var t = '';
  try{ t = (window.Android && Android.vehRaw) ? String(Android.vehRaw()) : ''; }catch(e){}
  if(!t || t.length < 20){ toast('还没有原始数据 · 先到首页下拉刷新一次'); return; }
  t = maskSensitiveJson(t);
  try{
    var ta = document.createElement('textarea');
    ta.value = t;
    ta.style.position = 'fixed';
    ta.style.left = '-9999px';
    document.body.appendChild(ta);
    ta.select();
    ta.setSelectionRange(0, t.length);
    document.execCommand('copy');
    document.body.removeChild(ta);
    toast('已复制 ' + t.length + ' 字符 · 直接粘贴发我', 'ok');
  }catch(e2){ toast('复制失败，请重试'); }
}

function copyKeys(){
  var t = maskSensitiveJson((CFG && CFG.ngKeys) ? String(CFG.ngKeys) : '');
  if(!t){ toast('还没有字段明细 · 先下拉刷新一次'); return; }
  try{
    var ta = document.createElement('textarea');
    ta.value = t;
    ta.style.position = 'fixed';
    ta.style.left = '-9999px';
    document.body.appendChild(ta);
    ta.select();
    ta.setSelectionRange(0, t.length);
    document.execCommand('copy');
    document.body.removeChild(ta);
    toast('已复制 · 直接粘贴发我', 'ok');
  }catch(e){ toast('复制失败 · 可长按选中'); }
}
function maintHtml(){
  var v = stObj(), ad = v.additionalVehicleStatus || {}, m = ad.maintenanceStatus || {};
  var dsv = num(m.distanceToService), odo = num(m.odometer);
  var h = '';
  h += row2('总里程', isNaN(odo) ? '--' : (comma(Math.round(odo)) + ' km'));
  h += row2('距下次保养', isNaN(dsv) ? '--' : (comma(Math.round(dsv)) + ' km'));
  h += '<div class="isnote">' + (isNaN(dsv) ? '暂无保养数据，车辆上报后自动更新。'
      : (dsv <= 300 ? '已到保养周期，建议尽快预约 4S 店。' : '按当前里程估算，' + Math.round(dsv) + ' km 后进入保养周期。')) + '</div>';
  h += '<button class="isbtn" data-isact="cond">查看车况与保养里程</button>';
  return h;
}
function lastCmdHtml(){
  return cmdLogHtml();
}
function sosHtml(){
  return '<div class="isnote">发生事故或车辆无法行驶时：<br>1. 先确认人员安全，撤离到护栏外；<br>2. 有人员受伤或占道，拨打 122 报警；<br>3. 联系保险公司报案，留存现场照片；<br>4. 需要拖车时优先使用保险公司免费救援权益。</div>'
    + '<div class="isnote">本 App 未内置救援工单接口，不代下单。</div>';
}
function helpHtml(){
  return row2('当前版本', 'v' + APP_VER)
    + row2('连接状态', CFG.token ? (CFG.tokenState === 'bad' ? '凭据失效' : '已登录') : '未登录')
    + '<div class="isnote">遇到指令失败，先复制诊断信息再反馈，能定位大部分签名与凭据问题。</div>'
    + '<button class="isbtn" data-isact="copy">复制诊断信息</button>'
    + '<button class="isbtn" data-isact="cache">清除缓存后重试</button>';
}
function privacyHtml(){
  return '<div class="isnote">本机只保存登录令牌、手机号、VIN、车牌、主题偏好和最近的车辆状态缓存，全部存在应用私有目录，卸载即清除。</div>'
    + row2('登录令牌', '存本机，用于接口签名')
    + row2('车辆数据', '来自吉利车云接口')
    + row2('地址解析', '坐标发往 bigdatacloud 反查地点')
    + row2('界面脱敏', 'VIN / 车牌 / 设备号 / 账号 ID 默认打码')
    + row2('第三方统计', '无')
    + '<div class="isnote">不采集通讯录、短信与相册，也不向第三方上传行驶轨迹。</div>';
}
function aboutHtml(){
  return row2('版本', 'v' + APP_VER)
    + row2('接口', '整车 TSP 直连（HMAC 签名）')
    + row2('形态', '本地离线包，无第三方推送')
    + '<div class="isnote">本 App 为个人自用客户端，非吉利官方应用，数据版权归原服务方所有。</div>';
}

function paintMe(){
  var nm = $('meName');
  var saved = '';
  try{ saved = localStorage.getItem('userName') || ''; }catch(e){}
  if(nm){ nm.textContent = saved || '车主'; nm.onclick = editName; }
  applyAvatar();
  var avEl = $('meAv');
  if(avEl) avEl.onclick = function(ev){ if(ev){ try{ ev.stopPropagation(); }catch(e0){} } openMeEdit(); };
  var ph = $('mePhone');
  var pv = '';
  try{ pv = localStorage.getItem('phone') || ''; }catch(e){}
  if(ph) ph.textContent = pv ? maskPhone(pv) : '未绑定手机号';
  var pl = $('mePlate');
  if(pl){
    pl.textContent = CFG.plate ? maskPlate(CFG.plate) : '未绑定车牌 · 点此绑定';
    pl.onclick = function(e){
      try{ e.stopPropagation(); }catch(x){}
      editPlate();
    };
  }
  var se = $('meSeries');
  if(se){ se.textContent = carTitle(); se.onclick = editCarName; }
  var cmEl = $('carModel');
  if(cmEl && CFG.series) cmEl.textContent = homeCarName();
  var sb = $('meState');
  if(sb){
    var okTok = !!CFG.token && CFG.tokenState !== 'bad';
    sb.textContent = okTok ? '已连接' : (CFG.token ? '连接异常' : '未登录');
    sb.className = 'meb' + (okTok ? '' : ' bad');
  }
  var thm = 'auto';
  try{ var vth = localStorage.getItem('xr_theme'); thm = (vth === 'light' || vth === 'dark' || vth === 'auto') ? vth : 'auto'; }catch(e0){}
  setT('meThemeSub', thm === 'light' ? '浅色' : (thm === 'auto' ? '跟随系统' : '深色'));
  var seg = $('themeSeg');
  if(seg){
    var its = seg.querySelectorAll('i');
    for(var ii = 0; ii < its.length; ii++){
      its[ii].className = (its[ii].getAttribute('data-m') === thm) ? 'on' : '';
    }
  }
  setT('meVerSub', 'v' + APP_VER);
  try{ licPaintMeEntry(); }catch(eLicMe){}
  setT('meCacheSub', cacheText());
  var lc = lastCmdObj();
  setT('meLastSub', lc ? (relTime(lc.at) + ' · ' + (lc.ok ? '成功' : '失败')) : '--');
  try{
    var tl = TripLog.list(), tn = 0, tw = 0, ws = Date.now() - 7 * 86400000;
    if(tl && tl.length){
      tn = tl.length;
      for(var ti = 0; ti < tl.length; ti++){ if(+tl[ti].s >= ws) tw += (+tl[ti].km || 0); }
      tw = Math.round(tw * 10) / 10;
    }
    setT('meTripSub', tn ? (tn + ' 段 · 近 7 天 ' + tw + ' km') : '--');
  }catch(e7){}
}
function openMeEdit(){
  var nmv = String(lsGet('userName', '') || '').replace(/"/g, '&quot;');
  var plv = String((CFG && CFG.plate) || '').replace(/"/g, '&quot;');
  var cnv = String(carNick() || '').replace(/"/g, '&quot;');
  var cnb = String(carBase() || '').replace(/"/g, '&quot;');
  var img = avatarImg();
  var ch = (String(lsGet('userName', '') || '').trim() || '车主').charAt(0);
  var t = carTone();
  var av = img
    ? ('<div class="meedav"><img src="' + img + '" alt=""></div>')
    : ('<div class="meedav" style="background:' + t.c + ';color:' + t.t + '">' + ch + '</div>');
  infoOpen('编辑资料', '本机保存 · 不上传',
    '<div class="meedhd">' + av
      + '<div class="mtxt"><b>头像</b><s>' + (img ? '当前：自定义照片' : '跟随车身色 · ' + (vehColorName() || '默认')) + '</s></div>'
      + '<button class="edbtn ghost meedbtn" onclick="editAvatar()">更换</button>'
    + '</div>'
    + '<label class="mel"><b>车主姓名</b><input class="edinput" id="edName2" maxlength="12" value="' + nmv + '" placeholder="车主" autocomplete="off"/></label>'
    + '<label class="mel"><b>车牌</b><input class="edinput" id="edPlate2" maxlength="8" value="' + plv + '" placeholder="京A12345" autocomplete="off"/></label>'
    + '<label class="mel"><b>车辆名称</b><input class="edinput" id="edCar2" maxlength="14" value="' + cnv + '" placeholder="' + cnb + '" autocomplete="off"/></label>'
    + '<div class="isnote">头像与名称只影响本机显示；车牌用于本机记录，不上传。</div>'
    + '<div class="edbtns"><button class="edbtn ghost" onclick="infoClose()">取消</button>'
    + '<button class="edbtn" onclick="saveMeEdit()">保存</button></div>', 'edit');
}
function saveMeEdit(){
  var n = $('edName2'), p = $('edPlate2'), c = $('edCar2');
  var nv = n ? String(n.value || '').trim() : '';
  var pv = p ? String(p.value || '').toUpperCase().replace(/[^A-Z0-9\u4e00-\u9fa5]/g, '') : '';
  var cv = c ? String(c.value || '').trim() : '';
  if(pv && !PLATE_RE.test(pv)){ toast('车牌格式不对 · 例：京A12345'); return; }
  var oldPlate = String((CFG && CFG.plate) || '');
  try{ localStorage.setItem('userName', nv); }catch(e){}
  try{ if(cv) localStorage.setItem('carNick', cv); else localStorage.removeItem('carNick'); }catch(e){}
  CFG.plate = pv;
  if(pv !== oldPlate){
    try{ if(window.Android && Android.set) Android.set('plate', pv); }catch(e){}
  }
  applyAvatar(); paintMe(); infoClose(); toast('资料已更新', 'ok');
}
function bindMe(){
  var ic = $('isClose'); if(ic) ic.onclick = infoClose;
  var im = $('isMask'); if(im) im.onclick = infoClose;

  var ib = $('isBody');
  if(ib){
    ib.onclick = function(ev){
      var t = ev.target;
      while(t && t !== ib && !(t.dataset && t.dataset.isact)) t = t.parentNode;
      if(!t || t === ib) return;
      var a = t.dataset.isact;
      if(a === 'cond'){ infoClose(); showPage('pMe'); setTimeout(function(){ var cw=document.getElementById('pCond'); if(cw){ try{ cw.scrollIntoView({behavior:'smooth',block:'start'}); }catch(e){} } }, 160); }
      else if(a === 'log'){ infoClose(); try{ TripLog.openSheet(); }catch(e0){ toast('行程数据还在加载'); } }
      else if(a === 'copy'){ copyDiag(); }
      else if(a === 'cache'){ infoClose(); clearCache(); }
    };
  }

  var mc = $('meCar');
  if(mc) mc.onclick = function(){ infoOpen('车辆详情', CFG.vin ? ('尾号 ' + String(CFG.vin).slice(-4)) : '', carInfoHtml(true)); };
  var mcard = $('meCard'), mdrop = $('meDrop'), minfo = $('meInfo');
  if(mcard && mdrop && minfo){
    window.meCardToggle = mcard.onclick = function(ev){
      if(ev && ev.target && ev.target.closest && (ev.target.closest('.isnote') || ev.target.closest('.meacts'))) return;
      var on = mdrop.classList.contains('open');
      if(on){
        mdrop.classList.remove('open'); mcard.classList.remove('open');
        return;
      }
      var phRaw = ''; try{ phRaw = localStorage.getItem('phone') || ''; }catch(e0){}
      minfo.innerHTML = row2('手机号', phRaw || '未绑定手机号') + carInfoHtml(true);
      var dg = minfo.querySelector('.isnote span[style*="opacity"]');
      if(dg){ var dnode = dg.parentNode; if(dnode && dnode.parentNode) dnode.parentNode.removeChild(dnode); }
      mdrop.classList.add('open'); mcard.classList.add('open');
    };
  }
  var vm = $('vMerge'), vd = $('vDrop');
  if(vm && vd){
    vm.onclick = function(){
      var on = vd.classList.contains('open');
      if(on){ vd.classList.remove('open'); vm.classList.remove('open'); }
      else { vd.classList.add('open'); vm.classList.add('open'); }
    };
  }
  var mt = $('meTrip');
  if(mt) mt.onclick = function(){ try{ TripLog.openSheet(); }catch(e0){ toast('行程数据还在加载'); } };
  var ml = $('meLast');
  if(ml) ml.onclick = function(){ infoOpen('最近操作', '', lastCmdHtml()); };
  var ma = $('meMaint');
  if(ma) ma.onclick = function(){ infoOpen('保养提醒', '', maintHtml()); };
  var ms = $('meSos');
  if(ms) ms.onclick = function(){ infoOpen('道路救援', '安全优先', sosHtml()); };
  var mh = $('meHelp');
  if(mh) mh.onclick = function(){ infoOpen('帮助与反馈', '', helpHtml()); };
  var mp = $('mePrivacy');
  if(mp) mp.onclick = function(){ infoOpen('隐私与协议', '', privacyHtml()); };
  var mu = $('meUnit');
  if(mu) mu.onclick = function(){ infoOpen('单位', 'km · L', '<div class="isnote">距离用公里，油量与油耗用升、L/100km。本版本不提供英里、加仑切换。</div>'); };
  var mca = $('meCache');
  if(mca) mca.onclick = function(){ clearCache(); };
  var about = $('meAbout');
  if(about) about.onclick = function(){ infoOpen('关于', 'v' + APP_VER, aboutHtml()); };
  var th = $('meTheme');
  if(th) th.addEventListener('click', function(){ setTimeout(paintMe, 40); });
  var lo = $('btnLogout');
  if(lo) lo.onclick = function(){
    confirmSheet('退出登录', '将清除本机保存的全部账号数据：令牌、车辆绑定、手机号、行程记录、位置与地址缓存。\n下次需用手机号验证码重新登录。',
      '退出登录', function(){
        clearAccountData();
        toast('已退出登录');
        openSetup();
      });
  };
  var rf = $('cfRetry');
  if(rf) rf.onclick = function(){ openSetup(); };
  paintMe();
}

/* ---------- 信息弹层 ---------- */
function infoOpen(title, sub, bodyHtml, mode){
  var el = $('infoSheet');
  if(!el) return;
  setT('isTitle', title || '详情');
  setT('isSub', sub || '');
  var b = $('isBody');
  if(b) b.innerHTML = bodyHtml || '';
  if(mode === 'edit') el.classList.add('edit'); else el.classList.remove('edit');
  el.classList.add('on');
  el.setAttribute('aria-hidden', 'false');
}
function infoClose(){
  var el = $('infoSheet');
  if(!el) return;
  el.classList.remove('on');
  el.classList.remove('kb');
  el.classList.remove('edit');
  el.setAttribute('aria-hidden', 'true');
}
function copyDiag(){
  var txt = 'R星车控 v' + APP_VER + ' | VIN ' + maskVin(CFG.vin)
    + ' | token ' + (CFG.token ? (CFG.tokenState === 'bad' ? 'bad' : 'ok') : 'none')
    + ' | cache ' + cacheText() + ' | ' + navigator.userAgent;
  var ok = false;
  try{
    var ta = document.createElement('textarea');
    ta.value = txt;
    ta.style.position = 'fixed';
    ta.style.left = '-9999px';
    document.body.appendChild(ta);
    ta.select();
    ok = document.execCommand('copy');
    document.body.removeChild(ta);
  }catch(e){}
  toast(ok ? '诊断信息已复制' : '复制失败，请截图反馈');
}
function clearCache(){
  confirmSheet('清除缓存', '清除本机缓存的车辆状态与行程数据，登录状态和外观设置保留。',
    '清除', function(){
      var keep = {};
      try{
        ['token', 'phone', 'userName', 'xr_theme', 'preTemp', 'car3dPaint', 'car3dMatte', 'car3dTrim', 'car3dScene', 'car3dView', 'car3dYaw', 'car3dPitch'].forEach(function(k){ keep[k] = localStorage.getItem(k); });
        localStorage.clear();
        Object.keys(keep).forEach(function(k){
          if(keep[k] !== null && keep[k] !== undefined) localStorage.setItem(k, keep[k]);
        });
      }catch(e){}
      paintMe();
      toast('缓存已清除');
    });
}

/* ---------- 底部确认弹层 ---------- */
var SH_OK = null;
function confirmSheet(t, d, okTxt, onOk){
  var sh = $('sheet');
  if(!sh) return;
  /* 弹层出现时先清掉按钮上的按下/待发高亮，任何「生效」式动效都留到点「下发」之后 */
  try{
    var glow = document.querySelectorAll('.armed,.pressing,.okflash,.failflash');
    for(var i = 0; i < glow.length; i++){ glow[i].classList.remove('armed','pressing','okflash','failflash'); }
  }catch(e){}
  setT('shT', t);
  setT('shD', d);
  var ok = $('shOk');
  if(ok && okTxt) ok.textContent = okTxt;
  /* 模拟模式下的「下发」只是本地演示，主按钮改橙色，避免误认成真实下发 */
  try{ sh.classList.toggle('simok', !!(typeof SIM_MODE !== 'undefined' && SIM_MODE && okTxt === '下发')); }catch(e1){}
  SH_OK = onOk || null;
  /* 二次确认必须压在当前所有弹层之上：钥匙设置面板 #dkSheet 的层级是 130，
     固定写 96 会让「删除钥匙」等确认框被面板盖住。这里取当前可见弹层的最高层级再抬 2。 */
  var zTop = 96;
  try{
    var nodes = document.querySelectorAll('body *');
    for(var zi = 0; zi < nodes.length; zi++){
      var el = nodes[zi];
      if(!el || el === sh || !el.nodeType || el.nodeType !== 1) continue;
      var cs = window.getComputedStyle ? getComputedStyle(el) : null;
      if(!cs) continue;
      if(cs.position !== 'fixed' && cs.position !== 'absolute') continue;
      if(cs.display === 'none' || cs.visibility === 'hidden') continue;
      if(parseFloat(cs.opacity) === 0) continue;
      var z = parseInt(cs.zIndex, 10);
      if(!isNaN(z) && z > zTop) zTop = z;
    }
  }catch(e2){}
  sh.style.zIndex = String(zTop + 2);
  var dd = $('shD');
  if(dd) dd.style.whiteSpace = 'pre-line';
  sh.classList.remove('off');
}
function closeSheet(){
  var sh = $('sheet');
  if(sh) sh.classList.add('off');
  SH_OK = null;
}
(function(){
  var c = $('shCancel');
  if(c) c.onclick = closeSheet;
  var o = $('shOk');
  if(o) o.onclick = function(){ var f = SH_OK; closeSheet(); if(f){ window.__cmdLockUntil = Date.now() + 900; f(); } };
  var sh = $('sheet');
  if(sh) sh.onclick = function(e){ if(e.target === sh) closeSheet(); };
})();

/* ---------- 车控指令二次确认 ---------- */
function askCmdFor(id, b, fn){
  var s = snap();
  var asL = assertOf('lock'), curLock = (asL !== null) ? asL : s.locked;
  var asE = assertOf('engine'), curEng = (asE !== null) ? asE : s.engine;
  var asW = assertOf('win'), curWinOpen = (asW !== null) ? asW : !s.winShut;
  var asT = assertOf('trunk'), curTrunk = (asT !== null) ? asT : (s.has && s.trunk);
  var t = '确认下发指令？', d = '确认后向车辆下发远程指令。';
  if(id === 'tLock'){
    t = curLock ? '确认解锁车门？' : '确认锁车？';
    d = curLock ? '车门会解锁，车辆进入可开启状态。' : '车门会上锁，请确认钥匙与人员不在车内。';
  } else if(id === 'tWin'){
    t = curWinOpen ? '确认关闭全部车窗？' : '确认微开车窗？';
    d = curWinOpen ? '四个车窗将全部升起关闭。' : '四个车窗各留一条缝通风。';
  } else if(id === 'tTrunk'){
    t = curTrunk ? '确认关闭后备箱？' : '确认开启后备箱？';
    d = curTrunk ? '后备箱将执行关闭动作。' : '后备箱会开启，请确认车后无人无物。';
  } else if(id === 'tAc'){
    t = acOnNow() ? '确认关闭空调？' : '确认开启空调？';
    d = acOnNow() ? '空调与压缩机将停止。' : ('空调将按当前设定 ' + acCurrentTemp() + '℃ 启动。');
  } else if(id === 'tStart'){
    t = curEng ? '确认熄火？' : '确认启动发动机？';
    d = curEng ? '熄火需要车辆处于 P 挡，否则车端会拒绝。' : '启动前请确认车辆周围无人、档位在 P。';
  } else if(id === 'tFind'){
    t = '确认鸣笛闪灯？';
    d = '车辆会鸣笛并双闪约 6 秒。';
  } else {
    var ms = /^seat(Heat|Vent)(FL|FR|RL|RR)$/.exec(id);
    if(ms){
      var sk = (ms[1] === 'Heat') ? 'heat' : 'vent';
      var ss = ms[2], sm = SEAT_META[ss] || { label:ss };
      var onNow = seatOn(ss, sk);
      var fnLabel = (sk === 'heat') ? '座椅加热' : '座椅通风';
      t = '确认' + (onNow ? '关闭' : '开启') + sm.label + fnLabel + '？';
      d = onNow ? '确认后向车辆下发远程指令。' : ('将开启' + sm.label + fnLabel + '；同一座椅的' + (sk === 'heat' ? '通风' : '加热') + '会自动关闭。');
    }
  }
  confirmSheet(t, d, '下发', function(){ try{ fn(b); }catch(e){} });
}

/* ---------- 进度 / 状态文案 ---------- */
var BAR_RUN = null;
function cmdState(txt, pct, running){
  setT('cmdStatus', txt);
  var box = $('cmdBarBox');
  if(box) box.classList.add('on');
  var bar = $('cmdBar');
  if(!bar) return;
  bar.style.width = pct + '%';
  if(running && !BAR_RUN){
    var p = pct || 0;
    BAR_RUN = setInterval(function(){
      p += 2.4; if(p > 92) p = 92;
      bar.style.width = p.toFixed(1) + '%';
    }, 260);
  } else if(!running && BAR_RUN){
    clearInterval(BAR_RUN); BAR_RUN = null;
  }
}
function cmdIdle(){
  var box = $('cmdBarBox');
  if(box) box.classList.remove('on');
}


/* ---------- 车辆状态快照 ---------- */
var WIN_KEYS = ['winStatusDriver','winStatusPassenger','winStatusDriverRear','winStatusPassengerRear'];
function snap(){
  /* 模拟模式首屏还没有车况骨架时先补一份，避免第一次点击把"已关"读成"未关" */
  if(SIM_MODE && !(LAST && LAST.vehicleStatus)){ try{ simState(); }catch(e){} }
  var v = ((LAST || {}).vehicleStatus) || {};
  var basic = v.basicVehicleStatus || {};
  var add = v.additionalVehicleStatus || {};
  var safe = add.drivingSafetyStatus || {};
  var clim = add.climateStatus || {};
  var has = !!(v.basicVehicleStatus || add.drivingSafetyStatus);
  function pick(keys){ for(var i=0;i<keys.length;i++){ var x = clim[keys[i]]; if(x !== undefined && x !== null && x !== '') return x; } return undefined; }
  /* 车端最近一次空调设定（兼容多套字段名）；取不到由上层回退本地预设 */
  var rawTemp = num(pick(['setTemp','targetTemp','airTemp','setTemperature','desiredTemp','targetTemperature','acTemp','setTemperatureValue']));
  var acTemp = (rawTemp >= 16 && rawTemp <= 30) ? Math.round(rawTemp) : NaN;
  var rawFan = num(pick(['fanSpeed','airVolume','fanLevel','airFan','fan','blowerLevel','blowerSpeed']));
  var acFan = (rawFan >= 1 && rawFan <= 7) ? Math.round(rawFan) : NaN;
  var acDir = pick(['windMode','airMode','windDirection','airDirection','blowMode','windDir','airDir']);
  return {
    has: has,
    locked: safe.doorLockStatusDriver === '1',
    winShut: WIN_KEYS.every(function(k){ return clim[k] === '2'; }),
    winN: WIN_KEYS.filter(function(k){ return clim[k] && clim[k] !== '2'; }).length,
    trunk: safe.trunkOpenStatus === '1',
    engine: basic.engineStatus === 'engine_on',
    acOn: (function(pv){ return pv === true || pv === 'true' || pv === '1' || pv === 1; })(clim.preClimateActive),
    inner: num(clim.interiorTemp),
    outer: num(clim.exteriorTemp),
    acTemp: acTemp, acFan: acFan, acDir: acDir
  };
}

/* 模拟模式：本地读写车况骨架（无车端数据时先造最小结构，便于本地翻转演示） */
function simState(){
  if(!LAST) LAST = {};
  if(!LAST.vehicleStatus) LAST.vehicleStatus = {};
  var v = LAST.vehicleStatus;
  if(!v.basicVehicleStatus) v.basicVehicleStatus = {};
  if(!v.additionalVehicleStatus) v.additionalVehicleStatus = {};
  var add = v.additionalVehicleStatus;
  if(!add.drivingSafetyStatus) add.drivingSafetyStatus = {};
  if(!add.climateStatus) add.climateStatus = {};
  var safe = add.drivingSafetyStatus, clim = add.climateStatus;
  /* 模拟初始默认上锁、车窗已关，与出场定格的上锁姿态一致 */
  if(safe.doorLockStatusDriver === undefined) safe.doorLockStatusDriver = '1';
  WIN_KEYS.forEach(function(k){ if(clim[k] === undefined) clim[k] = '2'; });
  if(clim.sunroofPos === undefined) clim.sunroofPos = '0';
  if(clim.drvHeatLv === undefined) clim.drvHeatLv = '0';
  if(clim.passHeatLv === undefined) clim.passHeatLv = '0';
  if(clim.rlHeatLv === undefined) clim.rlHeatLv = '0';
  if(clim.rrHeatLv === undefined) clim.rrHeatLv = '0';
  if(clim.drvVentSts === undefined) clim.drvVentSts = '0';
  if(clim.passVentSts === undefined) clim.passVentSts = '0';
  if(clim.rlVentSts === undefined) clim.rlVentSts = '0';
  if(clim.rrVentSts === undefined) clim.rrVentSts = '0';
  return { v:v, basic:v.basicVehicleStatus, safe:safe, clim:clim };
}

/* ---------- 指令 ---------- */
var LAST_SID = '';
var NG_SID = '';

/* 指令动画：先播目标态，失败则退回原态 */
var ANIM_BACK = null;
function animMark(){
  try{
    var v = document.getElementById('ctrlVid');
    var img = document.querySelector('.cstage .ctl-car');
    if(v && v.getAttribute('data-kind')) ANIM_BACK = v.getAttribute('data-kind');
    else if(img && img.getAttribute('data-kind')) ANIM_BACK = img.getAttribute('data-kind');
    else ANIM_BACK = 'idle';
  }catch(e){ ANIM_BACK = null; }
}
function animRollback(){
  if(!ANIM_BACK) return;
  var m = ANIM_BACK; ANIM_BACK = null;
  try{ ctrlCarVideo(m); }catch(e){}
}

/* 车端确认：乐观态保留期内的定时器 */
var CONF = {};
function confSet(kind, want, sec, label){
  if(CONF[kind]){ clearTimeout(CONF[kind].t); }
  CONF[kind] = {
    want: want,
    t: setTimeout(function(){
      if(!ASSERT[kind]) return;            /* 已被车端状态确认 */
      delete ASSERT[kind];
      try{ paintCtrl(); }catch(e){}
      animRollback();
      buzz(45);
      toast(label + '未确认 · 车端可能没收到，已恢复原状态');
    }, (sec || 26) * 1000)
  };
}
function confClear(kind){
  if(CONF[kind]){ clearTimeout(CONF[kind].t); delete CONF[kind]; }
}
function confDone(kind, label){
  if(CONF[kind]){ clearTimeout(CONF[kind].t); delete CONF[kind]; }
  if(ASSERT[kind]){ delete ASSERT[kind]; }
  ANIM_BACK = null;
  toast(label + ' · 车端已确认', 'ok');
}

/* 指令的细粒度描述：把 serviceId + 参数还原成“空调开启 · 24℃”这种可读文案，
   同时给出可用来核验车端是否生效的期望状态 */
function cmdPv(params){
  var pv = {};
  if(params && params.length){
    for(var i = 0; i < params.length; i++){
      if(params[i] && params[i].key) pv[params[i].key] = params[i].value;
    }
  }
  return pv;
}
var SEAT_LABEL_NOW = '';
function cmdDetail(sid, params, stop){
  var pv = cmdPv(params);
  if(sid === 'RDU') return '解锁车门';
  if(sid === 'RDL') return '锁车';
  if(sid === 'RTU') return stop ? '关闭后备箱' : '开启后备箱';
  if(sid === 'RWS'){
    if(stop || pv.rws === 'all') return '关闭车窗';
    if(pv.rws === 'ventilate') return '开窗通风';
    return '开启车窗';
  }
  if(sid === 'RCE'){
    if(pv['rce.heat'] !== undefined) return (SEAT_LABEL_NOW || '座椅加热') + ((String(pv['rce.heat']) === '0') ? '关闭' : '开启');
    if(pv['rce.ventilation'] !== undefined) return (SEAT_LABEL_NOW || '座椅通风') + ((String(pv['rce.ventilation']) === '0') ? '关闭' : '开启');
    if(stop) return '空调关闭';
    return pv.rce ? ('空调开启 · ' + pv.rce + '℃') : '空调开启';
  }
  if(sid === 'RES') return stop ? '发动机熄火' : '远程启动发动机';
  if(sid === 'RHL') return '鸣笛闪灯';
  return CMDNAME[sid] || sid || '远程指令';
}
function cmdExpect(sid, params, stop){
  var pv = cmdPv(params);
  if(sid === 'RDL') return { kind:'lock', want:true };
  if(sid === 'RDU') return { kind:'lock', want:false };
  if(sid === 'RES') return { kind:'engine', want:!stop };
  if(sid === 'RCE'){
    if(pv['rce.heat'] !== undefined || pv['rce.ventilation'] !== undefined) return null;
    return { kind:'ac', want:!stop };
  }
  if(sid === 'RWS'){
    if(stop || pv.rws === 'all') return { kind:'win', want:true };
    return { kind:'winopen', want:true };
  }
  return null;   /* 后备箱、鸣笛闪灯没有可回读的状态 */
}

function recall(){
  var d = lastCmdObj();
  if(!d){ setT('meLastSub', '--'); return; }
  var cs = carStateOf(d);
  setT('meLastSub', relTime(d.at) + ' · ' + (d.ok ? '已下发' : '失败')
    + (cs ? (' · ' + cs.tx) : ''));
}
/* 车机端状态：'ok' 已生效 / 'no' 未生效 / 'na' 无状态可核验 / 'wait' 等待确认 */
function carStateOf(d){
  if(!d || !d.ok) return null;
  if(d.car !== 'ok' && d.car !== 'no' && d.car !== 'na' && d.car !== 'wait') return null;
  if(d.car === 'ok') return { cls:'ok', tx:'车机端已生效', sd:'已生效' };
  if(d.car === 'no') return { cls:'no', tx:'车机端未生效', sd:'未生效' };
  if(d.car === 'na') return null;
  return { cls:'wait', tx:'等待车端确认', sd:'等待确认' };
}
var LAST_ARGS = {};
function markCmd(t, ok, code, msg){
  var g = LAST_ARGS[t] || {};
  var act = g.act || cmdDetail(t, null, false), ex = (ok && g.ex) ? g.ex : null;
  var it = { t:t, act:act, ok:!!ok, code:code || '', msg:msg || '',
             car: ok ? 'wait' : '', ex: (ok ? ex : null), at:Date.now() };
  try{ localStorage.setItem('lastCmd', JSON.stringify(it)); }catch(err){}
  try{
    var a = JSON.parse(localStorage.getItem('cmdLog') || '[]');
    if(!Array.isArray(a)) a = [];
    a.unshift(it);
    if(a.length > 10) a = a.slice(0, 10);
    localStorage.setItem('cmdLog', JSON.stringify(a));
    settleOps();
  }catch(e3){}
  recall();
}
function cmdLogArr(){
  try{
    var a = JSON.parse(localStorage.getItem('cmdLog') || '[]');
    if(Array.isArray(a) && a.length) return a;
  }catch(e){}
  var d = lastCmdObj();
  return d ? [d] : [];
}
function cmdLogHtml(){
  var a = cmdLogArr();
  if(!a.length) return '<div class="isnote">这台手机最近还没有下发过远程指令。</div>';
  var h = '<div class="lg-log">';
  for(var i = 0; i < a.length; i++){
    var d = a[i];
    var nm = d.act || CMDNAME[d.t] || d.t || '远程指令';
    var okTx = d.ok ? '成功' : (d.code === '1402' ? '未发送' : '失败');
    var cs = carStateOf(d);
    var carTx = cs ? cs.sd : (d.ok ? '无状态可回读' : '未收到');
    var carCls = cs ? cs.cls : (d.ok ? 'na' : 'no');
    h += '<div class="lg-item' + (d.ok ? '' : ' bad') + '">'
       + '<div class="lg-h"><b>' + nm + '</b><s>' + cmdTime(d.at) + '</s></div>'
       + '<div class="lg-sub">下发<i class="' + (d.ok ? 'ok' : 'no') + '">' + okTx + '</i>'
       +  '<u>·</u>车机端<i class="' + carCls + '">' + carTx + '</i>'
       + '</div>'
       + '</div>';
  }
  h += '</div>';
  h += '<div class="isnote">「下发」是本机请求网关的结果；「车机端」按随后回传的车况比对，30 秒内未变化记为未生效。</div>';
  return h;
}

/* 车端生效结算：拿最近一次车况回传，核对还在“等待”的指令是否落地 */
function settleOps(){
  var a;
  try{ a = JSON.parse(localStorage.getItem('cmdLog') || '[]'); }catch(e){ return; }
  if(!Array.isArray(a) || !a.length) return;
  var s = null;
  try{ s = snap(); }catch(e2){}
  var now = Date.now(), save = false;
  for(var i = 0; i < a.length; i++){
    var d = a[i];
    if(!d || d.car !== 'wait') continue;
    if(!d.ex){
      if(now - d.at > 9000){ d.car = 'na'; save = true; }
      continue;
    }
    if(s && s.has){
      var kk = d.ex.kind, w = !!d.ex.want, hit = false;
      if(kk === 'lock') hit = (s.locked === w);
      else if(kk === 'engine') hit = (s.engine === w);
      else if(kk === 'ac') hit = (s.acOn === w);
      else if(kk === 'win') hit = (s.winShut === true);
      else if(kk === 'winopen') hit = (s.winN > 0);
      if(hit){ d.car = 'ok'; save = true; continue; }
    }
    if(now - d.at > 30000){ d.car = 'no'; save = true; }
  }
  if(save){
    try{ localStorage.setItem('cmdLog', JSON.stringify(a)); }catch(e3){}
    try{ recall(); }catch(e4){}
  }
}
function cmdTime(ts){
  try{
    var d = new Date(+ts);
    var p = function(n){ return (n < 10 ? '0' : '') + n; };
    return (d.getMonth() + 1) + '/' + d.getDate() + ' ' + p(d.getHours()) + ':' + p(d.getMinutes());
  }catch(e){ return '--'; }
}
/* 新网关车控：把界面动作翻译成官方 GeelyControl.kt 的 serviceId / command / serviceParameters */
function ngMap(serviceId, params, duration, stop){
  var p = params || [];
  function v(k){
    for(var i = 0; i < p.length; i++){ if(p[i] && p[i].key === k) return p[i].value; }
    return null;
  }
  function kv(k, val){ return { key: k, value: String(val) }; }
  if(serviceId === 'RWS'){
    if(stop) return { sid: 'RWS_2', cmd: 'stop', ps: [kv('target','window')], dur: 0 };
    var w = v('rws');
    if(w === 'ventilate') return { sid: 'RWS', cmd: 'start', ps: [kv('target','ventilate')], dur: 0 };
    if(w === 'all') return { sid: 'RWS_2', cmd: 'stop', ps: [kv('target','window')], dur: 0 };
    return { sid: 'RWS', cmd: 'start', ps: [kv('target','window')], dur: 0 };
  }
  if(serviceId === 'RCE'){
    var isSeatCmd = (v('rce.heat') !== null || v('rce.ventilation') !== null);
    if(isSeatCmd) return { sid: 'RCE', cmd: 'start', ps: p.slice(0), dur: duration || 60 };
    if(stop) return { sid: 'RCE', cmd: 'stop', ps: [kv('rce.conditioner','1')], dur: 0 };
    var t = v('rce');
    if(t === null || t === undefined || t === '') t = PREFS.preTemp || 23;
    return { sid: 'RCE', cmd: 'start',
             ps: [kv('rce.conditioner','1'), kv('rce.temp', String(t))],
             dur: duration || 60 };
  }
  if(serviceId === 'RES') return { sid: 'RES', cmd: stop ? 'stop' : 'start',
                                   ps: [kv('engStrtType','1')], dur: duration || 10 };
  if(serviceId === 'RTU') return { sid: 'RTU', cmd: stop ? 'stop' : 'start',
                                   ps: [kv('target','trunk')], dur: 0 };
  if(serviceId === 'RSU') return { sid: 'RSU', cmd: stop ? 'stop' : 'start',
                                   ps: [kv('target','sunroof')], dur: 0 };
  if(serviceId === 'RDL' || serviceId === 'RDU') return { sid: serviceId, cmd: 'start',
                                                          ps: [kv('door','all')], dur: 0 };
  if(serviceId === 'RHL') return { sid: 'RHL', cmd: 'start',
                                   ps: [kv('rhl','horn-light-flash')], dur: 0 };
  return { sid: serviceId, cmd: stop ? 'stop' : 'start', ps: p, dur: duration || 0 };
}

/* ---------- 误触监测 ----------
   车控指令全部走 cmd()，所以在入口统一拦截：同一条指令（同 sid + 同参数 + 同 stop 标志）
   在 260ms 内再次触发，判定为重复误触，直接丢弃并提示。
   不用"跨指令"去抖：awayEnd 会连着发 RWS 和 RCE，空调滑块拖动也是连续发 RCE 但参数不同，
   按整条指令的指纹去重才不会误杀这些正常连发。 */
var MT = {
  win: 260,
  last: {},
  rejects: 0,
  burst: 0,
  lastReject: 0
};
function mtKey(sid, params, stop){
  return sid + '|' + (stop ? 'S' : 'R') + '|' + (params ? JSON.stringify(params) : '');
}
function mtAllow(sid, params, stop){
  if(PREFS.mtOff) return true;
  var k = mtKey(sid, params, stop), now = Date.now(), prev = MT.last[k];
  var n = 0; for(var key in MT.last) n++;
  if(n > 60){ for(var key2 in MT.last){ if(now - MT.last[key2] > 3000) delete MT.last[key2]; } }
  if(prev && (now - prev) < MT.win){
    /* 窗口向后漂移：连点不会因为"越按越久"而漏过去 */
    MT.last[k] = now;
    MT.rejects++;
    if(now - MT.lastReject > 5000) MT.burst = 1; else MT.burst++;
    MT.lastReject = now;
    if(MT.burst >= 4) toast('连点已被拦截 · 先看一眼车况再操作');
    else toast('操作过快 · 已忽略');
    return false;
  }
  MT.last[k] = now;
  return true;
}

/* 滑动误触：手指在屏幕上移动超过阈值后，手势结束时的 click 一律吞掉。
   WebView 在"按住拖动再抬起"时，如果起点落按钮上仍会补一个 click，
   光靠指令去重拦不住（那是一次真实下发），必须从手势层判。 */
MT.g = { x:0, y:0, moved:false, lastMove:0, said:0 };
MT.mv = 12;   /* 位移阈值(px)：超过就认定是滑动而非点按 */
if(!MT.bound && document.addEventListener){
  MT.bound = true;
  document.addEventListener('touchstart', function(e){
    var t = e.touches && e.touches[0];
    MT.g.moved = false;
    if(t){ MT.g.x = t.clientX; MT.g.y = t.clientY; }
  }, true);
  document.addEventListener('touchmove', function(e){
    var t = e.touches && e.touches[0];
    if(!t) return;
    if(Math.abs(t.clientX - MT.g.x) > MT.mv || Math.abs(t.clientY - MT.g.y) > MT.mv){
      MT.g.moved = true;
      MT.g.lastMove = Date.now();
    }
  }, true);
  document.addEventListener('click', function(e){
    if(PREFS.mtOff) return;
    var now = Date.now();
    if(!MT.g.moved && (now - MT.g.lastMove) > 160) return;
    MT.g.moved = false;
    e.preventDefault();
    e.stopPropagation();
    if(e.stopImmediatePropagation) e.stopImmediatePropagation();
    MT.rejects++;
    if(now - (MT.g.said || 0) > 3000){
      MT.g.said = now;
      toast('滑动中 · 已忽略误触');
    }
  }, true);
}

function cmd(serviceId, params, duration, stop){
  /* 误触拦截：同一条指令 260ms 内的重复触发直接丢弃 */
  if(!mtAllow(serviceId, params, stop)) return false;
  /* 模拟模式：只做演示，不触达车端原生接口 */
  if(SIM_MODE){
    LAST_ARGS[serviceId] = { act: cmdDetail(serviceId, params, stop), ex: cmdExpect(serviceId, params, stop) };
    cmdState('模拟演示 · 未下发', 8, false);
    return true;
  }
  /* 授权门禁：未激活 / 已到期 / VIN 不符 → 不下发指令并弹激活引导 */
  try{
    licReadCfg();
    if(!licIsOk()){
      window.__licOpenDlg('NOT_LICENSED');
      toast('真实控车需要激活授权');
      cmdState('未授权 · 指令未发送', 0, false);
      return false;
    }
  }catch(eLic){}
  /* 先把这条指令的可读描述与期望状态算好，凭据失效时也能记进日志 */
  LAST_ARGS[serviceId] = { act: cmdDetail(serviceId, params, stop),
                           ex: cmdExpect(serviceId, params, stop) };
  if(CFG.tokenState === 'bad' && !(window.Android && Android.ngCtrl)){
    markCmd(serviceId, false, '1402', '未发送 · 凭据已失效');
    toast('凭据已失效 · 指令未发送，到「我的」重新登录');
    cmdState('凭据失效 · 指令未发送', 0, false);
    return false;
  }
  if(!window.Android || !Android.ngCtrl){
    markCmd(serviceId, false, 'ngw', '未发送 · 当前版本没有车控接口');
    toast('这个安装包不支持车控 · 请装新版');
    cmdState('车控未发送', 0, false);
    return false;
  }
  var ngm = ngMap(serviceId, params, duration, stop);
  LAST_SID = serviceId;
  NG_SID = ngm.sid;
  try{ Android.ngCtrl(ngm.sid, ngm.cmd, JSON.stringify(ngm.ps || []), ngm.dur || 0); }
  catch(e){ toast('调用失败'); return false; }
  cmdState('指令下发中 · ' + (ngm.cmd === 'stop' ? '停止' : '执行'), 8, true);
  return true;
}
/* b1401 · 供蓝牙模块在“认证链路已断开、BLE 发不出锁车指令”时走云端远程闭锁（RDL） */
window.__xrCloudLock = function(){
  try{ return cmd('RDL', null, 0, false); }catch(e){ return false; }
};

/* ---------- 按钮反馈 ---------- */
var BTN = null;
function btnBusy(b, tmp){
  if(!b) return;
  if(BTN && BTN !== b){ BTN.classList.remove('busy'); }
  BTN = b;
  b.classList.add('busy');
  b.classList.remove('ok','fail');
  if(b.classList.contains('tile')) b.classList.add('lit');
  var t = b.querySelector('b');
  if(t && tmp) t.textContent = tmp;
  clearTimeout(b._bt);
  if(SIM_MODE){
    b._bt = setTimeout(function(){ if(BTN === b) btnDone(true); }, 900);
  } else {
    b._bt = setTimeout(function(){ if(BTN === b) btnDone(false); }, 12000);
  }
}
var TILE_SUB = { tLock:'tLockS', tWin:'tWinS', tTrunk:'tTrunkS', tAc:'tAcS', tStart:'tStartS', tFind:'tFindS' };
function btnDone(ok){
  var b = BTN;
  if(!b) return;
  b.classList.remove('busy');
  clearTimeout(b._bt);
  if(AWAY && b.id === 'awayBtn'){ BTN = null; return; }
  b.classList.remove('ok','fail','okflash','failflash');
  if(ok){
    b.classList.add('lit', 'okflash');
  } else {
    b.classList.remove('lit');
    b.classList.add('fail', 'failflash');
  }
  if(!ok) buzz(45);
  clearTimeout(b._t);
  if(SIM_MODE){
    /* 模拟态：本地状态已翻转，立即按真实态刷新主/副标签，不写"已下发"，高亮短暂收尾 */
    try{ paintCtrl(); }catch(e){}
    b._t = setTimeout(function(){
      b.classList.remove('ok','fail','lit','okflash','failflash');
      try{ paintCtrl(); }catch(e){}
    }, 600);
    BTN = null;
    return;
  }
  b._t = setTimeout(function(){
    b.classList.remove('ok','fail','lit','okflash','failflash');
    try{ paintCtrl(); }catch(e){}
  }, 2600);
  var sid = TILE_SUB[b.id];
  var sub = sid ? $(sid) : null;
  if(sub){
    if(!sub._orig) sub._orig = sub.textContent;
    clearTimeout(sub._rt);
    sub.classList.remove('rc-ok','rc-bad');
    sub.textContent = ok ? '已下发' : '下发失败';
    if(!ok) sub.classList.add('rc-bad');
    sub._rt = setTimeout(function(){
      sub.classList.remove('rc-ok','rc-bad');
      sub.textContent = sub._orig || '';
      try{ paintCtrl(); }catch(e){}
    }, 2600);
  }
  BTN = null;
}
/* 模拟模式皮肤：把界面里的青色高亮整体换成橙色（不改车漆色/头像色） */
var SIM_SKIN_ID = 'simSkin';
/* 颜色在 cssText 里会被序列化成 rgb()/rgba()，所以按 HSL 判青色再换成橙色 */
function _simHsl2rgb(h, s, l){
  var q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  var p = 2 * l - q;
  function f(t){
    if(t < 0) t += 1; if(t > 1) t -= 1;
    if(t < 1 / 6) return p + (q - p) * 6 * t;
    if(t < 1 / 2) return q;
    if(t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
    return p;
  }
  return [Math.round(f(h + 1 / 3) * 255), Math.round(f(h) * 255), Math.round(f(h - 1 / 3) * 255)];
}
function _simTeal2Orange(r, g, b){
  var mx = Math.max(r, g, b), mn = Math.min(r, g, b);
  var l = (mx + mn) / 510, d = mx - mn, s = 0, h = 0;
  if(d){
    s = l > 0.5 ? d / (510 - mx - mn) : d / (mx + mn);
    if(mx === r) h = ((g - b) / d + (g < b ? 6 : 0));
    else if(mx === g) h = (b - r) / d + 2;
    else h = (r - g) / d + 4;
    h *= 60;
  }
  if(s < 0.16 || h < 162 || h > 188) return null;   /* 只认青/蓝绿色，绿色与蓝灰、灰白不动 */
  var s2 = Math.min(1, s * 1.9);
  var l2 = l > 0.78 ? l : Math.min(0.63, l + 0.10);
  return _simHsl2rgb(28 / 360, s2, l2);
}
function simRecolor(txt){
  var s = String(txt || '');
  s = s.replace(/#([0-9a-fA-F]{6})\b/g, function(m, hex){
    var o = _simTeal2Orange(parseInt(hex.substr(0, 2), 16), parseInt(hex.substr(2, 2), 16), parseInt(hex.substr(4, 2), 16));
    return o ? ('rgb(' + o[0] + ', ' + o[1] + ', ' + o[2] + ')') : m;
  });
  return s.replace(/rgba?\((\d+)\s*,\s*(\d+)\s*,\s*(\d+)(\s*,\s*[^)]+)?\)/g, function(m, r, g, b, a){
    var o = _simTeal2Orange(+r, +g, +b);
    return o ? ('rgba(' + o[0] + ', ' + o[1] + ', ' + o[2] + (a || '') + ')') : m;
  });
}
function buildSimSkin(){
  var st = document.getElementById(SIM_SKIN_ID);
  if(st) return st;
  st = document.createElement('style');
  st.id = SIM_SKIN_ID;
  var out = [];
  for(var i = 0; i < document.styleSheets.length; i++){
    var sh = document.styleSheets[i];
    /* b1404 快控磨砂玻璃与蓝牙钥匙青色连接态不随模拟皮肤换橙色，保持需求规定的青色 */
    if(sh.ownerNode && (sh.ownerNode.id === SIM_SKIN_ID || sh.ownerNode.id === 'b1404QuickGlass')) continue;
    var rules = null;
    try{ rules = sh.cssRules; }catch(e){ continue; }
    if(!rules) continue;
    for(var k = 0; k < rules.length; k++){
      var r = rules[k];
      if(r.type === 1 && r.selectorText && r.style){
        var css = r.style.cssText, nw = simRecolor(css);
        /* b447 蓝紫环境光斑整条不参与模拟换色，避免被复制到末尾压过中性底色 */
        if(nw !== css && !(/radial-gradient/i.test(css) && /body:not\(\.light\)/.test(r.selectorText))) out.push(r.selectorText + '{' + nw + '}');
      }else if(r.type === 4 && r.media && r.cssRules){
        var inner = [];
        for(var j = 0; j < r.cssRules.length; j++){
          var rr = r.cssRules[j];
          if(rr.type !== 1 || !rr.style) continue;
          var c2 = rr.style.cssText, n2 = simRecolor(c2);
          if(n2 !== c2) inner.push(rr.selectorText + '{' + n2 + '}');
        }
        if(inner.length) out.push('@media ' + r.media.mediaText + '{' + inner.join('') + '}');
      }
    }
  }
  st.textContent = out.join('\n');
  document.head.appendChild(st);
  return st;
}
function applySimSkin(on){
  var st = document.getElementById(SIM_SKIN_ID);
  if(on){ if(!st) st = buildSimSkin(); st.media = ''; }
  else if(st){ st.media = 'not all'; }
}
/* 模拟模式开关：供设置弹窗调用；开启后只播动画/本地反馈，不下发原生指令 */
window.setSimMode = function(on){
  /* 未授权时禁止切到真实模式：保持模拟演示并弹出激活引导 */
  if(!on){
    try{
      licReadCfg();
      if(!licIsOk()){ on = true; window.__licOpenDlg('NOT_LICENSED'); toast('真实控车需要激活授权'); }
    }catch(e){}
  }
  SIM_MODE = !!on;
  try{ localStorage.setItem('xr_sim_mode', SIM_MODE ? '1' : '0'); }catch(e){}
  try{ document.body.classList.toggle('sim-on', SIM_MODE); }catch(e){}
  try{ applySimSkin(SIM_MODE); }catch(e){}
  /* 原生液态玻璃导航（GlassBar）也一起换成橙色 */
  try{ if(window.Android && Android.dk) Android.dk('simskin', SIM_MODE ? '1' : '0'); }catch(e){}
  if(SIM_MODE){ try{ simState(); }catch(e){} }
  try{ paintCtrl(); }catch(e){}
  return SIM_MODE;
};
window.getSimMode = function(){ return SIM_MODE; };
function pillFlash(b){
  if(!b) return;
  b.classList.add('ok');
  clearTimeout(b._t);
  b._t = setTimeout(function(){ b.classList.remove('ok'); }, 1400);
}

/* ---------- 徽标 / 状态点 ---------- */
function setBadge(id, txt, warn){
  var e = $(id);
  if(!e) return;
  e.className = 'sb' + (warn ? ' warn' : '');
  var sp = e.querySelector('span');
  if(sp) sp.textContent = txt;
}
function tileState(id, cls){
  var e = $(id);
  if(!e) return;
  e.classList.remove('st-ok', 'st-warn', 'st-off');
  if(cls) e.classList.add(cls);
}

/* ---------- 状态渲染（车控页） ---------- */
function paintCtrl(){
  var s = snap();
  syncCabinTempFromStatus();

  /* 下发后本地意图：等车端回传期间不要回退画面 */
  var asLock = assertOf('lock');
  if(asLock !== null && s.has && s.locked === asLock){ confDone('lock', asLock ? '车门已锁' : '车门已解锁'); asLock = null; }
  var uiLocked = (asLock !== null) ? asLock : s.locked;
  var asEng = assertOf('engine');
  if(asEng !== null && s.has && s.engine === asEng){ confDone('engine', asEng ? '发动机已启动' : '发动机已熄火'); asEng = null; }
  var uiEngine = (asEng !== null) ? asEng : s.engine;
  var asWin = assertOf('win');
  var uiWinOpen = (asWin !== null) ? asWin : !s.winShut;
  var asTr = assertOf('trunk');
  var uiTrunk = (asTr !== null) ? asTr : s.trunk;

  var lockTx = $('tLockT'), lockS = $('tLockS');
  if(lockTx) lockTx.textContent = s.has ? (uiLocked ? '解锁' : '上锁') : '上锁';
  if(lockS) lockS.textContent = s.has ? (uiLocked ? '已锁车' : '已解锁') : '--';

  var winTx = $('tWinT'), winS = $('tWinS');
  if(winTx) winTx.textContent = '车窗';
  if(winS) winS.textContent = s.has ? (uiWinOpen ? (s.winN ? ('已开 ' + s.winN + ' 扇') : '未全关') : '已关 · 长按全开') : '--';

  var trS = $('tTrunkS'), trT = $('tTrunkT');
  if(trS) trS.textContent = s.has ? (uiTrunk ? '已开 · 手动关闭' : '已关') : '--';
  if(trT) trT.textContent = '后备箱';

  var acT = $('tAcT'), acS = $('tAcS'), tileAc = $('tAc');
  var acOn = acOnNow();
  if(acT) acT.textContent = '空调';
  if(acS) acS.textContent = acOn ? '运行中' : (s.has ? '已关闭' : '--');
  if(tileAc) tileAc.classList.toggle('on', acOn);
  var cabinTempRow = document.querySelector('.cabin-temp-row');
  if(cabinTempRow) cabinTempRow.classList.toggle('is-off', !acOn);
  var acCard = $('acCard');
  if(acCard) acCard.classList.toggle('off', !acOn);
  /* b579 · 首页空调卡：大数字用车内温度，右上风扇按钮跟随空调开关状态 */
  var hAcFan = $('acFan');
  if(hAcFan) hAcFan.classList.toggle('on', acOn);
  setT('acTemp', isNaN(s.inner) ? '--' : String(Math.round(s.inner)));
  var slT = $('acTempSl'), slF = $('acFanSl'), siT = $('acSub');
  if(slT) slT.classList.toggle('on', acOn);
  if(slF) slF.classList.toggle('on', acOn);
  if(siT) siT.style.opacity = acOn ? '1' : '0';
  var airEl = $('acAir');
  if(airEl) airEl.classList.toggle('on', acOn);
  paintAcSliders();
  var qAcDisc = $('qAcDisc'), qAcTxt = $('qAcTxt');
  if(qAcDisc) qAcDisc.classList.toggle('on', acOn);
  if(qAcTxt) qAcTxt.textContent = acOn ? '关空调' : '空调';
  var qAs = $('qAcS');
  if(qAs){ qAs.textContent = acOn ? ((PREFS.preTemp || 23) + '℃ 运行') : (s.has ? '已关' : '--');
    qAs.className = acOn ? 'on' : ''; }
  var qsd = $('qStartDisc'), qst = $('qStartTxt'), qss = $('qStartS');
  if(qsd) qsd.classList.toggle('on', !!uiEngine);
  if(qst) qst.textContent = uiEngine ? '熄火' : '启动';
  if(qss){ qss.textContent = s.has ? (uiEngine ? '运行中' : '已熄火') : '--'; qss.className = (s.has && uiEngine) ? 'on' : ''; }
  tileState('tLock', !s.has ? 'st-off' : (uiLocked ? 'st-ok' : 'st-warn'));
  tileState('tWin', !s.has ? 'st-off' : (uiWinOpen ? 'st-warn' : 'st-ok'));
  tileState('tTrunk', !s.has ? 'st-off' : (uiTrunk ? 'st-warn' : 'st-ok'));
  tileState('tAc', !s.has ? 'st-off' : (acOn ? 'st-warn' : 'st-ok'));
  tileState('tStart', !s.has ? 'st-off' : (uiEngine ? 'st-warn' : 'st-ok'));
  tileState('tFind', null);
  /* 极速制冷/制热：运行中高亮，副标签提示再点可关 */
  var rNow = rapidNow();
  var cTile = $('coolBtn'), hTile = $('heatBtn');
  if(cTile){
    cTile.classList.toggle('on', rNow === 'cool18');
    var cSub = cTile.querySelector('s');
    if(cSub) cSub.textContent = (rNow === 'cool18') ? '运行中 · 再点关闭' : '18℃ · 冷风';
  }
  if(hTile){
    hTile.classList.toggle('on', rNow === 'heat28');
    var hSub = hTile.querySelector('s');
    if(hSub) hSub.textContent = (rNow === 'heat28') ? '运行中 · 再点关闭' : '28℃ · 暖风';
  }
  paintFan();

  var stT = $('tStartT'), stS = $('tStartS'), tileSt = $('tStart');
  if(stT) stT.textContent = s.has ? (uiEngine ? '熄火' : '启动') : '启动';
  if(stS) stS.textContent = s.has ? (uiEngine ? '运行中' : '已熄火') : '--';
  if(tileSt) tileSt.classList.toggle('danger', !!uiEngine);

  try{
    if(!document.getElementById('ctrlVid')) ctrlCarVideo(s.has ? (s.trunk ? 'trunk' : (uiLocked ? 'idle' : 'on')) : 'idle');
    if(ACON && !document.getElementById('ctrlAcVid')) ctrlAc(true, true, 'loop');
    if(window.Car3d && window.Car3d.setAc){
      var acLive = !!acOnNow();
      var acTemp = (rNow === 'cool16') ? 16
        : ((rNow === 'cool18') ? 18
        : ((rNow === 'heat28') ? 28
        : ((rNow === 'heat30') ? 30 : acCurrentTemp())));
      window.Car3d.setAc(acLive, acTemp);
    }
  }catch(e){}

  function chip(id, txt, warn){
    var el = $(id);
    if(!el) return;
    el.textContent = txt;
    el.classList.toggle('warn', !!warn);
  }

  setT('acTempV', String(PREFS.preTemp || 23));
  setT('acSub',
    (isNaN(s.inner) ? '--' : (Math.round(s.inner) + '℃')) + ' · ' +
    (isNaN(s.outer) ? '车外 --' : ('车外 ' + Math.round(s.outer) + '℃')));

  var d = $('qAcDisc');
  if(d) d.classList.toggle('on', !!s.acOn);
  var qt = $('qAcTxt');
  if(qt) qt.textContent = s.has ? (s.acOn ? '关空调' : '空调') : '空调';
  var qsd = $('qStartDisc'), qst = $('qStartTxt'), qss = $('qStartS');
  if(qsd) qsd.classList.toggle('on', !!uiEngine);
  if(qst) qst.textContent = uiEngine ? '熄火' : '启动';
  if(qss){ qss.textContent = s.has ? (uiEngine ? '运行中' : '已熄火') : '--'; qss.className = (s.has && uiEngine) ? 'on' : ''; }

  /* 首页快捷锁车按钮：随乐观态刷新文案/指示，避免忙碌收尾后标签卡在"锁车中" */
  var qlD = $('qLockDisc'), qlT = $('qLockTxt'), qlS = $('qLockS');
  if(qlD) qlD.classList.toggle('on', !uiLocked);
  if(qlT) qlT.textContent = s.has ? (uiLocked ? '解锁' : '上锁') : '上锁';
  if(qlS){ qlS.textContent = s.has ? (uiLocked ? '已锁车' : '已解锁') : '--'; qlS.className = (s.has && !uiLocked) ? 'on' : ''; }

  var sub = $('ctrlSub');
  if(sub){
    var ag = ago(((LAST || {}).vehicleStatus || {}).updateTime || (LAST || {}).updateTime);
    sub.textContent = s.has ? ('已连接 · ' + (ag || '实时')) : (CFG.token ? '云端待连接' : '未登录');
  }
  try{ paintSeatUi(); }catch(eSeat){}
  try{ paintSimStatus(); }catch(e){}
}

/* 模拟模式按钮：首页设置按钮下方，点亮即处于模拟演示状态 */
function paintSimStatus(){
  var el = $('simBtn');
  try{ document.body.classList.toggle('sim-on', SIM_MODE); }catch(e){}
  if(!el) return;
  el.classList.toggle('on', SIM_MODE);
  el.setAttribute('aria-pressed', SIM_MODE ? 'true' : 'false');
  var lb = el.querySelector('b');
  if(lb) lb.textContent = SIM_MODE ? '模拟' : '真实';
}

/* ---------- 车控车模视频 ---------- */
/* v251 · 车控车模素材按主题分套：浅色用 *_l（新拍的亮底车），深色保持原来的黑底车模与动画 */
function carFile(name){
  try{
    if(document.body.classList.contains('light')) return name.replace(/\.(jpg|mp4)$/, '_l.$1');
  }catch(e){}
  return name;
}var CAR_STATIC = {
  idle: 'ctrl_idle.jpg',      /* 视频1首帧：灯暗、后备箱关 */
  on: 'ctrl_on.jpg',          /* 视频1末帧：灯亮、后备箱关 */
  trunk: 'ctrl_trunk.jpg'     /* 后备箱开动画末帧 */
};
var CAR_ANIM = {
  unlock: { file: 'ctrl_unlock.mp4', poster: 'ctrl_idle.jpg', end: 'on' },
  lock:   { file: 'ctrl_lock.mp4',   poster: 'ctrl_on.jpg',   end: 'idle' },
  trunkOpen:  { file: 'ctrl_trunk_open.mp4',  poster: 'ctrl_idle.jpg',  end: 'trunk' },
  trunkClose: { file: 'ctrl_trunk_close.mp4', poster: 'ctrl_trunk.jpg', end: 'state' }
};

function ctrlCarVideo(mode){
  /* b1406 · 旧版 ctrl_*.mp4/jpg 已移除；车控页统一由原生 Filament 3D 呈现 */
  return;
  var av = document.getElementById('ctrlAcVid');
  if(av && av.getAttribute('data-phase') !== 'rev') return;
  var stage = document.querySelector('.cstage');
  var img = stage ? stage.querySelector('.ctl-car') : null;
  var v = document.getElementById('ctrlVid');
  if(!mode) mode = 'idle';

  if(CAR_STATIC[mode]){
    if(img){
      img.style.display = '';
      img.style.opacity = '1';
      img.setAttribute('data-kind', mode);
      var wantSrc = carFile(CAR_STATIC[mode]);
      if(img.getAttribute('src') !== wantSrc) img.setAttribute('src', wantSrc);
    }
    if(v){
      /* 动画结束 → 静态图：淡出视频，避免硬切 */
      v.style.transition = 'none';
      v.style.opacity = '1';
      void v.offsetWidth;
      v.style.transition = 'opacity .42s ease';
      v.style.opacity = '0';
      setTimeout(function(){
        try{ v.pause(); }catch(e){}
        if(v.parentNode) v.parentNode.removeChild(v);
      }, 470);
      return;
    }
    return;
  }

  var spec = CAR_ANIM[mode];
  if(!spec || !stage) return;
  if(img) img.style.display = 'none';
  if(!v){
    v = document.createElement('video');
    v.id = 'ctrlVid';
    v.className = 'ctl-car-vid';
    v.muted = true;
    v.setAttribute('muted', 'muted');
    v.setAttribute('playsinline', '');
    v.setAttribute('webkit-playsinline', '');
    v.setAttribute('x5-playsinline', '');
    v.preload = 'auto';
    v.setAttribute('preload', 'auto');
    v.addEventListener('ended', function(){
      var k = v.getAttribute('data-kind');
      var sp = CAR_ANIM[k];
      var end = sp ? sp.end : 'idle';
      if(end === 'state'){
        var st = snap();
        end = (st.has && !st.locked) ? 'on' : 'idle';
      }
      ctrlCarVideo(end);
    }, false);
    stage.appendChild(v);
  }
  var wantFile = carFile(spec.file), wantPoster = carFile(spec.poster);
  if(v.getAttribute('data-kind') !== mode || v.getAttribute('src') !== wantFile){
    v.setAttribute('data-kind', mode);
    v.setAttribute('poster', wantPoster);
    v.poster = wantPoster;
    v.src = wantFile;
    v.load();
  }
  try{ v.currentTime = 0; }catch(e){}
  /* v247 · 带音轨播放：点击即用户手势，先解除静音；若被策略拦下退回静音播放 */
  try{
    v.muted = false;
    try{ v.volume = 1; }catch(e5){}
    var pr = v.play();
    if(pr && pr.catch){ pr.catch(function(){ try{ v.muted = true; v.play(); }catch(e6){} }); }
  }catch(e2){}
}

/* ---------- 空调层：车舱气流 ---------- */
/* 带音播放：点击本身是用户手势，先解除静音；被策略拦下则退回静音播放 */
function playSnd(v){
  if(!v) return;
  try{
    v.muted = false;
    try{ v.volume = 1; }catch(eV){}
    var p = v.play();
    if(p && p.catch) p.catch(function(){ try{ v.muted = true; v.play(); }catch(eB){} });
  }catch(eA){ try{ v.play(); }catch(eC){} }
}
/* 循环气流声会一直响，循环段保持静音 */
function playSilent(v){
  if(!v) return;
  try{
    v.muted = true;
    try{ v.setAttribute('muted','muted'); }catch(eM){}
    var p = v.play();
    if(p && p.catch) p.catch(function(){});
  }catch(eA){}
}
var AC_FILES = { intro:'ctrl_ac_intro.mp4', loop:'ctrl_ac_loop.mp4', rev:'ctrl_ac_rev.mp4' };
var AC_FR = { first:'ctrl_ac_first.jpg', mid:'ctrl_ac_mid.jpg', last:'ctrl_ac_last.jpg' };
function acF(k){ return carFile(AC_FILES[k]); }
function acR(k){ return carFile(AC_FR[k]); }

function ctrlAc(on, instant, phase){
  /* b1406 · 旧版 ctrl_ac_*.mp4 已移除；空调气流/音效改由原生桥 playAct + setAc 驱动 */
  var stage = document.querySelector('.cstage');
  if(stage) stage.classList.toggle('acon', !!on);
  return;
  var stage = document.querySelector('.cstage');
  if(!stage) return;
  var v = document.getElementById('ctrlAcVid');
  var cv = document.getElementById('ctrlVid');
  if(cv){ try{ cv.pause(); }catch(e){} if(cv.parentNode) cv.parentNode.removeChild(cv); }
  if(on){
    if(!v){
      v = document.createElement('video');
      v.id = 'ctrlAcVid';
      v.className = 'ctl-car-vid ac';
      v.muted = true;
      v.setAttribute('muted','muted');
      v.setAttribute('playsinline','');
      v.setAttribute('webkit-playsinline','');
      v.setAttribute('x5-playsinline','');
      v.preload = 'auto';
      v.setAttribute('preload','auto');
      v.style.opacity = '0';
      v.addEventListener('ended', acEnded, false);
      stage.appendChild(v);
    }
    stage.classList.add('acon');
    if(phase === 'loop'){
      v.loop = true; v.setAttribute('loop','loop');
      v.setAttribute('data-phase','loop');
      v.poster = acR('mid'); v.setAttribute('poster', acR('mid'));
      if(v.getAttribute('src') !== acF('loop')){ v.src = acF('loop'); v.load(); }
      playSilent(v);
      try{ v.playbackRate = fanRate(); }catch(e){}
      v.style.transition = 'none'; v.style.opacity = '1';
      return;
    }
    v.loop = false; v.removeAttribute('loop');
    v.setAttribute('data-phase','intro');
    v.poster = acR('first'); v.setAttribute('poster', acR('first'));
    if(v.getAttribute('src') !== acF('intro')){ v.src = acF('intro'); v.load(); }
    try{ v.currentTime = 0; }catch(e){}
    playSnd(v);
    try{ v.playbackRate = fanRate(); }catch(e3){}
    if(instant){ v.style.transition = 'none'; v.style.opacity = '1'; }
    else {
      v.style.transition = 'opacity .38s ease';
      setTimeout(function(){ v.style.opacity = '1'; }, 30);
    }
  } else if(v){
    v.loop = false; v.removeAttribute('loop');
    v.setAttribute('data-phase','rev');
    v.poster = acR('last'); v.setAttribute('poster', acR('last'));
    v.src = acF('rev'); v.load();
    try{ v.currentTime = 0; }catch(e){}
    playSnd(v);
  }
}

function acEnded(){
  var v = document.getElementById('ctrlAcVid');
  if(!v) return;
  var ph = v.getAttribute('data-phase');
  if(ph === 'intro'){
    v.setAttribute('data-phase','loop');
    v.poster = acR('mid'); v.setAttribute('poster', acR('mid'));
    v.loop = true; v.setAttribute('loop','loop');
    v.src = acF('loop'); v.load();
    playSilent(v);
    try{ v.playbackRate = fanRate(); }catch(e2){}
  } else if(ph === 'rev'){
    v.style.transition = 'opacity .38s ease';
    v.style.opacity = '0';
    setTimeout(function(){
      var el = document.getElementById('ctrlAcVid');
      if(el){ try{ el.pause(); }catch(e){} if(el.parentNode) el.parentNode.removeChild(el); }
      var st2 = document.querySelector('.cstage'); if(st2) st2.classList.remove('acon');
      try{ paintCtrl(); }catch(e2){}
    }, 450);
  }
}

/* 云端未确认时回滚空调 UI，避免出现"假运行" */
function acFail(txt){
  if(!AC_PEND) return;
  AC_PEND = null;
  ACON = false;
  try{ ctrlAc(false, true, 'rev'); }catch(e){}
  try{ paintCtrl(); }catch(e2){}
  cmdState(txt || '空调未开启', 0, false);
  toast('空调未真正开启：' + (txt || '指令被拒绝'));
}

function ctrlAcClean(){
  var v = document.getElementById('ctrlAcVid');
  if(v){ try{ v.pause(); }catch(e){} if(v.parentNode) v.parentNode.removeChild(v); }
  var st = document.querySelector('.cstage'); if(st) st.classList.remove('acon');
}

/* ---------- 座舱座椅加热 / 通风（按车型能力显隐，同座互斥） ---------- */
var SEAT_META = {
  FL: { label:'主驾', heat:['drvHeatLv','drvHeatSts'], vent:['drvVentSts','drvVentLv'] },
  FR: { label:'副驾', heat:['passHeatLv','passHeatingSts'], vent:['passVentSts','passVentLv'] },
  RL: { label:'左后', heat:['rlHeatLv','rlHeatingSts'], vent:['rlVentSts','rlVentLv'] },
  RR: { label:'右后', heat:['rrHeatLv','rrHeatingSts'], vent:['rrVentSts','rrVentLv'] }
};
function seatClimate(){
  var v = ((LAST || {}).vehicleStatus) || {};
  var add = v.additionalVehicleStatus || {};
  return add.climateStatus || v.climateStatus || {};
}
function seatRawVal(seat, kind){
  var m = SEAT_META[seat]; if(!m) return undefined;
  var keys = m[kind] || [], c = seatClimate();
  for(var i = 0; i < keys.length; i++){
    var x = c[keys[i]];
    if(x !== undefined && x !== null && x !== '') return x;
  }
  return undefined;
}
function seatLevel(seat, kind){
  var x = seatRawVal(seat, kind);
  if(x === undefined) return 0;
  if(x === true) return 1;
  var s = String(x).replace(/\s+/g, '');
  if(/^(true|on|open|yes)$/i.test(s)) return 1;
  var n = num(s);
  if(!isNaN(n)) return n > 0 ? n : 0;
  return 0;
}
function seatOn(seat, kind){ return seatLevel(seat, kind) > 0; }
function seatBool(v){
  if(v === true || v === false) return v;
  if(v === 1 || v === 0) return !!v;
  if(typeof v === 'string'){
    if(/^(true|1|yes|y|on)$/i.test(v.trim())) return true;
    if(/^(false|0|no|n|off)$/i.test(v.trim())) return false;
  }
  return null;
}
function seatCapabilities(){
  var vals = { FL:{heat:undefined,vent:undefined}, FR:{heat:undefined,vent:undefined}, RL:{heat:undefined,vent:undefined}, RR:{heat:undefined,vent:undefined} };
  var global = { heat:null, vent:null };
  var hasExplicit = false;
  var objs = [];
  try{ if(typeof CFG !== 'undefined' && CFG) objs.push(CFG); }catch(e1){}
  try{ if(LAST && LAST.meta) objs.push(LAST.meta); }catch(e2){}
  try{ if(LAST && LAST.vehicle) objs.push(LAST.vehicle); }catch(e3){}
  try{ if(LAST && LAST.vehicleStatus){
    objs.push(LAST.vehicleStatus);
    if(LAST.vehicleStatus.capability) objs.push(LAST.vehicleStatus.capability);
    if(LAST.vehicleStatus.vehicleConfig) objs.push(LAST.vehicleStatus.vehicleConfig);
    if(LAST.vehicleStatus.additionalVehicleStatus && LAST.vehicleStatus.additionalVehicleStatus.capability) objs.push(LAST.vehicleStatus.additionalVehicleStatus.capability);
  } }catch(e4){}
  objs.forEach(function(o){
    if(!o || typeof o !== 'object') return;
    ['FL','FR','RL','RR'].forEach(function(s){
      var hb = seatBool(o['seatHeat' + s + 'Supported']);
      if(hb !== null){ vals[s].heat = hb; hasExplicit = true; }
      var vb = seatBool(o['seatVentilate' + s + 'Supported']);
      if(vb === null) vb = seatBool(o['seatVent' + s + 'Supported']);
      if(vb !== null){ vals[s].vent = vb; hasExplicit = true; }
    });
    var gh = seatBool(o['supportSeatHeat']);
    if(gh === null) gh = seatBool(o['seatHeatSupported']);
    if(gh !== null) global.heat = gh;
    var gv = seatBool(o['supportSeatVent']);
    if(gv === null) gv = seatBool(o['supportSeatVentilate']);
    if(gv === null) gv = seatBool(o['supportSeatVentilation']);
    if(gv === null) gv = seatBool(o['seatVentSupported']);
    if(gv !== null) global.vent = gv;
  });
  if(global.heat !== null){ hasExplicit = true; ['FL','FR'].forEach(function(s){ if(vals[s].heat === undefined) vals[s].heat = global.heat; }); }
  if(global.vent !== null){ hasExplicit = true; ['FL','FR'].forEach(function(s){ if(vals[s].vent === undefined) vals[s].vent = global.vent; }); }
  var caps = { FL:{heat:false,vent:false}, FR:{heat:false,vent:false}, RL:{heat:false,vent:false}, RR:{heat:false,vent:false} };
  if(hasExplicit){
    ['FL','FR','RL','RR'].forEach(function(s){
      caps[s].heat = vals[s].heat === true;
      caps[s].vent = vals[s].vent === true;
    });
    return caps;
  }
  var modelTxt = '';
  try{
    modelTxt = [CFG && CFG.series, CFG && CFG.vehModel, CFG && CFG.vehModelCode, CFG && CFG.vehColor, CFG && CFG.vehColorCode,
                LAST && LAST.meta && LAST.meta.series, LAST && LAST.meta && LAST.meta.modelName, LAST && LAST.meta && LAST.meta.modelCode,
                LAST && LAST.meta && LAST.meta.colorName, LAST && LAST.meta && LAST.meta.colorCode].filter(Boolean).join(' ');
  }catch(e5){}
  /* 2023 款星瑞 2.0TD 只此青绿版（石青）：前排加热 + 前排通风，后排无 */
  if(/FS11|只此青绿|preface|PF19|石青/i.test(modelTxt) || (typeof SIM_MODE !== 'undefined' && SIM_MODE && !modelTxt)){
    caps.FL.heat = caps.FL.vent = true;
    caps.FR.heat = caps.FR.vent = true;
    return caps;
  }
  /* 无显式能力字段的其它车型：仅按前排实有状态字段回退，后排占位键不作为依据 */
  var c = seatClimate();
  ['FL','FR'].forEach(function(s){
    var m = SEAT_META[s];
    caps[s].heat = m.heat.some(function(k){ return c[k] !== undefined && c[k] !== null && c[k] !== ''; });
    caps[s].vent = m.vent.some(function(k){ return c[k] !== undefined && c[k] !== null && c[k] !== ''; });
  });
  return caps;
}
var SEAT_BOUND = false;
function bindSeatButtons(){
  if(SEAT_BOUND) return;
  var layer = document.getElementById('cabinSeatLayer');
  if(!layer) return;
  var bs = layer.querySelectorAll('.cseat-btn');
  if(!bs.length) return;
  SEAT_BOUND = true;
  for(var i = 0; i < bs.length; i++){
    (function(b){
      b.addEventListener('click', function(){
        if(b.classList.contains('busy')){ toast('指令执行中，请稍候'); return; }
        askCmdFor(b.id, b, function(){ actSeat(b.dataset.seat, b.dataset.kind, b); });
      });
    })(bs[i]);
  }
}
function paintSeatUi(){
  bindSeatButtons();
  var layer = document.getElementById('cabinSeatLayer');
  if(!layer) return;
  var caps = seatCapabilities();
  var ids = ['HeatFL','HeatFR','VentFL','VentFR','HeatRL','HeatRR','VentRL','VentRR'];
  for(var i = 0; i < ids.length; i++){
    var b = document.getElementById('seat' + ids[i]);
    if(!b) continue;
    var seat = b.dataset.seat, kind = b.dataset.kind;
    var ok = !!(caps[seat] && caps[seat][kind]);
    b.style.setProperty('display', ok ? '' : 'none', 'important');
    b.setAttribute('aria-hidden', ok ? 'false' : 'true');
    if(!ok) continue;
    var lv = seatLevel(seat, kind), on = lv > 0;
    b.classList.toggle('on', on);
    b.setAttribute('aria-pressed', on ? 'true' : 'false');
    b.classList.remove('st-warn');
    var bb = b.querySelector('b');
    if(bb && !b.classList.contains('busy')) bb.textContent = (kind === 'heat' ? '加热' : '通风');
    var s = b.querySelector('s');
    if(s) s.textContent = on ? (lv + '档') : '';
  }
  var groups = layer.querySelectorAll('.cseat');
  for(var g = 0; g < groups.length; g++){
    var grp = groups[g], st = grp.dataset.seat, cap = caps[st];
    var any = !!(cap && (cap.heat || cap.vent));
    grp.style.setProperty('display', any ? 'flex' : 'none', 'important');
    var fx = layer.querySelector('.cseat-fx[data-seat="' + st + '"]');
    if(fx){
      var hOn = !!(cap && cap.heat && seatOn(st, 'heat'));
      var vOn = !!(cap && cap.vent && seatOn(st, 'vent'));
      fx.classList.toggle('fx-heat', hOn);
      fx.classList.toggle('fx-vent', !hOn && vOn);
    }
  }
}
window.__xrSeatSync = function(){ try{ paintSeatUi(); }catch(e){} };
function actSeat(seat, kind, b){
  var meta = SEAT_META[seat]; if(!meta) return;
  var label = meta.label + (kind === 'heat' ? '座椅加热' : '座椅通风');
  var cur = seatOn(seat, kind), want = !cur;
  var key = (kind === 'heat') ? 'rce.heat' : 'rce.ventilation';
  var otherKind = (kind === 'heat') ? 'vent' : 'heat';
  var params = [{key:key, value:want ? '1' : '0'}, {key:'rce.level', value:want ? '1' : '0'}];
  SEAT_LABEL_NOW = label;
  if(typeof SIM_MODE !== 'undefined' && SIM_MODE){
    var st = simState();
    var keys = meta[kind];
    st.clim[keys[0]] = want ? '1' : '0';
    if(want){
      var okeys = meta[otherKind];
      st.clim[okeys[0]] = '0';
      st.clim[okeys[1]] = '0';
    }
    try{ cmd('RCE', params, 60, false); }catch(e1){}
    btnBusy(b, want ? '开启中' : '关闭中');
    try{ paintCtrl(); }catch(e2){}
    toast('模拟演示 · 未下发');
    return;
  }
  var ok = cmd('RCE', params, 60, false);
  if(ok){
    btnBusy(b, want ? '开启中' : '关闭中');
    toast('正在' + (want ? '开启' : '关闭') + label + '…');
  }
}

/* ---------- 控制动作 ---------- */
function actLock(b){
  var s = snap();
  if(!s.has && !SIM_MODE){ toast('暂无车辆状态，先刷新'); return; }
  var asL = assertOf('lock');
  var cur = (asL !== null) ? asL : s.locked;   /* 以界面状态为准，连点也能正确交替 */
  var want = !cur;
  animMark();
  try{ ctrlCarVideo(cur ? 'unlock' : 'lock'); }catch(e){}
  if(!SIM_MODE){
    PEND = { kind:'lock', want: want, label:'车门' };
    ASSERT.lock = { want: want, until: Date.now() + 26000 };
  } else {
    var st = simState();
    st.safe.doorLockStatusDriver = want ? '1' : '0';
  }
  cmd(cur ? 'RDU' : 'RDL', null, 0, false);
  playAct(cur ? 'unlock' : 'lock');
  btnBusy(b, cur ? '解锁中' : '锁车中');
  toast(SIM_MODE ? '模拟演示 · 未下发' : (cur ? '正在解锁…' : '正在锁车…'));
}
function actWin(b){
  var s = snap();
  if(!s.has && !SIM_MODE){ toast('暂无车辆状态，先刷新'); return; }
  var asW = assertOf('win');
  var shut = (asW !== null) ? !asW : s.winShut;   /* ASSERT.win.want = 期望开启 */
  var wantOpen = !shut;
  if(!SIM_MODE) ASSERT.win = { want: wantOpen, until: Date.now() + 26000 };
  if(shut){
    if(SIM_MODE){ var st = simState(); WIN_KEYS.forEach(function(k){ st.clim[k] = '1'; }); }
    cmd('RWS', [{key:'rws', value:'ventilate'}], 0, false);
    playAct('win-vent');
    btnBusy(b, '微开中');
    toast(SIM_MODE ? '模拟演示 · 未下发' : '正在微开车窗通风…');
  } else {
    if(SIM_MODE){ var st2 = simState(); WIN_KEYS.forEach(function(k){ st2.clim[k] = '2'; }); }
    cmd('RWS', [{key:'rws', value:'all'}], 0, true);
    playAct('win-close');
    btnBusy(b, '关闭中');
    toast(SIM_MODE ? '模拟演示 · 未下发' : '正在关闭全部车窗…');
  }
}
function actWinFull(b){
  var s = snap();
  if(!s.has && !SIM_MODE){ toast('暂无车辆状态，先刷新'); return; }
  if(!SIM_MODE) ASSERT.win = { want: true, until: Date.now() + 26000 };
  if(SIM_MODE){ var st = simState(); WIN_KEYS.forEach(function(k){ st.clim[k] = '1'; }); }
  cmd('RWS', [{key:'rws', value:'window'}], 0, false);
  playAct('win-open');
  btnBusy(b, '全开中');
  toast(SIM_MODE ? '模拟演示 · 未下发' : '正在打开全部车窗…');
}
function actTrunk(b){
  var s = snap();
  var asT = assertOf('trunk');
  var cur = (asT !== null) ? asT : (s.has && s.trunk);
  var want = !cur;
  animMark();
  try{ ctrlCarVideo(want ? 'trunkOpen' : 'trunkClose'); }catch(e){}
  if(!SIM_MODE) ASSERT.trunk = { want: want, until: Date.now() + 26000 };
  else { var st = simState(); st.safe.trunkOpenStatus = want ? '1' : '0'; }
  cmd('RTU', null, 0, !want);
  playAct(want ? 'trunk-open' : 'trunk-close');
  btnBusy(b, want ? '开启中' : '关闭中');
  toast(SIM_MODE ? '模拟演示 · 未下发' : (want ? '正在开启后备箱…' : '正在关闭后备箱…'));
}
/* 模拟模式：双击车模开启/关闭车门、天窗、后备箱，只改本地状态并播放动画，不向车端下发 */
function simAllOpen(st){
  var DOOR_KEYS = [
    'doorOpenStatusDriver',
    'doorOpenStatusPassenger',
    'doorOpenStatusDriverRear',
    'doorOpenStatusPassengerRear'
  ];
  return DOOR_KEYS.every(function(k){ return st.safe[k] === '1'; })
    && String(st.clim.sunroofPos) === '100'
    && st.safe.trunkOpenStatus === '1';
}
function actOpenAllSim(){
  if(!SIM_MODE){ toast('仅模拟模式支持一键开启'); return; }
  var st = simState();
  var DOOR_KEYS = [
    'doorOpenStatusDriver',
    'doorOpenStatusPassenger',
    'doorOpenStatusDriverRear',
    'doorOpenStatusPassengerRear'
  ];
  var wantOpen = !simAllOpen(st);
  if(wantOpen){
    st.safe.doorLockStatusDriver = '0';
    DOOR_KEYS.forEach(function(k){ st.safe[k] = '1'; });
    st.clim.sunroofPos = '100';
    st.safe.trunkOpenStatus = '1';
    try{
      playAct('door-open');
      setTimeout(function(){ playAct('roof-open'); }, 180);
      setTimeout(function(){ playAct('trunk-open'); }, 360);
    }catch(e){}
    toast('模拟演示 · 车门、天窗、后备箱已开启');
  }else{
    st.safe.doorLockStatusDriver = '1';
    DOOR_KEYS.forEach(function(k){ st.safe[k] = '0'; });
    st.clim.sunroofPos = '0';
    st.safe.trunkOpenStatus = '0';
    try{
      playAct('door-close');
      setTimeout(function(){ playAct('roof-close'); }, 180);
      setTimeout(function(){ playAct('trunk-close'); }, 360);
    }catch(e){}
    toast('模拟演示 · 车门、天窗、后备箱已关闭');
  }
  try{ paintCtrl(); }catch(e){}
}
function actAc(b){
  var want = !acOnNow();
  ACON = want;
  RAPID = '';
  if(!SIM_MODE) AC_PEND = { want: want, label:'空调' };
  else { var st = simState(); st.clim.preClimateActive = want ? '1' : '0'; }
  btnBusy(b, want ? '开启中' : '关闭中');
  try{ ctrlAc(want); }catch(e){}
  /* 开启时按座舱当前温度下发；风量/风向沿用汽车端最近一次设定 */
  var rt = want ? acCurrentTemp() : acRecentTemp(), rf = acRecentFan(), rd = acRecentDir();
  var ps;
  if(want){
    AC_TEMP_LOCAL = false;
    AC_TEMP_PEND = { t:rt, until:Date.now() + 15000 };
    ps = [{key:'rce.conditioner', value:'1'}, {key:'rce.temp', value:String(rt)}, {key:'rce.fan', value:String(rf)}];
    if(rd) ps.push({key:'rce.wind', value:String(rd)});
  } else {
    AC_TEMP_LOCAL = false;
    AC_TEMP_PEND = null;
    ps = [{key:'rce.conditioner', value:'1'}];
  }
  try{ cmd('RCE', ps, 60, !want); }catch(e){}
  playAct(want ? 'ac-on' : 'ac-off');
  toast(SIM_MODE ? '模拟演示 · 未下发' : (want ? ('空调 ' + rt + '℃ 开启中…') : '正在关闭空调…'));
  setTimeout(function(){ try{ paintCtrl(); }catch(e){} }, 300);
}
function actStart(b){
  var s = snap();
  var asE = assertOf('engine');
  var cur = (asE !== null) ? asE : s.engine;
  var want = !cur;
  if(!SIM_MODE){
    PEND = { kind:'engine', want: want, label:'发动机' };
    ASSERT.engine = { want: want, until: Date.now() + 26000 };
  } else { var st = simState(); st.basic.engineStatus = want ? 'engine_on' : 'engine_off'; }
  var viaBle = engineStartDispatch(want);
  playAct(want ? 'welcome' : 'off');
  btnBusy(b, want ? '启动中' : '熄火中');
  toast(SIM_MODE ? '模拟演示 · 未下发'
    : (want ? (viaBle ? '蓝牙授权启动已下发' : '正在启动发动机…')
            : (viaBle ? '蓝牙授权熄火已下发' : '正在熄火…')));
}
/* b1106 · 启动/熄火固定走云端 RES。
   车边蓝牙只负责解闭锁和 PE 使能：旧逻辑在已认证时改发 DK2.0 的 authorized_start，
   我们的物料是 DK1.5，车端当未知指令丢掉，还把云端 RES 一起拦掉了。 */
function engineStartDispatch(want){
  try{ cmd('RES', null, 60, !want); }catch(e){}
  return false;
}
function actFind(b){
  cmd('RHL', [{key:'rhl', value:'horn-light-flash'}], 6, false);
  playAct('hazard');
  btnBusy(b, '鸣笛中');
  toast(SIM_MODE ? '模拟演示 · 未下发' : '寻车鸣笛已下发');
}

(function(){
  var acts = { tLock:actLock, tWin:actWin, tTrunk:actTrunk, tAc:actAc, tStart:actStart, tFind:actFind };
  try{ window.__xrActs = acts; }catch(e){}
  Object.keys(acts).forEach(function(id){
    var b = $(id);
    if(!b) return;
    b.onclick = function(){
      if(b.__lp){ b.__lp = false; return; }
      if(b.classList.contains('busy')){ toast('指令执行中，请稍候'); return; }
      askCmdFor(id, b, acts[id]);
    };
  });
})();

/* b874 · 模拟模式：双击 3D 车模切换全开/全关；座舱页保留座椅热点交互 */
window.addEventListener('message', function(e){
  var d = e.data;
  if(!d || d.type !== 'sim-car-dblclick' || !SIM_MODE) return;
  var ctrl = document.getElementById('car3dCtrl');
  if(ctrl && e.source === ctrl.contentWindow){
    var activeTab = document.querySelector('#ctrlTabs .ctl-tab.on');
    if(activeTab && activeTab.getAttribute('data-grp') === 'cabin') return;
  }
  try{ actOpenAllSim(); }catch(err){}
});

/* ---------- 车窗长按：全开 ---------- */
(function(){
  var b = $('tWin');
  if(!b) return;
  var timer = null, fired = false, sx = 0, sy = 0;
  function clear(){ if(timer){ clearTimeout(timer); timer = null; } }
  b.addEventListener('touchstart', function(e){
    if(e.touches.length !== 1) return;
    fired = false;
    sx = e.touches[0].clientX; sy = e.touches[0].clientY;
    clear();
    timer = setTimeout(function(){
      fired = true; b.__lp = true;
      if(!b.classList.contains('busy')){
        confirmSheet('确认全开车窗？', '四个车窗将全部降下，请确认车内侧与后方安全。', '下发',
          function(){ actWinFull(b); });
      }
    }, 620);
  }, {passive:true});
  b.addEventListener('touchmove', function(e){
    if(e.touches.length !== 1) return;
    var dx = Math.abs(e.touches[0].clientX - sx), dy = Math.abs(e.touches[0].clientY - sy);
    if(dx > 12 || dy > 12) clear();
  }, {passive:true});
  function end(){ clear(); if(fired){ setTimeout(function(){ b.__lp = false; }, 900); } }
  b.addEventListener('touchend', end, {passive:true});
  b.addEventListener('touchcancel', end, {passive:true});
})();

/* ---------- 温度调节 ---------- */
var TSTEP_AT = 0;
function tempStep(delta){
  var now = Date.now();
  if(now - TSTEP_AT < 700) return;
  TSTEP_AT = now;
  var cur = PREFS.preTemp || 23;
  var t = Math.min(30, Math.max(16, cur + delta));
  if(t === cur){ toast('已经是' + (delta > 0 ? '最高' : '最低') + '温度'); return; }
  /* 点了先弹确认，只有按「下发」才改温度、才出动画 */
  confirmSheet('确认调到 ' + t + '℃？', '空调温度将切到 ' + t + '℃，风量保持当前档位。', '下发', function(){
    PREFS.preTemp = t; savePrefs();
    RAPID = '';
    setT('acTempV', String(t));
    ACON = true;
    try{ if(!document.getElementById('ctrlAcVid')) ctrlAc(true, true, 'loop'); }catch(e){}
    try{ cmd('RCE', [{key:'rce', value: String(t)}], 60, false); }catch(e){}
    var card = $('acCard');
    if(card){
      card.classList.add('pulse');
      setTimeout(function(){ card.classList.remove('pulse'); }, 700);
    }
    toast('空调 ' + t + '℃，下发给车端');
  });
}
(function(){
  var m = $('tMinus'), p = $('tPlus');
  if(m) m.onclick = function(){ tempStep(-1); };
  if(p) p.onclick = function(){ tempStep(1); };
})();

/* b579 · 首页空调卡「极速升温 / 极速降温」：端点温度 + 最大风量，走同一条 RCE 指令 */
function acMax(mode, b){
  var key = (mode === 'heat') ? 'heat30' : 'cool16';
  if(rapidNow() === key){ rapidOff(b); return; }
  var t = (mode === 'heat') ? 30 : 16;
  PREFS.preTemp = t; PREFS.fan = 7; savePrefs();
  RAPID = key;
  ACON = true; AC_PEND = { want:true, label:'空调' };
  if(b) btnBusy(b, mode === 'heat' ? '升温中' : '降温中');
  try{ ctrlAc(true); }catch(e){}
  try{ cmd('RCE', [{key:'rce', value:String(t)}], 60, false); }catch(e){}
  playAct('ac-on', mode === 'heat' ? 'heat' : 'cool');
  toast(mode === 'heat' ? '极速升温 · 30℃ 最大暖风已下发' : '极速降温 · 16℃ 最大冷风已下发');
  setTimeout(function(){ try{ paintCtrl(); }catch(e){} }, 260);
}
try{ window.__xrAcMax = acMax; }catch(e){}

/* ---------- 车模两侧空调滑杆 ---------- */
function acAirRGB(t){
  var blue = [53, 198, 255], yellow = [255, 210, 63], orange = [255, 110, 40];
  var k, a, b;
  if(t <= 24){
    k = Math.max(0, Math.min(1, (t - 16) / 8));
    a = blue; b = yellow;
  } else {
    k = Math.max(0, Math.min(1, (t - 24) / 6));
    a = yellow; b = orange;
  }
  return 'rgb(' + Math.round(a[0] + (b[0] - a[0]) * k) + ','
    + Math.round(a[1] + (b[1] - a[1]) * k) + ','
    + Math.round(a[2] + (b[2] - a[2]) * k) + ')';
}
function paintAcSliders(){
  var t0 = PREFS.preTemp || 23;
  var f = Math.max(1, Math.min(7, PREFS.fan || 4));
  var tv = $('acTempNum'), tk = $('acTempKnob'), tf = $('acTempFill');
  if(tv) tv.textContent = String(t0);
  var cv = $('cabinTempVal');
  if(cv) cv.textContent = String(t0);
  var q = Math.max(0, Math.min(1, (t0 - 16) / 14));
  if(tk) tk.style.bottom = (q * 100).toFixed(2) + '%';
  if(tf) tf.style.height = (q * 100).toFixed(2) + '%';
  var fv = $('acFanNum'), fk = $('acFanKnob'), ff = $('acFanFill');
  if(fv) fv.textContent = String(f);
  var q2 = Math.max(0, Math.min(1, (f - 1) / 6));
  if(fk) fk.style.bottom = (q2 * 100).toFixed(2) + '%';
  if(ff) ff.style.height = (q2 * 100).toFixed(2) + '%';
  var air = $('acAir');
  var c = acAirRGB(t0);
  if(air) air.style.backgroundColor = c;
  if(tf) tf.style.background = 'linear-gradient(180deg, rgba(255,255,255,.06) 0%, ' + c + ' 100%)';
  if(tk) tk.style.background = c;
  if(ff) ff.style.background = 'linear-gradient(180deg, rgba(255,255,255,.06) 0%, ' + c + ' 100%)';
  if(fk) fk.style.background = c;
}
function acValAt(id, min, max, clientY){
  var b = $(id);
  if(!b) return min;
  var r = b.getBoundingClientRect();
  var f = 1 - (clientY - r.top) / (r.height || 1);
  f = Math.max(0, Math.min(1, f));
  return min + Math.round(f * (max - min));
}
function acTempApply(t){
  PREFS.preTemp = t; savePrefs();
  if(!acOnNow()) AC_TEMP_LOCAL = true;
  paintAcSliders();
  try{
    if(window.Car3d && window.Car3d.setAc && acOnNow()){
      window.Car3d.setAc(true, t);
    }
  }catch(e){}
}
function acTempCommit(){
  var t = acCurrentTemp();
  /* 空调关闭时只保存预选温度，不单独下发；开启空调时随开启指令一起发送 */
  if(!acOnNow()){
    AC_TEMP_LOCAL = true;
    PREFS.preTemp = t;
    try{ savePrefs(); }catch(e){}
    paintAcSliders();
    return false;
  }
  AC_TEMP_LOCAL = false;
  ACON = true;
  AC_TEMP_PEND = { t:t, until:Date.now() + 15000 };
  try{ if(!document.getElementById('ctrlAcVid')) ctrlAc(true, true, 'loop'); }catch(e){}
  try{ cmd('RCE', [{key:'rce', value: String(t)}], 60, false); }catch(e){}
  toast('空调 ' + t + '℃，已下发给车端');
  return true;
}
function acFanApply(n){
  PREFS.fan = n; savePrefs();
  paintAcSliders();
  var v = document.getElementById('ctrlAcVid');
  if(v){ try{ v.playbackRate = fanRate(); }catch(e){} }
}
function acFanCommit(){
  var n = Math.max(1, Math.min(7, PREFS.fan || 4));
  toast('风力 ' + n + ' 档 · 车舱动效已同步');
}
(function(){
  function bind(id, min, max, onChange, onDone){
    var b = $(id);
    if(!b) return;
    var drag = false;
    var last = null;
    function yOf(ev){
      var t = (ev.touches && ev.touches[0]) ? ev.touches[0] : ev;
      return t.clientY;
    }
    function move(ev){
      var v = acValAt(id, min, max, yOf(ev));
      if(v !== last){ last = v; onChange(v); }
    }
    b.addEventListener('touchstart', function(e){
      drag = true; last = null; move(e);
      if(e.cancelable) e.preventDefault();
    }, {passive:false});
    b.addEventListener('touchmove', function(e){
      if(!drag) return;
      move(e);
      if(e.cancelable) e.preventDefault();
    }, {passive:false});
    function end(){
      if(!drag) return;
      drag = false;
      onDone();
    }
    b.addEventListener('touchend', end, false);
    b.addEventListener('touchcancel', end, false);
  }
  bind('acTempSl', 16, 30, function(v){
    if(v !== (PREFS.preTemp || 23)) acTempApply(v);
  }, acTempCommit);
  bind('acFanSl', 1, 7, function(v){
    if(v !== (PREFS.fan || 4)) acFanApply(v);
  }, acFanCommit);
})();

/* ---------- 风力档位 ---------- */
function paintFan(){
  paintAcSliders();
}
function setFan(n){
  PREFS.fan = Math.max(1, Math.min(7, n)); savePrefs();
  RAPID = '';
  paintFan();
  var v = document.getElementById('ctrlAcVid');
  if(v){ try{ v.playbackRate = fanRate(); }catch(e){} }
  var card = $('acCard');
  if(card){ card.classList.add('pulse'); setTimeout(function(){ card.classList.remove('pulse'); }, 700); }
  toast('风力 ' + (n === 1 ? '低' : (n === 3 ? '高' : '中')) + ' · 车舱动效已同步');
}
(function(){
  [1, 2, 3].forEach(function(n){
    var b = $('fan' + n);
    if(b) b.onclick = function(){
      var lb = n === 1 ? '低' : (n === 3 ? '高' : '中');
      confirmSheet('确认切到' + lb + '风？',
        '风量将切到 ' + n + ' 挡，车舱动效随后同步。', '下发',
        function(){ setFan(n); });
    };
  });
  paintFan();
})();

/* ---------- 快捷指令 ---------- */
(function(){
  var aw = $('awayBtn');
  if(aw) aw.onclick = function(){
    if(aw.classList.contains('busy')) return;
    confirmSheet('确认一键离车？', '将依次关窗、关空调、锁车，全程约 10 秒。', '开始',
      function(){ actAway(aw); });
  };
  var c = $('coolBtn');
  if(c) c.onclick = function(){
    if(rapidNow() === 'cool18'){
      confirmSheet('确认关闭极速制冷？', '空调与压缩机将停止，车舱回到常温。', '下发',
        function(){ rapidOff(c); });
      return;
    }
    var run = function(){
      PREFS.preTemp = 18; PREFS.fan = 7; savePrefs();
      RAPID = 'cool18';
      ACON = true;
      if(!SIM_MODE) AC_PEND = { want: true };
      else { var st18 = simState(); st18.clim.preClimateActive = '1'; }
      try{ cmd('RCE', [{key:'rce', value:'18'}], 60, false); }catch(e){}
      playAct('ac-on', 'cool');
      pillFlash(c);
      toast(SIM_MODE ? '模拟演示 · 未下发' : '一键降温 · 18℃ 强风已下发');
      setTimeout(function(){ try{ paintCtrl(); }catch(e){} }, 260);
    };
    confirmSheet('确认一键降温？', '空调将切到 18℃、7 挡强风，风量较大。', '下发', run);
  };
  var v = $('heatBtn');
  if(v) v.onclick = function(){
    if(rapidNow() === 'heat28'){
      confirmSheet('确认关闭极速制热？', '空调与压缩机将停止，车舱回到常温。', '下发',
        function(){ rapidOff(v); });
      return;
    }
    var run = function(){
      PREFS.preTemp = 28; PREFS.fan = 5; savePrefs();
      RAPID = 'heat28';
      ACON = true;
      if(!SIM_MODE) AC_PEND = { want: true };
      else { var st28 = simState(); st28.clim.preClimateActive = '1'; }
      try{ cmd('RCE', [{key:'rce', value:'28'}], 60, false); }catch(e){}
      playAct('ac-on', 'heat');
      pillFlash(v);
      toast(SIM_MODE ? '模拟演示 · 未下发' : '一键升温 · 28℃ 暖风已下发');
      setTimeout(function(){ try{ paintCtrl(); }catch(e){} }, 260);
    };
    confirmSheet('确认一键升温？', '空调将切到 28℃、5 挡暖风。', '下发', run);
  };
})();

/* ---------- 圆钮快控：点击执行 / 长按更换 ---------- */
(function(){
  var ICONS = {
    lock:'<g transform="translate(0.5383 0.5383) scale(0.022461)" fill="currentColor" stroke="currentColor" stroke-width="20.035" stroke-linejoin="round" stroke-linecap="round"><path d="M725.056 392.064L306.048 392c-29.632 0-44.8 2.944-60.64 11.392-14.592 7.808-26.208 19.424-34.016 34.016-7.744 14.496-10.88 28.48-11.328 53.536L200 813.952c0 29.632 2.944 44.8 11.392 60.64 7.808 14.592 19.424 26.208 34.016 34.016 15.808 8.448 31.008 11.392 60.64 11.392h411.904c29.632 0 44.8-2.944 60.64-11.392 14.592-7.808 26.208-19.424 34.016-34.016 8.448-15.808 11.392-31.008 11.392-60.64v-315.904c0-29.632-2.944-44.8-11.392-60.64a82.144 82.144 0 0 0-34.016-34.016c-14.496-7.744-28.48-10.88-53.536-11.328z m-7.104 47.936c22.4 0 30.08 1.472 37.984 5.696 6.24 3.36 11.008 8.128 14.368 14.368 3.456 6.464 5.056 12.8 5.536 27.136l0.16 10.848v315.904l-0.16 10.848c-0.48 14.336-2.08 20.672-5.536 27.136a34.176 34.176 0 0 1-14.368 14.368c-6.464 3.456-12.8 5.056-27.136 5.536l-10.848 0.16H306.048l-10.848-0.16c-14.336-0.48-20.672-2.08-27.136-5.536a34.176 34.176 0 0 1-14.368-14.368c-3.456-6.464-5.056-12.8-5.536-27.136l-0.16-10.848v-315.904c0-22.4 1.472-30.08 5.696-37.984 3.36-6.24 8.128-11.008 14.368-14.368 7.168-3.84 14.208-5.408 32.224-5.664l417.664-0.032z" fill="currentColor" /><path d="M512 104a184 184 0 0 1 183.872 176.96l0.128 7.04v128h-48V288a136 136 0 0 0-271.84-6.592L376 288v128h-48V288A184 184 0 0 1 512 104z" fill="currentColor" /><path d="M552 544v192h-48v-192z" fill="currentColor" /></g>',
    win:'<g transform="translate(0.3237 0.0123) scale(0.022805)" fill="currentColor" stroke="currentColor" stroke-width="22.372" stroke-linejoin="round" stroke-linecap="round"><path d="M888 552H140.32v266.368c0 18.08 1.92 28.16 7.584 38.72 5.344 9.984 13.312 17.984 23.296 23.328 10.56 5.632 20.672 7.584 38.752 7.584h608.416c18.08 0 28.16-1.952 38.72-7.584 9.984-5.344 17.984-13.344 23.328-23.328 5.632-10.56 7.584-20.64 7.584-38.72V552z m-699.712 48h651.68v222.08l-0.192 5.44a21.504 21.504 0 0 1-0.8 4.832l-0.896 2.112a8.384 8.384 0 0 1-3.616 3.616l-2.112 0.896a21.504 21.504 0 0 1-4.8 0.8l-5.504 0.192H206.24l-5.44-0.192a15.648 15.648 0 0 1-6.944-1.696 8.384 8.384 0 0 1-3.616-3.616l-0.512-0.992a12.16 12.16 0 0 1-0.736-2.4l-0.448-3.52-0.224-5.504-0.032-222.048z" fill="currentColor" /><path d="M792.8 168a95.232 95.232 0 0 1 95.04 89.6l0.16 5.6V576h-48V263.2c0-24.512-18.72-44.704-42.656-46.976l-4.544-0.224H418.336c-15.04 0-29.088 7.168-37.92 19.104l-2.752 4.16-196.992 334.656-41.344-24.32 196.96-334.688a95.232 95.232 0 0 1 75.776-46.72l6.272-0.192h374.464z" fill="currentColor" /><path d="M888 600V283.808H485.664c-21.024 0-40.512 11.104-51.264 29.216L264.224 600H888z m-48.032-268.192v220.192H348.48l127.2-214.496a11.616 11.616 0 0 1 9.984-5.696H840z" fill="currentColor" /><path d="M612.672 384.8a16 16 0 0 1 20.416-1.856l2.24 1.856 67.84 67.872a16 16 0 0 1-20.384 24.48l-2.24-1.824-56.544-56.576-56.576 56.576a16 16 0 0 1-20.416 1.824l-2.208-1.824a16 16 0 0 1-1.856-20.416l1.856-2.24 67.872-67.84z" fill="currentColor" /><path d="M640 400v128h-32v-128z" fill="currentColor" /></g>',
    winfull:'<path d="M9.2 4.2H6.1A1.9 1.9 0 0 0 4.2 6.1v3.1" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M4.2 14.8v3.1a1.9 1.9 0 0 0 1.9 1.9h3.1" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M14.8 4.2h3.1a1.9 1.9 0 0 1 1.9 1.9v3.1" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M19.8 14.8v3.1a1.9 1.9 0 0 1-1.9 1.9h-3.1" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M4.6 4.6l4.2 4.2M19.4 4.6l-4.2 4.2M4.6 19.4l4.2-4.2M19.4 19.4l-4.2-4.2" fill="none" stroke="currentColor" stroke-width="1.8"/>',
    trunk:'<g transform="translate(0.5118 1.0659) scale(0.021644)" fill="currentColor" stroke="currentColor" stroke-width="15.896" stroke-linejoin="round" stroke-linecap="round"><path d="M261.536 696v48H144v-48h117.536zM142.976 280.96l2.048-47.936 56.512 2.592 26.528 1.344 61.344 3.456 54.368 3.616 38.464 3.072 25.984 2.368 23.488 2.464 21.088 2.528 18.624 2.624 16.224 2.72 13.824 2.816 7.904 1.92 6.848 1.952c3.168 1.024 5.92 2.016 8.32 3.072 9.568 4.16 20.416 11.52 32.672 22.208l9.472 8.64c9.728 9.248 20.256 20.384 31.616 33.376l11.68 13.664 12.256 14.912c4.16 5.184 8.448 10.592 12.832 16.192l13.44 17.504 14.08 18.752 14.688 20.064 7.584 10.528c8.992 12.544 14.592 34.432 18.496 68.16l1.696 16.416c0.544 6.176 2.56 12.128 5.76 17.344l2.656 3.808c12.928 16.32 18.88 41.728 19.712 77.12l0.096 9.024v18.72a88 88 0 0 1-82.624 87.84l-5.376 0.16H529.92v-48h115.36a40 40 0 0 0 39.808-35.904l0.192-4.096v-18.72c0-30.208-3.936-49.408-9.472-56.384a88 88 0 0 1-18.56-46.528l-0.64-6.72-1.408-12.352-1.536-10.944-1.6-9.408-1.6-7.872c-1.6-7.04-3.2-11.712-4.608-13.696l-7.008-9.696-13.568-18.56-12.992-17.376a1728 1728 0 0 0-6.272-8.224l-12.128-15.584-11.52-14.4a1077.888 1077.888 0 0 0-5.504-6.752l-10.56-12.576-9.952-11.392-4.736-5.248-8.96-9.536a319.936 319.936 0 0 0-12.224-12.032l-7.296-6.464a77.632 77.632 0 0 0-17.696-11.936l-1.984-0.8-4.8-1.6a110.848 110.848 0 0 0-2.816-0.768l-6.528-1.6-7.616-1.536-8.768-1.568-15.232-2.336-17.728-2.272-27.52-3.008-31.872-2.976-26.752-2.144-49.984-3.52-56.64-3.392-63.2-3.232-41.024-1.856z" fill="currentColor" /><path d="M845.952 329.568c13.952 30.816 22.432 82.208 20.704 128.896-1.12 30.56-9.6 74.176-25.44 131.52l-3.52 12.48-46.144-13.12 6.016-21.792 2.752-10.368 4.896-19.616c8.288-34.56 12.8-61.6 13.472-80.864 1.376-36.896-4.8-77.536-14.24-102.048l-2.24-5.344 43.744-19.744z" fill="currentColor" /><path d="M755.264 368.896l55.968-86.208 97.92 52.416a24 24 0 0 1-19.68 43.648l-2.976-1.344-59.04-31.616-31.936 49.248a24 24 0 0 1-30.336 8.64l-2.88-1.6a24 24 0 0 1-8.64-30.336l1.6-2.848z" fill="currentColor" /><path d="M496.992 279.648l273.568-155.968 53.76 92.8-41.504 24.064-29.888-51.584-232.16 132.384zM400.768 584.992a152 152 0 1 0 0 304 152 152 0 0 0 0-304z m0 48a104 104 0 1 1 0 208 104 104 0 0 1 0-208z" fill="currentColor" /></g>',
    ac:'<g transform="translate(1.3093 1.3093) scale(0.020950)" fill="currentColor" stroke="currentColor" stroke-width="14.932" stroke-linejoin="round" stroke-linecap="round"><path d="M617.024 525.696l5.856 3.232 42.88 22.176 7.84 4.256 6.592 3.84 3.008 1.92 5.824 3.84c91.008 63.104 120.768 167.808 67.872 252.352-35.648 56.96-109.6 91.2-180.064 92.864l-7.52 0.032c-32.576-0.32-64.064-7.776-90.272-23.328-68.928-40.864-79.872-106.624-26.336-161.056l4.896-4.768c28.288-26.528 42.944-55.84 47.04-92.704a14.784 14.784 0 0 0-2.304-10.656l-1.568-1.568-3.488 5.44-3.776 6.432c-35.136 91.84-109.024 145.888-189.504 148.96l-7.136 0.128a197.312 197.312 0 0 1-57.6-8.64c-89.632-27.2-142.016-132.64-120.768-235.424 13.408-64.896 46.88-100.864 90.24-103.936l4.704-0.192c24.704-0.384 52.384 9.6 81.28 30.656l7.232 5.504c22.528 17.728 39.456 28.096 58.72 35.04 10.4 3.776 20.768 5.856 29.248 5.952l4.8-0.16c5.376-0.48 7.904-1.472 9.152-2.88l1.12-1.664 0.96-1.312c0-0.16-0.064-0.32-0.32-0.48l-7.008-3.04-24.832-11.648-4.832-2.56c-101.216-54.976-147.712-126.88-123.424-229.056 19.616-82.272 104.928-138.208 199.52-139.456h7.904c7.936 0.192 15.904 0.704 23.904 1.664 113.376 13.312 148.8 88.224 86.528 179.808l-9.216 13.248-5.024 7.84-5.12 8.672-5.6 10.016-9.76 18.56-6.016 11.712c-9.344 18.304-6.72 37.888 1.152 41.696l2.432 1.28a1.504 1.504 0 0 0 0.704 0.192l0.48-0.16 0.384-0.416 1.024-1.728 7.072-13.984 7.776-15.744 1.6-2.944c45.76-82.016 109.056-129.952 176.736-134.016l7.04-0.256a164.416 164.416 0 0 1 56.864 9.472c87.808 30.688 140.928 142.784 119.584 244.832-13.28 63.648-48.128 98.752-92.384 101.536l-4.8 0.16c-25.152 0.288-53.12-9.632-81.792-30.4l-7.168-5.44c-30.4-23.84-59.232-36.736-81.408-37.536h-4.64c-6.048 0.32-11.52 1.568-16.288 3.84z m-20.704-43.296c41.92-20.064 94.4-4.352 145.952 34.112l6.72 5.12c56.8 44.608 95.104 31.168 109.536-37.92 16.832-80.448-25.376-167.68-88.448-189.664-62.976-22.016-128.384 10.624-178.08 94.528l-5.92 10.4-9.664 19.52-4.16 8.128a46.464 46.464 0 0 1-9.376 14.08c-3.2 3.456-6.72 6.304-10.432 8.64v-0.128l-2.752-1.696a74.336 74.336 0 0 0-57.536-7.52l-3.136 0.96c-24.512-21.824-25.76-60.736-11.392-92.704l2.304-4.8 9.664-18.816 6.528-12.224 5.76-10.464 5.344-9.12 5.184-8.192 5.248-7.808 2.72-3.84c46.4-64.448 30.336-100.544-49.12-109.888-85.12-9.952-163.52 36.192-179.008 101.28-17.376 72.96 10.016 124.736 91.52 171.264l9.152 5.088 4.416 2.176 15.264 7.04 5.824 2.784 9.536 4.384 1.952 1.056c8.128 4.32 10.112 5.376 16.16 18.784l-0.864 1.6a74.368 74.368 0 0 0-5.216 53.28l0.64 2.24c-9.344 11.84-21.792 16.992-36.512 19.04l-5.088 0.576c-16.896 1.504-36.16-1.728-54.688-8.448-21.6-7.808-40.608-18.656-63.36-35.776l-8.736-6.72c-56.96-44.928-91.872-31.936-106.752 40-16.64 80.512 23.936 160.416 87.712 179.776 79.68 24.192 160.256-19.648 195.456-111.68l1.568-3.616 2.4-4.416 1.728-2.944a169.6 169.6 0 0 1 7.072-11.232c2.624-3.776 5.696-7.04 9.088-9.792l3.52-2.528a74.592 74.592 0 0 0 57.792 7.68l3.648-1.184c13.632 13.44 18.944 32.256 16.864 50.848-5.024 45.28-22.88 82.944-54.88 115.52l-7.04 6.912c-35.072 32.864-31.04 63.328 13.088 89.504 62.4 37.024 173.12 9.472 212.704-53.76 36.928-59.04 18.368-132.96-48-182.688l-8.704-6.176-4.576-2.912-8.64-4.928-7.776-4.16-36.832-18.944-8.512-4.672a47.68 47.68 0 0 1-17.312-16.8l0.608-0.864a74.336 74.336 0 0 0 8.96-51.104l-1.728-7.456c3.488-3.456 7.712-6.4 12.608-8.736z" fill="currentColor" /><path d="M512 387.552a124.448 124.448 0 1 1 0 248.896 124.448 124.448 0 0 1 0-248.896z m0 48a76.448 76.448 0 1 0 0 152.896 76.448 76.448 0 0 0 0-152.896z" fill="currentColor" /></g>',
    find:'<g transform="translate(1.1458 1.9081) scale(0.021271)" fill="currentColor" stroke="currentColor" stroke-width="24.021" stroke-linejoin="round" stroke-linecap="round"><path d="M711.872 288a93.12 93.12 0 0 1 82.336 49.632l91.04 172.448c7.04 13.376 10.752 28.32 10.752 43.456v273.12c0 20.64-16.704 37.344-37.344 37.344h-124.16a31.104 31.104 0 0 1-31.104-31.104v-49.728H320.64v49.728a31.104 31.104 0 0 1-31.136 31.104h-124.16A37.344 37.344 0 0 1 128 826.656v-273.12c0-15.136 3.68-30.08 10.752-43.456l91.04-172.448A93.12 93.12 0 0 1 312.128 288h399.744z m0 48.864H312.128c-14.912 0-28.704 7.52-36.832 19.776l-2.272 3.808-91.04 172.448c-2.688 5.088-4.352 10.624-4.896 16.32l-0.224 4.32v261.568h94.848v-80.8H752.32l-0.032 80.8h94.848v-261.568c0-5.76-1.088-11.456-3.264-16.736l-1.824-3.904-91.04-172.448a44.224 44.224 0 0 0-34.656-23.36l-4.448-0.224z" fill="currentColor" /><path d="M175.456 441.088a22.912 22.912 0 0 1 4.192 45.536l-3.104 0.288-40.96 0.96a22.912 22.912 0 0 1-4.256-45.504l3.104-0.256 41.024-1.024zM832.416 441.088l56.96 0.992a22.912 22.912 0 0 1 2.336 45.664l-3.104 0.16-57.024-0.992a22.912 22.912 0 0 1-2.304-45.664l3.136-0.16z" fill="currentColor" /><path d="M300.8 163.808a22.912 22.912 0 0 1 29.568-2.432l2.816 2.432 60 60a22.912 22.912 0 0 1-29.536 34.816l-2.848-2.432L300.8 196.192a22.912 22.912 0 0 1 0-32.384zM723.2 163.808a22.912 22.912 0 0 0-29.568-2.432l-2.816 2.432-60 60a22.912 22.912 0 0 0 29.536 34.816l2.848-2.432L723.2 196.192a22.912 22.912 0 0 0 0-32.384zM512 89.6c11.584 0 21.184 8.608 22.72 19.776l0.192 3.136v97.472a22.912 22.912 0 0 1-45.6 3.136l-0.224-3.136V112.544c0-12.672 10.24-22.912 22.912-22.912z" fill="currentColor" /><path d="M761.28 522.24a22.912 22.912 0 0 1 16.352 42.688l-2.88 1.088-96 29.504-6.688 0.992-319.68 0.256-6.72-0.992-96.352-29.472a22.912 22.912 0 0 1 10.368-44.512l3.008 0.704 93.088 28.448 312.768-0.256 92.736-28.48z" fill="currentColor" /></g>',
    start:'<g transform="translate(2.1059 2.1059) scale(0.019389)" fill="currentColor" stroke="currentColor" stroke-width="17.668" stroke-linejoin="round" stroke-linecap="round"><path d="M480 512h64V64h-64v448zM320 172.8l32 57.6c-115.2 57.6-192 179.2-192 313.6C160 736 320 896 512 896s352-160 352-352c0-134.4-76.8-256-192-313.6l32-57.6c134.4 70.4 224 211.2 224 371.2 0 230.4-185.6 416-416 416s-416-185.6-416-416C96 384 185.6 243.2 320 172.8z" fill-opacity=".9" /></g>',
    /* b1405 · 直接复用蓝牙钥匙卡片的经典蓝牙符文图标 */
    key:'<path d="M6.6 6.9L17.4 17.1 12 22.4V1.6l5.4 5.3L6.6 17.1" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/>'
  };
  var DEFS = [
    {id:'lock',   n:'车门',      base:'tLock',  sub:'已锁',   svg:ICONS.lock},
    {id:'win',    n:'车窗',      base:'tWin',   sub:'已关',   svg:ICONS.win},
    {id:'winfull',n:'车窗全开',  base:'',       sub:'四窗降下',svg:ICONS.winfull},
    {id:'trunk',  n:'后备箱',    base:'tTrunk', sub:'已关',   svg:ICONS.trunk},
    {id:'ac',     n:'空调',      base:'tAc',    sub:'已关闭', svg:ICONS.ac},
    {id:'find',   n:'寻车',      base:'tFind',  sub:'鸣笛闪灯',svg:ICONS.find},
    {id:'start',  n:'启动',      base:'tStart', sub:'已熄火', svg:ICONS.start},
    {id:'key',    n:'蓝牙钥匙',  base:'',       sub:'开始连接',svg:ICONS.key}
  ];
  function def(id){ for(var i=0;i<DEFS.length;i++){ if(DEFS[i].id===id) return DEFS[i]; } return null; }
  function loadPlus(){ try{ return localStorage.getItem('xrPlus') || ''; }catch(e){ return ''; } }
  var lastPlusIcon = '';
  function bleKeyConnected(){
    try{ return !!(window.__xrBleKeyConnected && window.__xrBleKeyConnected()); }catch(e){ return false; }
  }
  function syncPlusKey(force){
    var sel = loadPlus();
    var connected = bleKeyConnected();
    var g = $('adGrid');
    if(g && g.querySelector){
      var kb = g.querySelector('.ad-i[data-id="key"]');
      if(kb && kb.__conn !== connected){
        kb.__conn = connected;
        if(connected) kb.classList.add('is-key-on'); else kb.classList.remove('is-key-on');
      }
    }
    if(sel !== 'key'){ lastPlusIcon = ''; return connected; }
    var want = connected ? 'keyon' : 'key';
    if(force || lastPlusIcon !== want){
      lastPlusIcon = want;
      try{ if(window.GlassNav && GlassNav.onPlusIcon) GlassNav.onPlusIcon(want); }catch(e){}
    }
    return connected;
  }
  window.__xrPlusKeySync = function(force){ try{ return syncPlusKey(!!force); }catch(e){ return false; } };
  function setPlus(id){
    try{ localStorage.setItem('xrPlus', id || ''); }catch(e){}
    var want = (id === 'key') ? (bleKeyConnected() ? 'keyon' : 'key') : (id || 'plus');
    lastPlusIcon = want;
    try{ if(window.GlassNav && GlassNav.onPlusIcon) GlassNav.onPlusIcon(want); }catch(e){}
    if(id === 'key') syncPlusKey(false);
  }
  function run(it, b){
    var d = def(it.a); if(!d) return;
    if(it.a==='key'){
      var qr = '';
      try{ qr = window.__xrBleKeyQuickConnect ? window.__xrBleKeyQuickConnect(false) : ''; }catch(eK0){}
      if(!qr) toast('蓝牙钥匙通道尚未就绪');
      return;
    }
    if(it.a==='winfull'){
      confirmSheet('确认打开全部车窗？','四个车窗将全部降下。','下发',function(){ try{ actWinFull(b); }catch(e){} });
      return;
    }
    if(window.__xrActs && d.base){
      askCmdFor(d.base, b, window.__xrActs[d.base]);
    }
  }
  function openDlg(){
    var g = $('adGrid');
    if(g && !g.__built){
      g.__built = 1;
      DEFS.forEach(function(d){
        var b = document.createElement('button'); b.className = 'ad-i';
        b.setAttribute('data-id', d.id);
        b.innerHTML = '<svg class="tb" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + d.svg + '</svg><span>' + d.n + '</span>';
        b.onclick = function(){
          setPlus(d.id);
          closeDlg();
          if(d.id === 'key'){
            var qr = '';
            try{ qr = window.__xrBleKeyQuickConnect ? window.__xrBleKeyQuickConnect(true) : ''; }catch(eK1){}
            if(qr === 'connected') toast('已设为圆形按钮 · 蓝牙钥匙已连接');
            else if(qr === 'off') toast('已设为圆形按钮 · 请先在钥匙设置中开启蓝牙钥匙');
            else if(qr === 'busy' || qr === 'scanning' || qr === 'connecting' || qr === 'scan' || qr === 'open' || qr === 'gate'){ /* 已进入对应提示或流程 */ }
            else toast('已设为圆形按钮 · 长按可更换');
            return;
          }
          toast('已设为圆形按钮 · 长按可更换');
        };
        g.appendChild(b);
      });
      g.style.gridTemplateColumns = '1fr 1fr 1fr';
    }
    syncPlusKey(false);
    var dlg = $('addDlg'); if(dlg) dlg.classList.add('on');
  }
  function closeDlg(){ var dlg=$('addDlg'); if(dlg) dlg.classList.remove('on'); }
  var np = $('navPlus');
  if(np){
    np.onclick = function(){
      if(np.__lp){ np.__lp = false; return; }
      var pid = loadPlus();
      if(!pid){ openDlg(); return; }
      run({a:pid}, np);
    };
    var lpTimer = null, lpx = 0, lpy = 0;
    np.addEventListener('touchstart', function(e){
      if(e.touches.length !== 1) return;
      np.__lp = false;
      lpx = e.touches[0].clientX; lpy = e.touches[0].clientY;
      clearTimeout(lpTimer);
      lpTimer = setTimeout(function(){
        lpTimer = null;
        np.__lp = true;
        openDlg();
        toast('选择要放到圆钮上的按钮');
      }, 620);
    }, {passive:true});
    np.addEventListener('touchmove', function(e){
      if(!lpTimer) return;
      var t = e.touches && e.touches[0];
      if(t && (Math.abs(t.clientX-lpx)>10 || Math.abs(t.clientY-lpy)>10)){ clearTimeout(lpTimer); lpTimer = null; }
    }, {passive:true});
    np.addEventListener('touchend', function(){ if(lpTimer){ clearTimeout(lpTimer); lpTimer = null; } });
    np.addEventListener('touchcancel', function(){ if(lpTimer){ clearTimeout(lpTimer); lpTimer = null; } });
  }
  var ax = $('adX'); if(ax) ax.onclick = closeDlg;
  var ad = $('addDlg'); if(ad) ad.onclick = function(e){ if(e.target===ad) closeDlg(); };
  var initPlus = loadPlus() || 'plus';
  lastPlusIcon = initPlus;
  try{ if(window.GlassNav && GlassNav.onPlusIcon) GlassNav.onPlusIcon(initPlus); }catch(e){}
  try{ window.__xrPlusKeySync(false); }catch(e){}
})();

/* ---------- 首页快捷 ---------- */
(function(){
  function ask(t, d, fn){ confirmSheet(t, d, '下发', fn); }
  var l = $('qLock');
  function qlFire(b){
    if(!b || b.__qlBusy) return;
    b.__qlBusy = 1;
    setTimeout(function(){ b.__qlBusy = 0; }, 400);
    askCmdFor('tLock', b, actLock);
  }
  if(l) l.onclick = function(){ qlFire(l); };
  var a = $('qAc');
  if(a) a.onclick = function(){
    var s = snap();
    var want = !acOnNow();
    var qTemp = acCurrentTemp();
    ask(want ? '确认开启空调？' : '确认关闭空调？',
        want ? ('空调将按 ' + qTemp + '℃ 启动。') : '空调与压缩机将停止。',
        function(){
          ACON = want;
          RAPID = '';
          if(want){
            AC_TEMP_LOCAL = false;
            AC_TEMP_PEND = { t:qTemp, until:Date.now() + 15000 };
          } else {
            AC_TEMP_LOCAL = false;
            AC_TEMP_PEND = null;
          }
          if(!SIM_MODE) AC_PEND = { want: want };
          else { var st = simState(); st.clim.preClimateActive = want ? '1' : '0'; }
          try{ cmd('RCE', [{key:'rce', value: String(qTemp)}], 60, !want); }catch(e){}
          playAct(want ? 'ac-on' : 'ac-off');
          toast(want ? '空调开启中…' : '空调关闭中…');
          setTimeout(function(){ try{ paintAll(); }catch(e){} }, 260);
        });
  };
  var st = $('qStart');
  if(st) st.onclick = function(){
    var s = snap();
    var asE = assertOf('engine');
    var cur = (asE !== null) ? asE : s.engine;
    var want = !cur;
    ask(want ? '确认启动发动机？' : '确认熄火？',
        want ? '启动前请确认车辆周围无人、档位在 P。' : '熄火需要车辆处于 P 挡，否则车端会拒绝。',
        function(){
          if(!SIM_MODE){
            PEND = { kind:'engine', want: want, label:'发动机' };
            ASSERT.engine = { want: want, until: Date.now() + 26000 };
          } else { var sst = simState(); sst.basic.engineStatus = want ? 'engine_on' : 'engine_off'; }
          var d = st.querySelector('.disc');
          if(d){ d.classList.add('tap'); setTimeout(function(){ d.classList.remove('tap'); }, 320); }
          var viaBle = engineStartDispatch(want);
          playAct(want ? 'welcome' : 'off');
          toast(want ? (viaBle ? '蓝牙授权启动已下发' : '正在启动发动机…')
                     : (viaBle ? '蓝牙授权熄火已下发' : '正在熄火…'));
          setTimeout(function(){ try{ paintAll(); }catch(e){} }, 260);
        });
  };
  var cb = $('qCool');
  if(cb) cb.onclick = function(){
    if(rapidNow() === 'cool18'){
      ask('确认关闭极速制冷？', '空调与压缩机将停止，车舱回到常温。', function(){ rapidOff(cb); });
      return;
    }
    ask('确认极速制冷？', '空调将切到 18℃、7 挡强风，风量较大。', function(){
      PREFS.preTemp = 18; PREFS.fan = 7; savePrefs();
      RAPID = 'cool18';
      ACON = true;
      if(!SIM_MODE) AC_PEND = { want:true };
      else { var st18 = simState(); st18.clim.preClimateActive = '1'; }
      var d = cb.querySelector('.dic');
      if(d){ d.classList.add('tap'); setTimeout(function(){ d.classList.remove('tap'); }, 320); }
      try{ cmd('RCE', [{key:'rce', value:'18'}], 60, false); }catch(e){}
      playAct('ac-on', 'cool');
      toast('极速制冷 · 18℃ 强风已下发');
      setTimeout(function(){ try{ paintAll(); }catch(e){} }, 260);
    });
  };
  var hb = $('qHeat');
  if(hb) hb.onclick = function(){
    if(rapidNow() === 'heat28'){
      ask('确认关闭极速制热？', '空调与压缩机将停止，车舱回到常温。', function(){ rapidOff(hb); });
      return;
    }
    ask('确认极速制热？', '空调将切到 28℃、5 挡暖风。', function(){
      PREFS.preTemp = 28; PREFS.fan = 5; savePrefs();
      RAPID = 'heat28';
      ACON = true;
      if(!SIM_MODE) AC_PEND = { want:true };
      else { var st28 = simState(); st28.clim.preClimateActive = '1'; }
      var d = hb.querySelector('.dic');
      if(d){ d.classList.add('tap'); setTimeout(function(){ d.classList.remove('tap'); }, 320); }
      try{ cmd('RCE', [{key:'rce', value:'28'}], 60, false); }catch(e){}
      playAct('ac-on', 'heat');
      toast('极速制热 · 28℃ 暖风已下发');
      setTimeout(function(){ try{ paintAll(); }catch(e){} }, 260);
    });
  };
  var rf = $('refreshHome');
  if(rf) rf.onclick = function(){
    rf.classList.add('spin');
    setTimeout(function(){ rf.classList.remove('spin'); }, 600);
    try{ refresh(); }catch(e){}
    toast('正在刷新车况…');
  };
  var f = $('qFind');
  if(f) f.onclick = function(){
    ask('确认鸣笛闪灯？', '车辆会鸣笛并双闪约 6 秒。', function(){
      cmd('RHL', [{key:'rhl', value:'horn-light-flash'}], 6, false);
      playAct('hazard');
      toast(SIM_MODE ? '模拟演示 · 未下发' : '寻车鸣笛已下发');
    });
  };
  var t = $('qTrunk');
  if(t) t.onclick = function(){
    var s = snap();
    var asT = assertOf('trunk');
    var cur = (asT !== null) ? asT : (s.has && s.trunk);
    var want = !cur;
    ask(want ? '确认开启后备箱？' : '确认关闭后备箱？',
        '后备箱为手动关闭，开启后需到车边操作。', function(){
      if(SIM_MODE){ var st = simState(); st.safe.trunkOpenStatus = want ? '1' : '0'; }
      else { ASSERT.trunk = { want: want, until: Date.now() + 26000 }; cmd('RTU', null, 0, !want); }
      playAct(want ? 'trunk-open' : 'trunk-close');
      toast(SIM_MODE ? '模拟演示 · 未下发' : (want ? '正在开启后备箱…' : '正在关闭后备箱…'));
      setTimeout(function(){ try{ paintAll(); }catch(e){} }, 260);
    });
  };
})();

/* ---------- 刷新 ---------- */
function litRefresh(){
  ['refreshBtn2','refreshBtn3'].forEach(function(id){
    var b = $(id);
    if(b){
      b.classList.add('spin');
      clearTimeout(b._spin);
      b._spin = setTimeout(function(){ b.classList.remove('spin'); }, 700);
    }
  });
}
var NG_FELLBACK = false;
function refresh(silent){
  SILENT_POLL_LAST = Date.now();
  if(BUSY) return;
  BUSY = true;
  if(!silent) litRefresh();
  /* 只走新网关：失败就提示重新登录，不再退回旧接口 */
  if(CFG && CFG.ngw === '1' && window.Android && Android.ngRefresh){
    NG_FELLBACK = false;
    try{ Android.ngRefresh(); return; }catch(e){}
  }
  BUSY = false;
  toast('登录状态已过期，请重新登录');
}

/* ---------- 渲染 ---------- */
function num(x){ if(x === undefined || x === null || x === '') return NaN; var v = parseFloat(x); return (v !== v) ? NaN : v; }
function ks(x){ return (x === undefined || x === null || x === '') ? '--' : String(x); }
function comma(x){ return String(x).replace(/\B(?=(\d{3})+(?!\d))/g, ','); }

/* ---------- 车辆位置 ---------- */
var LOC = { lat: null, lon: null };
function locCoord(){
  var la = parseFloat(LOC.lat), lo = parseFloat(LOC.lon);
  if(isNaN(la) || isNaN(lo)) return null;
  if(Math.abs(la) > 90) la = la / 3600000;
  if(Math.abs(lo) > 180) lo = lo / 3600000;
  if(Math.abs(la) > 90 || Math.abs(lo) > 180) return null;
  return { lat: la, lon: lo };
}
function setLoc(basic){
  try{ var ll0=document.querySelector('.loc-line'); if(ll0) ll0.classList.remove('guest'); }catch(e){}
  var p = (basic && basic.position) || {};
  LOC.lat = p.latitude; LOC.lon = p.longitude;
  var c = locCoord();
  if(!c){ var lm0 = $('locMap'); if(lm0) lm0.classList.add('empty'); setT('locV', '暂无定位'); setT('locT', '车机未上报位置'); fitLocCard(); return; }
  var key = 'locv8:' + c.lat.toFixed(3) + ',' + c.lon.toFixed(3);
  var hit = '';
  try{ hit = localStorage.getItem(key) || ''; }catch(e){}
  setT('locT', '');
  paintLocMap(c);
  var precise = false, preset = false;
  var pkey = 'locv9:' + c.lat.toFixed(5) + ',' + c.lon.toFixed(5);
  try{
    var phit = localStorage.getItem(pkey);
    if(phit){
      var po = JSON.parse(phit);
      if(po && (po.spot || po.full)){ preset = true; setT('locV', geoCardText(po)); setT('locT', ''); fitLocCard(); }
    }
  }catch(e){}
  geoLookup(c.lat, c.lon, function(o){
    if(precise || !o || !(o.spot || o.full)) return;
    precise = true;
    setT('locV', geoCardText(o));
    setT('locT', '');
    try{ localStorage.setItem(pkey, JSON.stringify(o)); }catch(e){}
    fitLocCard();
  });
  var done = false, locMainHint = '', locRoadHint = '';
  if(hit && !preset){
    var hp = String(hit).split('|');
    var hm = hp[0] || '', hr = hp[1] || '';
    if(hm) locMainHint = hm;
    if(hr){
      var shown = hm;
      if(shown.indexOf(hr) < 0) shown += (shown ? '·' : '') + hr;
      setT('locV', shown);
      setT('locT', '');
      fitLocCard();
      return;
    }
    /* 旧缓存只有区/街道、没有道路：先显示，但继续后台补全，且不再落这种半成品 */
    if(hm) setT('locV', hm);
  }
  if(preset) return;
  if(!locMainHint) setT('locV', '正在获取位置…');
  fitLocCard();
  function fin(main, road){
    if(done || precise) return;
    /* 与行车日志详情一致：区/街道·道路，再去掉省、市前缀 */
    var m = stripAdminPrefix(main);
    var full = m;
    if(road && full.indexOf(road) < 0) full += (full ? '·' : '') + road;
    if(!full) return;
    setT('locV', full);
    setT('locT', '');
    /* 只有拿到道路才认为地址完整：半成品不写缓存，避免重启后永远只显示区 */
    if(main && road){
      try{ localStorage.setItem(key, main + '|' + road + '|' + Date.now()); }catch(e){}
      done = true;
    }
    fitLocCard();
  }
  function req(url, parse, next){
    var settled = false;
    function finish(text){
      if(settled) return;
      settled = true;
      var r = null;
      try{ if(text) r = parse(JSON.parse(text)); }catch(e){}
      if(r && r.main){
        if(!locMainHint) locMainHint = r.main;
        if(r.road){ fin(r.main || locMainHint, r.road); return; }
      }
      next();
    }
    if(typeof window.__xrHttpGet === 'function' && /^https?:\/\//i.test(url)){
      var tm = setTimeout(function(){ finish(''); }, 7000);
      window.__xrHttpGet(url, function(body){
        clearTimeout(tm);
        finish(body || '');
      });
      return;
    }
    var x = new XMLHttpRequest();
    try{ x.open('GET', url, true); }catch(e){ return next(); }
    x.timeout = 7000;
    x.onload = function(){ finish(x.responseText || ''); };
    x.onerror = function(){ finish(''); };
    x.ontimeout = function(){ finish(''); };
    try{ x.send(); }catch(e){ finish(''); }
  }
  function pickPhoton(j){
    var f = (j && j.features && j.features[0]) || null;
    var p = (f && f.properties) || null;
    if(!p) return null;
    var main = p.district || p.locality || p.city || p.county || '';
    var road = p.street || '';
    if(!road && (p.type === 'street' || p.type === 'address' || p.type === 'house' || p.osm_key === 'highway')){
      road = p.name || '';
    }
    if(!road) road = p.locality || '';
    if(road) locRoadHint = road;
    if(main && !/[\u4e00-\u9fa5]/.test(main)) return null;
    return main ? { main: main, road: road } : null;
  }
  function pickOSM(j){
    var a = (j && j.address) || {};
    var city = a.city || a.town || a.municipality || a.county || '';
    var dist = a.city_district || a.suburb || a.borough || '';
    if(dist === city) dist = '';
    var road = a.road || a.pedestrian || a.neighbourhood || a.quarter || '';
    var main = dist || city || a.state || '';
    return main ? { main: main, road: road } : null;
  }
  function pickBD(j){
    var a = [];
    if(j && j.city) a.push(j.city);
    if(j && j.locality && j.locality !== j.city) a.push(j.locality);
    var main = a.join('');
    if(!main && j && j.principalSubdivision) main = j.principalSubdivision;
    return main ? { main: main, road: '' } : null;
  }
  function pickAM(j){
    var d = (j && j.data) || {};
    if(!d || !(d.city || d.province || d.district)) return null;
    var city = d.city || d.province || '';
    var dist = d.district || '';
    if(dist === city) dist = '';
    /* 街道级：区县 + 距离最近的道路，不再只停在城市/区县 */
    var main = dist || city;
    var road = '';
    try{
      var rl = d.road_list || [], best = null, bd = Infinity;
      for(var i = 0; i < rl.length; i++){
        var dd = parseFloat(rl[i].distance);
        if(isNaN(dd)) dd = Infinity;
        if(dd < bd){ bd = dd; best = rl[i]; }
      }
      if(best && best.name) road = best.name;
      if(!road){
        var mt = /在(.+?)(?:旁边|附近|旁)/.exec(d.pos || '');
        if(mt) road = mt[1];
      }
    }catch(e){}
    return main ? { main: main, road: road } : null;
  }
  var g0 = gps2gcj(c.lat, c.lon);
  var u0 = 'https://ditu.amap.com/service/regeo?longitude=' + g0.lon.toFixed(6)
    + '&latitude=' + g0.lat.toFixed(6);
  var u1 = 'https://nominatim.openstreetmap.org/reverse?format=jsonv2&accept-language=zh-CN&zoom=18&lat='
    + c.lat + '&lon=' + c.lon;
  var uP = 'https://photon.komoot.io/reverse?lat=' + c.lat + '&lon=' + c.lon;
  var u2 = 'https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=' + c.lat
    + '&longitude=' + c.lon + '&localityLanguage=zh';
  /* 优先国内高德（经原生桥绕开 file:// CORS），失败再回退海外接口 */
  req(u0, pickAM, function(){
    req(u2, pickBD, function(){
      req(uP, pickPhoton, function(){
        req(u1, pickOSM, function(){
          if(locMainHint || locRoadHint){ fin(locMainHint || '', locRoadHint || ''); return; }
          if(!done && !precise){
            setT('locV', locMainHint || '暂无地址信息');
            setT('locT', '');
            fitLocCard();
          }
        });
      });
    });
  });
}
var MAPZ_PREV = 15, MAPZ_POP = 16;
var POP = { car: null, me: null };
function gps2gcj(lat, lon){
  if(outOfChina(lat, lon)) return { lat: lat, lon: lon };
  var a = 6378245.0, ee = 0.00669342162296594323;
  var dLat = tfLat(lon - 105.0, lat - 35.0);
  var dLon = tfLon(lon - 105.0, lat - 35.0);
  var r = lat / 180.0 * Math.PI;
  var m = Math.sin(r); m = 1 - ee * m * m;
  var sq = Math.sqrt(m);
  dLat = (dLat * 180.0) / ((a * (1 - ee)) / (m * sq) * Math.PI);
  dLon = (dLon * 180.0) / (a / sq * Math.cos(r) * Math.PI);
  return { lat: lat + dLat, lon: lon + dLon };
}
function outOfChina(lat, lon){
  return !(lon > 73.66 && lon < 135.05 && lat > 3.86 && lat < 53.55);
}
function tfLat(x, y){
  var r = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * Math.sqrt(Math.abs(x));
  r += (20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0 / 3.0;
  r += (20.0 * Math.sin(y * Math.PI) + 40.0 * Math.sin(y / 3.0 * Math.PI)) * 2.0 / 3.0;
  r += (160.0 * Math.sin(y / 12.0 * Math.PI) + 320 * Math.sin(y * Math.PI / 30.0)) * 2.0 / 3.0;
  return r;
}
function tfLon(x, y){
  var r = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * Math.sqrt(Math.abs(x));
  r += (20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0 / 3.0;
  r += (20.0 * Math.sin(x * Math.PI) + 40.0 * Math.sin(x / 3.0 * Math.PI)) * 2.0 / 3.0;
  r += (150.0 * Math.sin(x / 12.0 * Math.PI) + 300.0 * Math.sin(x / 30.0 * Math.PI)) * 2.0 / 3.0;
  return r;
}
/* ---------- 高德 JS 逆地理：精确到街道 / 门牌 / 小区 / POI ---------- */
var AMAP_JS = { st: 0, wait: [], dead: 0 };
var GEO_QUEUE = [], GEO_RUN = 0, GEO_PEND = {};
var GEO_CODER = null;
function amapReady(cb){
  if(window.AMap){ cb(true); return; }
  if(AMAP_JS.dead && Date.now() - AMAP_JS.dead < 60000){ cb(false); return; }
  AMAP_JS.wait.push(cb);
  if(AMAP_JS.st) return;
  AMAP_JS.st = 1;
  function finish(ok){
    AMAP_JS.st = 0;
    if(!ok) AMAP_JS.dead = Date.now();
    var a = AMAP_JS.wait; AMAP_JS.wait = [];
    for(var i = 0; i < a.length; i++){ try{ a[i](ok); }catch(e){} }
  }
  try{
    var cfg = window._AMapSecurityConfig || (window._AMapSecurityConfig = {});
    cfg.securityJsCode = '74429812d0e64c654175694cf9eb6da9';
  }catch(e){}
  var s = document.createElement('script');
  s.src = 'https://webapi.amap.com/maps?v=2.0&key=b963efc3e197b8e3f0c529917e80a7ee&plugin=AMap.Geocoder';
  s.async = true;
  s.onerror = function(){ finish(false); };
  document.head.appendChild(s);
  var n = 0;
  var t = setInterval(function(){
    n++;
    if(window.AMap){ clearInterval(t); finish(true); }
    else if(n > 70){ clearInterval(t); finish(false); }
  }, 200);
}
function geoParseRG(rg){
  var c = rg.addressComponent || {};
  var full = rg.formattedAddress || '';
  var poi = (rg.pois && rg.pois[0] && rg.pois[0].name) || '';
  var aoi = (rg.aois && rg.aois[0] && rg.aois[0].name) || '';
  var spot = aoi || poi || c.neighborhood || c.building || '';
  if(poi && spot === poi && full && full.indexOf(poi) < 0) full += '（' + poi + '）';
  return {
    full: full,
    province: c.province || '',
    city: c.city || '',
    district: c.district || '',
    township: c.township || '',
    road: c.street || ((rg.roads && rg.roads[0] && rg.roads[0].name) || ''),
    no: c.streetNumber || '',
    spot: spot,
    poi: poi,
    aoi: aoi,
    src: 'amap'
  };
}
function geoPump(){
  if(GEO_RUN >= 2 || !GEO_QUEUE.length) return;
  var job = GEO_QUEUE.shift(); GEO_RUN++;
  var done = false;
  function fin(o){
    if(done) return; done = true;
    GEO_RUN--;
    try{ job.cb(o); }catch(e){}
    geoPump();
  }
  var tm = setTimeout(function(){ fin(null); }, 8000);
  amapReady(function(ok){
    if(!ok){ clearTimeout(tm); fin(null); return; }
    try{
      AMap.plugin('AMap.Geocoder', function(){
        try{
          if(!GEO_CODER) GEO_CODER = new AMap.Geocoder({ radius: 500, extensions: 'all' });
          GEO_CODER.getAddress([job.g.lon, job.g.lat], function(status, result){
            clearTimeout(tm);
            if(status !== 'complete' || !result || !result.regeocode){ fin(null); return; }
            fin(geoParseRG(result.regeocode));
          });
        }catch(e){ clearTimeout(tm); fin(null); }
      });
    }catch(e){ clearTimeout(tm); fin(null); }
  });
}
function geoLookup(lat, lon, cb){
  if(!isFinite(lat) || !isFinite(lon)){ cb(null); return; }
  var ck = 'rga2:' + lat.toFixed(5) + ',' + lon.toFixed(5);
  try{
    var hit = localStorage.getItem(ck);
    if(hit){ var o0 = JSON.parse(hit); if(o0 && o0.full){ cb(o0); return; } }
  }catch(e){}
  var qk = lat.toFixed(4) + ',' + lon.toFixed(4);
  if(GEO_PEND[qk]){ GEO_PEND[qk].push(cb); return; }
  GEO_PEND[qk] = [cb];
  GEO_QUEUE.push({
    g: gps2gcj(lat, lon),
    cb: function(o){
      var a = GEO_PEND[qk] || []; delete GEO_PEND[qk];
      if(o && o.full){ try{ localStorage.setItem(ck, JSON.stringify(o)); }catch(e){} }
      for(var i = 0; i < a.length; i++){ try{ a[i](o); }catch(e){} }
    }
  });
  geoPump();
}
function stripAdminPrefix(s){
  return String(s || '')
    .replace(/^(?:[\u4e00-\u9fa5]{2,7}省|[\u4e00-\u9fa5]{2,8}自治区|[\u4e00-\u9fa5]{2,6}特别行政区)(?=.+)/, '')
    .replace(/^[\u4e00-\u9fa5]{2,6}市(?=.+)/, '');
}
function geoAreaShort(o){
  return stripAdminPrefix(((o && o.district) || '') + ((o && o.township) || ''));
}
function geoSpot(o){
  if(!o) return '';
  if(o.spot) return o.spot;
  var s = geoAreaShort(o);
  if(o.road) s += (s ? '·' : '') + o.road;
  return stripAdminPrefix(s || o.full || '');
}
/* 与 MOLO 对齐：详情显示高德 formattedAddress 全地址 */
function geoFull(o){
  return (o && o.full) ? o.full : geoSpot(o || {});
}
/* 列表宽度有限：区+街道+POI，去掉省市前缀，保留精确到小区/POI */
function geoFullShort(o){
  if(!o) return '';
  var s = stripAdminPrefix((o.district || '') + (o.township || '') + (o.spot || o.aoi || o.poi || ''));
  return s || geoSpot(o);
}
function geoDetailMain(o){
  if(!o) return '地址暂缺';
  if(o.spot){
    var t = stripAdminPrefix(o.township || '');
    if(t && o.spot.indexOf(t) < 0 && o.spot.indexOf(t.replace(/街道$/, '')) < 0) return t + '·' + o.spot;
    return o.spot;
  }
  return stripAdminPrefix(o.full || '') || '地址暂缺';
}
function geoDetailSub(o){
  if(!o || !o.road) return '';
  return o.road + (o.no || '');
}
function geoCardText(o){
  if(!o) return '';
  var d = stripAdminPrefix(o.district || '');
  if(o.spot) return (d && o.spot.indexOf(d) < 0 ? d + '·' : '') + o.spot;
  return geoSpot(o);
}
function tileUrl(x, y, z){
  var n = 1 + (Math.abs(x + y) % 4);
  return 'https://webrd0' + n + '.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x=' + x + '&y=' + y + '&z=' + z;
}
/* b1404 · 位置卡预览专用：高德矢量底图（scl=2 不含注记/POI，只留路网、水系、绿地），避免小卡片文字堆叠 */
function tileUrlPlain(x, y, z){
  var n = 1 + (Math.abs(x + y) % 4);
  return 'https://wprd0' + n + '.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scl=2&style=7&x=' + x + '&y=' + y + '&z=' + z;
}
function ll2px(lat, lon, z){
  var w = 256 * Math.pow(2, z);
  var x = (lon + 180) / 360 * w;
  var r = lat * Math.PI / 180;
  var y = (1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2 * w;
  return { x: x, y: y, w: w };
}
function fitLocCard(){
  var g = document.querySelector('#pHome .hgrid');
  if(!g) return;
  var col = g.querySelector('.hcol'), loc = g.querySelector('.mini.loc');
  if(!col || !loc) return;
  loc.style.height = 'auto'; col.style.height = 'auto';
  var h = Math.max(col.offsetHeight, loc.offsetHeight);
  if(!h) return;
  loc.style.height = h + 'px';
  col.style.height = h + 'px';
}
/* 页头油量横条：和「预计续航」卡片共用同一份油量数据 */
function syncHeadFuel(v, pct){
  var bar = $('hFuelBar'), out = $('hFuelPct');
  if(!bar || !out) return;
  var raw = parseFloat(v), liters = NaN, p = parseFloat(pct);
  if(!isNaN(raw)) liters = raw <= 50.5 ? raw : (raw / 100 * 50);
  if(!isNaN(liters)) p = liters / 50 * 100;
  if(isNaN(p) || isNaN(liters)){ bar.style.width = '0%'; out.textContent = '--'; return; }
  p = Math.max(0, Math.min(100, p));
  bar.style.width = p.toFixed(1) + '%';
  out.textContent = Math.round(p) + '%';
}
function setRangeFuel(v, pct){
  syncHeadFuel(v, pct);
}
/* b1402 · 位置卡预览地图：3×3 真实瓦片以车辆坐标为锚点平移，车辆点固定在 50% / 61% 锚位 */
var LOCMAP_VIEW = { bg:null, px:null, tx:0, ty:0 };
function locMapLayout(){
  var v = LOCMAP_VIEW; if(!v || !v.bg || !v.px) return;
  var bg = v.bg, W = bg.clientWidth || 0, H = bg.clientHeight || 0;
  if(!W || !H){
    var host = $('locMap');
    W = W || (host && host.clientWidth) || 180;
    H = H || (host && host.clientHeight) || 160;
  }
  var s = Math.max(96, Math.round(Math.max(W, H) * 0.86 * 100) / 100);
  var sc = s / 256;
  var fx = v.px.x - v.tx * 256, fy = v.px.y - v.ty * 256;
  var ox = W * 0.5 - fx * sc;
  var oy = H * 0.61 - fy * sc;
  var kids = bg.children;
  for(var i = 0; i < kids.length; i++){
    var im = kids[i];
    if(!im || !im.getAttribute) continue;
    var dx = parseInt(im.getAttribute('data-dx'), 10) || 0;
    var dy = parseInt(im.getAttribute('data-dy'), 10) || 0;
    im.style.width = s.toFixed(2) + 'px';
    im.style.height = s.toFixed(2) + 'px';
    im.style.left = (ox + dx * s).toFixed(2) + 'px';
    im.style.top = (oy + dy * s).toFixed(2) + 'px';
  }
}
function paintLocMap(c){
  var el = $('locMap'), pin = $('locPin');
  if(el) el.classList.remove('empty');
  if(!el) return;
  var g = gps2gcj(c.lat, c.lon);
  var px = ll2px(g.lat, g.lon, MAPZ_PREV);
  var tx = Math.floor(px.x / 256), ty = Math.floor(px.y / 256);
  var bg = $('locMapBg') || el;
  LOCMAP_VIEW.bg = bg; LOCMAP_VIEW.px = px; LOCMAP_VIEW.tx = tx; LOCMAP_VIEW.ty = ty;
  if(pin){
    pin.style.left = '50%';
    pin.style.top = '61%';
  }
  var key = tx + ',' + ty;
  if(bg.getAttribute('data-ltile') !== key || !bg.firstChild){
    var html = '';
    for(var dy = -1; dy <= 1; dy++){
      for(var dx = -1; dx <= 1; dx++){
        html += '<img class="loc-t" alt="" draggable="false" data-dx="' + dx + '" data-dy="' + dy
          + '" src="' + tileUrlPlain(tx + dx, ty + dy, MAPZ_PREV) + '">';
      }
    }
    bg.innerHTML = html;
    bg.setAttribute('data-ltile', key);
    try{ bg.style.setProperty('--locimg', 'url(' + tileUrlPlain(tx, ty, MAPZ_PREV) + ')'); }catch(eT){}
  }
  locMapLayout();
  try{
    if(!window.__locMapRaf && window.requestAnimationFrame){
      window.__locMapRaf = window.requestAnimationFrame(function(){
        window.__locMapRaf = 0;
        try{ locMapLayout(); }catch(eL){}
      });
    }
  }catch(eR){}
}
try{
  if(!window.__locMapRz){
    window.__locMapRz = 1;
    window.addEventListener('resize', function(){ try{ locMapLayout(); }catch(e){ } });
    window.addEventListener('orientationchange', function(){ try{ setTimeout(locMapLayout, 120); }catch(e){ } });
  }
  if(!window.__locMapMo && window.MutationObserver){
    window.__locMapMo = new MutationObserver(function(){
      try{ fitLocCard(); locMapLayout(); setTimeout(function(){ try{ fitLocCard(); locMapLayout(); }catch(e2){} }, 60); }catch(e){ }
    });
    window.__locMapMo.observe(document.body, { attributes:true, attributeFilter:['class'] });
  }
}catch(eLM){}
function distM(a, b){
  var R = 6371000, r = Math.PI / 180;
  var dLat = (b.lat - a.lat) * r, dLon = (b.lon - a.lon) * r;
  var s2 = Math.sin(dLat / 2) * Math.sin(dLat / 2)
    + Math.cos(a.lat * r) * Math.cos(b.lat * r) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
  return 2 * R * Math.atan2(Math.sqrt(s2), Math.sqrt(1 - s2));
}
var PAND = { on:false, sx:0, sy:0, bx:0, by:0, dx:0, dy:0, k:1, pin:false, d0:1, z0:1 };
function gcj2wgs(lat, lon){
  var g = gps2gcj(lat, lon);
  return { lat: lat * 2 - g.lat, lon: lon * 2 - g.lon };
}
function boxWH(){
  var b = $('mpMapBox');
  var W = (b && b.clientWidth) || 900, H = (b && b.clientHeight) || 675;
  return { W: W, H: H, kb: Math.max(W / 512, H / 512) };
}
function screenOf(ll, cp, k, W, H){
  var p = ll2px(ll.lat, ll.lon, MAPZ_POP);
  return { x: W / 2 + (p.x - cp.x) * k, y: H / 2 + (p.y - cp.y) * k };
}
function paintTiles(){
  var el = $('mpTiles');
  if(!el || !POP.car) return;
  var c = POP.center || POP.car;
  var cp = ll2px(c.lat, c.lon, MAPZ_POP);
  var gx = 5, gy = 5;
  var ox = Math.floor(cp.x / 256) - 2, oy = Math.floor(cp.y / 256) - 2;
  POP.ox = ox; POP.oy = oy;
  var html = '';
  for(var j2 = 0; j2 < gy; j2++){
    for(var i2 = 0; i2 < gx; i2++){
      html += '<img src="' + tileUrl(ox + i2, oy + j2, MAPZ_POP) + '" style="left:' + (i2 * 256)
        + 'px;top:' + (j2 * 256) + 'px">';
    }
  }
  el.style.width = (gx * 256) + 'px';
  el.style.height = (gy * 256) + 'px';
  el.innerHTML = html;
}
function paintView(){
  var box = $('mpMapBox');
  if(!box || !POP.car) return;
  var g = boxWH(), W = g.W, H = g.H;
  var k = g.kb * POP.zoom;
  PAND.k = k;
  var c = POP.center || POP.car;
  var cp = ll2px(c.lat, c.lon, MAPZ_POP);
  var el = $('mpTiles');
  if(el){
    var ox = (POP.ox === undefined) ? Math.floor(cp.x / 256) - 2 : POP.ox;
    var oy = (POP.oy === undefined) ? Math.floor(cp.y / 256) - 2 : POP.oy;
    var bx = W / 2 - (cp.x - ox * 256) * k;
    var by = H / 2 - (cp.y - oy * 256) * k;
    el.style.webkitTransform = 'scale(' + k + ')';
    el.style.transform = 'scale(' + k + ')';
    el.style.left = bx + 'px';
    el.style.top = by + 'px';
    PAND.bx = bx; PAND.by = by;
  }
  var car = $('mpCar');
  if(car){
    var q = screenOf(POP.car, cp, k, W, H);
    car.style.left = q.x.toFixed(1) + 'px';
    car.style.top = q.y.toFixed(1) + 'px';
    car.style.display = 'block';
  }
  var me = $('mpMe');
  if(me){
    if(POP.me){
      var m = screenOf(gps2gcj(POP.me.lat, POP.me.lon), cp, k, W, H);
      me.style.left = m.x.toFixed(1) + 'px';
      me.style.top = m.y.toFixed(1) + 'px';
      me.style.display = 'block';
    } else {
      me.style.display = 'none';
    }
  }
  var svg = $('mpRoute'), line = $('mpRouteLine');
  if(svg && line){
    if(POP.route && POP.route.length > 1){
      var pts = '';
      for(var n = 0; n < POP.route.length; n++){
        var sp = screenOf(POP.route[n], cp, k, W, H);
        pts += (n ? ' ' : '') + sp.x.toFixed(1) + ',' + sp.y.toFixed(1);
      }
      line.setAttribute('points', pts);
      svg.style.display = 'block';
    } else {
      svg.style.display = 'none';
    }
  }
}
function paintPop(center){
  if(!POP.car) return;
  if(center) POP.center = center;
  paintTiles();
  paintView();
}
function bindPan(){
  var mm = $('mpMapBox');
  if(!mm || mm.__bound) return;
  mm.__bound = 1;
  function span(e){
    var a = e.touches[0], b = e.touches[1];
    var dx = a.clientX - b.clientX, dy = a.clientY - b.clientY;
    return Math.sqrt(dx * dx + dy * dy) || 1;
  }
  mm.addEventListener('touchstart', function(e){
    var tk = e.touches || [];
    if(tk.length === 2){
      PAND.pin = true; PAND.on = false;
      PAND.d0 = span(e); PAND.z0 = POP.zoom;
    } else if(tk.length === 1){
      PAND.pin = false; PAND.on = true;
      PAND.sx = tk[0].clientX; PAND.sy = tk[0].clientY;
      PAND.dx = 0; PAND.dy = 0;
      var t = $('mpTiles');
      if(t){ PAND.bx = parseFloat(t.style.left) || 0; PAND.by = parseFloat(t.style.top) || 0; }
    }
  }, {passive:false});
  mm.addEventListener('touchmove', function(e){
    var tk = e.touches || [];
    if(PAND.pin && tk.length === 2){
      var z = PAND.z0 * (span(e) / PAND.d0);
      POP.zoom = Math.max(0.5, Math.min(3.2, z));
      paintView();
      if(e.cancelable) e.preventDefault();
      return;
    }
    if(!PAND.on || tk.length !== 1) return;
    var dx = tk[0].clientX - PAND.sx, dy = tk[0].clientY - PAND.sy;
    PAND.dx = dx; PAND.dy = dy;
    var el = $('mpTiles');
    if(el){ el.style.left = (PAND.bx + dx) + 'px'; el.style.top = (PAND.by + dy) + 'px'; }
    var mk = $('mpMarks');
    if(mk){
      mk.style.webkitTransform = 'translate(' + dx + 'px,' + dy + 'px)';
      mk.style.transform = 'translate(' + dx + 'px,' + dy + 'px)';
    }
    if(e.cancelable) e.preventDefault();
  }, {passive:false});
  mm.addEventListener('touchend', function(e){
    if(PAND.pin){
      if((e.touches || []).length >= 2) return;
      PAND.pin = false;
      if(POP.zoom > 1.9 && MAPZ_POP < 18){ MAPZ_POP++; POP.zoom /= 2; }
      else if(POP.zoom < 0.62 && MAPZ_POP > 13){ MAPZ_POP--; POP.zoom *= 2; }
      setTimeout(function(){ paintPop(POP.center); }, 40);
      return;
    }
    if(!PAND.on) return;
    PAND.on = false;
    var mk = $('mpMarks');
    if(mk){ mk.style.transform = ''; mk.style.webkitTransform = ''; }
    var dx = PAND.dx, dy = PAND.dy;
    if(!dx && !dy) return;
    var k = PAND.k || 1, c = POP.center || POP.car;
    var cp = ll2px(c.lat, c.lon, MAPZ_POP);
    paintPop(px2ll(cp.x - dx / k, cp.y - dy / k, MAPZ_POP));
  }, false);
}
function px2ll(px, py, z){
  var w = 256 * Math.pow(2, z);
  var lon = px / w * 360 - 180;
  var n = Math.PI - 2 * Math.PI * py / w;
  var lat = 180 / Math.PI * Math.atan(0.5 * (Math.exp(n) - Math.exp(-n)));
  return { lat: lat, lon: lon };
}
function openMap(){
  var c = locCoord();
  if(!c){ toast('暂无车辆定位'); return; }
  var g = gps2gcj(c.lat, c.lon);
  POP.car = g; POP.carWgs = c; POP.route = null; POP.zoom = 1;
  POP.ox = undefined; POP.oy = undefined;
  POP.me = null;
  var raw = '';
  try{ raw = (Android.myLoc && Android.myLoc()) || ''; }catch(e){ raw = ''; }
  if(raw){
    var p = String(raw).split(',');
    var la = parseFloat(p[0]), lo = parseFloat(p[1]);
    if(!isNaN(la) && !isNaN(lo)) POP.me = { lat: la, lon: lo };
  }
  var addr = '';
  var el = $('locV');
  if(el) addr = (el.textContent || '').trim();
  if(!addr || addr.indexOf('暂无') === 0 || addr.indexOf('定位中') === 0 || addr.indexOf('正在') === 0){
    addr = '';
  }
  var ct = $('mpCarTxt'), mt = $('mpMeTxt'), dt = $('mpDist'), tp = $('mpTip');
  var go = $('mpGo'), gl = $('mpGoTxt');
  if(go){ go.disabled = false; }
  if(tp) tp.textContent = '黄点为车辆位置，蓝点为手机位置；可单指拖动、双指缩放'
    + (LOC.ts ? ('，车位置' + ago(LOC.ts)) : '');
  if(ct) ct.textContent = addr || ('经度 ' + c.lon.toFixed(5) + ' / 纬度 ' + c.lat.toFixed(5));
  if(mt) mt.textContent = POP.me ? (POP.me.lat.toFixed(5) + ', ' + POP.me.lon.toFixed(5)) : '未授权定位（可在系统设置里允许）';
  if(dt){
    if(POP.me){
      var d = distM(c, POP.me);
      dt.textContent = d < 1000 ? (Math.round(d) + ' 米') : ((d / 1000).toFixed(1) + ' 公里');
    } else dt.textContent = '--';
  }
  POP.center = POP.car;
  var pop = $('mapPop');
  if(pop) pop.classList.add('on');
  bindPan();
  paintPop();
  var repaint = function(){ paintPop(); };
  setTimeout(repaint, 50);
  setTimeout(repaint, 200);
}
function fitRoute(){
  var a = POP.me ? gps2gcj(POP.me.lat, POP.me.lon) : null;
  var pts = (POP.route && POP.route.length > 1) ? POP.route : null;
  if(!pts){ if(!a || !POP.car) return; pts = [a, POP.car]; }
  var minx = 1e9, maxx = -1e9, miny = 1e9, maxy = -1e9;
  for(var i = 0; i < pts.length; i++){
    var q = ll2px(pts[i].lat, pts[i].lon, MAPZ_POP);
    if(q.x < minx) minx = q.x;
    if(q.x > maxx) maxx = q.x;
    if(q.y < miny) miny = q.y;
    if(q.y > maxy) maxy = q.y;
  }
  var g = boxWH();
  var dx = maxx - minx, dy = maxy - miny;
  var kLimit = Math.min(g.W * 0.8 / (dx || 1), g.H * 0.7 / (dy || 1));
  var z = Math.max(0.5, Math.min(2.2, kLimit / g.kb));
  POP.zoom = z;
  paintPop(px2ll((minx + maxx) / 2, (miny + maxy) / 2, MAPZ_POP));
}
function routeFail(){
  var go = $('mpGo');
  if(go){ go.disabled = false; go.innerHTML = '<svg class="tb" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10.8 5.2c.3-.5.9-.8 1.2-.8s.9.3 1.2.8l5.5 14.1c.3.7-.4 1.4-1.1 1.1l-5.2-2.9c-.3-.2-.7-.2-1 0l-5.2 2.9c-.7.3-1.4-.4-1.1-1.1z" fill="currentColor" fill-opacity=".10" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/></svg><span>去找车</span>'; }
  var a = POP.me ? gps2gcj(POP.me.lat, POP.me.lon) : null;
  if(a && POP.car){
    POP.route = [a, POP.car];
    var d0 = distM(POP.me, POP.carWgs || gcj2wgs(POP.car.lat, POP.car.lon));
    var tp = $('mpTip');
    if(tp) tp.textContent = '路线服务不可用，已显示直线距离 ' +
      (d0 < 1000 ? (Math.round(d0) + ' 米') : ((d0 / 1000).toFixed(1) + ' 公里'));
    fitRoute();
  }
  toast('路线服务不可达，已按直线显示');
}
function routeToCar(){
  if(!POP.car) return;
  if(!POP.me){ toast('未获取手机定位'); return; }
  var go = $('mpGo');
  if(go){
    go.disabled = true;
    go.innerHTML = '<span>路线规划中…</span>';
  }
  var me = POP.me, cw = POP.carWgs || gcj2wgs(POP.car.lat, POP.car.lon);
  var qs = me.lon.toFixed(6) + ',' + me.lat.toFixed(6) + ';'
    + cw.lon.toFixed(6) + ',' + cw.lat.toFixed(6)
    + '?overview=full&geometries=geojson';
  var srcs = [
    'https://routing.openstreetmap.de/routed-car/route/v1/driving/',
    'https://router.project-osrm.org/route/v1/driving/'
  ];
  var idx = 0;
  function restore(){
    if(go){ go.disabled = false; go.innerHTML = '<svg class="tb" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10.8 5.2c.3-.5.9-.8 1.2-.8s.9.3 1.2.8l5.5 14.1c.3.7-.4 1.4-1.1 1.1l-5.2-2.9c-.3-.2-.7-.2-1 0l-5.2 2.9c-.7.3-1.4-.4-1.1-1.1z" fill="currentColor" fill-opacity=".10" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/></svg><span>去找车</span>'; }
  }
  function next(){
    if(idx >= srcs.length){ routeFail(); return; }
    var url = srcs[idx++] + qs;
    var x = new XMLHttpRequest();
    x.open('GET', url, true);
    x.timeout = 18000;
    x.onload = function(){
      var ok = false;
      try{
        var r = JSON.parse(x.responseText).routes[0];
        if(r && r.geometry && r.geometry.coordinates && r.geometry.coordinates.length){
          var geo = r.geometry.coordinates, pts = [];
          pts.push(gps2gcj(me.lat, me.lon));
          for(var i = 0; i < geo.length; i++){ pts.push(gps2gcj(geo[i][1], geo[i][0])); }
          pts.push(POP.car);
          POP.route = pts;
          ok = true;
          var tp = $('mpTip');
          var d = r.distance || 0, du = r.duration || 0;
          if(tp) tp.textContent = '驾车全程 '
            + (d < 1000 ? (Math.round(d) + ' 米') : ((d / 1000).toFixed(1) + ' 公里'))
            + ' · 约 ' + Math.max(1, Math.round(du / 60)) + ' 分钟';
          restore();
          fitRoute();
        }
      }catch(e){ ok = false; }
      if(!ok) next();
    };
    x.onerror = function(){ next(); };
    x.ontimeout = function(){ next(); };
    try{ x.send(); }catch(e){ next(); }
  }
  next();
}
function closeMap(){
  var pop = $('mapPop');
  if(pop) pop.classList.remove('on');
}
function ago(ts){
  var t = num(ts); if(isNaN(t)) return '';
  var s2 = Math.round((Date.now() - t) / 1000);
  if(s2 < 90) return '刚刚更新';
  if(s2 < 3600) return Math.round(s2 / 60) + ' 分钟前';
  if(s2 < 86400) return Math.round(s2 / 3600) + ' 小时前';
  return Math.round(s2 / 86400) + ' 天前';
}

function paintRing3(okN, wtN, bdN){
  var pr0 = document.getElementById('ringOk');
  var L = (pr0 && pr0.getTotalLength) ? pr0.getTotalLength() : 560;
  var seg = [['ringOk', okN], ['ringWatch', wtN], ['ringBad', bdN]];
  var total = okN + wtN + bdN;
  var off = 0;
  seg.forEach(function(p){
    var el = $(p[0]);
    if(!el) return;
    var len = total > 0 ? (L * p[1] / total) : 0;
    if(len < 0.4){
      el.setAttribute('stroke-dasharray', '0 999');
      el.setAttribute('stroke-dashoffset', '0');
      el.setAttribute('stroke-linecap', 'butt');
      el.setAttribute('opacity', '0');
      return;
    }
    el.setAttribute('stroke-linecap', 'round');
    el.setAttribute('opacity', '1');
    el.setAttribute('stroke-dasharray', (len - 1.4).toFixed(1) + ' ' + (L + 60).toFixed(0));
    el.setAttribute('stroke-dashoffset', (-off).toFixed(1));
    off += len;
  });
}

function healthOf(data){
  var v = (data && data.vehicleStatus) || {};
  var add = v.additionalVehicleStatus || {};
  var maint = add.maintenanceStatus || {};
  var run = add.runningStatus || {};
  var safe = add.drivingSafetyStatus || {};
  var tyres = [
    maint.tyreStatusDriver, maint.tyreStatusPassenger,
    maint.tyreStatusDriverRear, maint.tyreStatusPassengerRear
  ].map(function(x){ return x ? parseFloat(x)/100 : NaN; });
  var ok = tyres.filter(function(x){ return !isNaN(x) && x >= 2.0 && x <= 2.9; }).length;
  var volt = parseFloat((maint.mainBatteryStatus || {}).voltage);
  var fuelPct = parseFloat(run.fuelLevelStatus);
  var score = 98;
  if(ok < 4) score -= (4 - ok) * 6;
  if(!isNaN(volt) && volt < 11.8) score -= 14;
  if(!isNaN(fuelPct) && fuelPct < 12) score -= 8;
  if(safe.trunkOpenStatus === '1') score -= 5;
  var svc = parseFloat(maint.distanceToService);
  if(!isNaN(svc) && svc < 0) score -= 6;
  if(score > 99) score = 99;
  if(score < 45) score = 45;
  return { score: score, tyres: tyres, volt: volt, has: !!(data && data.vehicleStatus) };
}

/* ===== v1.4-b296 · 首页「行车日志」：云端 journalLogV4 ===== */
var TripLog = (function(){
  var KEY = 'xr_trips_v3', AT = 'xr_trips_at_v3';
  var BUSY = false, LAST = 0, SHEET = false, OKAT = 0, WATCH = null;

  function rd(k, d){ try{ var v = localStorage.getItem(k); return (v === null || v === 'undefined') ? d : JSON.parse(v); }catch(e){ return d; } }
  function wr(k, v){ try{ localStorage.setItem(k, JSON.stringify(v)); }catch(e){} }
  function p2(n){ return n < 10 ? ('0' + n) : ('' + n); }
  function hm(ts){ var d = new Date(ts); return p2(d.getHours()) + ':' + p2(d.getMinutes()); }
  function dk(ts){ var d = new Date(ts); return d.getFullYear() + '-' + p2(d.getMonth() + 1) + '-' + p2(d.getDate()); }
  function r1(n){ return Math.round(n * 10) / 10; }
  function dur(ms){
    var m = Math.floor(ms / 60000);
    if(m < 1) return '不足 1 分钟';
    if(m < 60) return m + ' 分钟';
    return Math.floor(m / 60) + ' 小时 ' + (m % 60) + ' 分';
  }
  function list(){ var a = rd(KEY, []); return (a && a.length !== undefined) ? a : []; }

  function fetch(force){
    if(BUSY) return;
    var now = Date.now();
    /* 上次成功过就 45s 内不重复请求；上次失败只要 6s 就能重试，避免“同步失败”后长时间卡住 */
    if(!force && now - LAST < (OKAT ? 45000 : 6000)) return;
    if(typeof Android === 'undefined'){ setT('tlSrc', '本机接口不可用'); return; }
    BUSY = true; LAST = now;
    setT('tlSrc', '云端同步中…');
    /* 新网关 ms-vehicle-trail 优先 */
    if(Android.ngTrips){
      try{
        Android.ngTrips();
        if(WATCH){ clearTimeout(WATCH); }
        WATCH = setTimeout(function(){
          if(!BUSY) return;
          BUSY = false;
          setT('tlSrc', '同步超时 · 下拉刷新重试');
          renderCard();
          if(SHEET) renderSheet();
        }, 15000);
        return;
      }catch(e){}
    }
    BUSY = false;
    setT('tlSrc', '需要重新登录一次');
  }

  /* 时间字段兼容：毫秒 / 秒 / 日期字符串 都归一成毫秒 */
  function ts(v){
    if(v === null || v === undefined || v === '') return 0;
    var n = +v;
    if(!isNaN(n) && isFinite(n)) return n < 1e12 ? n * 1000 : n;
    var d = new Date(String(v).replace(/-/g, '/').replace('T', ' ').replace(/\.\d+.*$/, ''));
    return isNaN(d.getTime()) ? 0 : d.getTime();
  }

  function ingest(data){
    BUSY = false; OKAT = Date.now();
    if(WATCH){ clearTimeout(WATCH); WATCH = null; }
    var l = (data && (data.list || data.tripList || data.records || data.data)) || [];
    if(!l.length && data && data.length !== undefined) l = data;   /* 直接返回数组的情况 */
    var arr = [];
    for(var i = 0; i < l.length; i++){
      var t = l[i] || {};
      /* 云端 listForPage 返回的是 trackPoints（大写 P），点是 {latitude,longitude}；
         兼容旧的 trackpoints + {position:{latitude,longitude}} 结构 */
      var tp = t.trackPoints || t.trackpoints || t.trackPointsList || t.points || t.track || [];
      if(tp && tp.length === undefined) tp = [];
      var pa = tp.length ? decPos(tp[0].position || tp[0]) : null;
      var pb = tp.length ? decPos(tp[tp.length - 1].position || tp[tp.length - 1]) : null;
      var ss = ts(t.startTime || t.beginTime || t.startTs),
          ee = ts(t.endTime || t.stopTime || t.endTs);
      if(!ss || !ee) continue;
      arr.push({ s: ss, e: ee,
                 km: +(t.traveledDistance || t.mileage || t.distance || 0),
                 avg: +(t.avgSpeed || t.averageSpeed || 0),
                 fl: +(t.fuelConsumption || t.fuelUsed || 0),
                 f0: +(t.startFuelLevel || 0), f1: +(t.endFuelLevel || 0),
                 id: t.tripId || t.id,
                 a: pa, b: pb });
    }
    if(arr.length) arr.sort(function(x, y){ return y.s - x.s; });
    if(arr.length){ wr(KEY, arr); wr(AT, Date.now()); }
    var cachedCount = list().length;
    setT('tlSrc', arr.length ? '云端 · 近 30 天' : (cachedCount ? '云端暂无新行程 · 显示本地缓存' : '暂无新行程'));
    renderCard();
    if(SHEET) renderSheet();
  }

  function days(){
    var t0 = new Date(); t0.setHours(0, 0, 0, 0);
    var wk = new Date(t0.getTime()); wk.setDate(wk.getDate() - ((wk.getDay() + 6) % 7));
    return { today: t0.getTime(), week: wk.getTime() };
  }

  function stats(){
    var a = list(), d = days();
    var todayKm = 0, todayN = 0, weekKm = 0, all = 0;
    for(var i = 0; i < a.length; i++){
      var t = a[i];
      all += t.km;
      if(t.s >= d.week) weekKm += t.km;
      if(t.s >= d.today){ todayKm += t.km; todayN++; }
    }
    return { list: a, todayKm: r1(todayKm), todayN: todayN, weekKm: r1(weekKm), all: r1(all) };
  }

  /* b643 · 近 6 周每周里程柱状图（按自然周，周一为起点） */
  function renderBars(){
    var box = $('tlBars'); if(!box) return;
    var a = list(), d = days(), rows = [], max = 0, sum = 0, i, j;
    var WEEK = 7 * 86400000, w0 = d.week;      /* 本周一 00:00 */
    for(i = 5; i >= 0; i--){
      var s0 = w0 - i * WEEK, s1 = s0 + WEEK, km = 0;
      for(j = 0; j < a.length; j++){ if(a[j].s >= s0 && a[j].s < s1) km += a[j].km; }
      km = r1(km); sum += km;
      if(km > max) max = km;
      var st = new Date(s0);
      rows.push({ km: km, mo: st.getMonth() + 1, dd: st.getDate(), cur: i === 0 });
    }
    var h = '';
    for(i = 0; i < rows.length; i++){
      var r = rows[i];
      var pct = (max > 0 && r.km > 0) ? Math.max(6, Math.round(r.km / max * 92)) : 5;
      var tip = (r.km > 0 && (r.km === max || r.cur))
              ? (r.km >= 100 ? String(Math.round(r.km)) : r.km.toFixed(1)) : '';
      h += '<div class="tl-bar' + (r.cur ? ' today' : '') + (r.km > 0 ? '' : ' z') + '">' +
           '<i style="height:' + pct + '%"><u>' + tip + '</u></i>' +
           '<s>' + (r.cur ? '本周' : r.mo + '/' + r.dd) + '</s></div>';
    }
    box.innerHTML = h;
    var s6 = $('tl14Sum');
    if(s6) s6.textContent = '合计 ' + r1(sum).toFixed(1) + ' km';
  }

  function renderCard(){
    var el = $('tripCard'); if(!el) return;
    var s = stats();
    setT('tlTodayKm', s.todayKm.toFixed(1));
    setT('tlTodayN', String(s.todayN));
    setT('tlWeekKm', String(Math.round(s.weekKm)));
    setT('tlAllKm', String(Math.round(s.all)));
    renderBars();
    var t = s.list.length ? s.list[0] : null;   /* 接口按时间倒序 */
    var box = $('tlLastBox');
    if(t){
      setT('tlLastTime', '最近一段 / ' + dk(t.s).slice(5) + ' ' + hm(t.s));
      setT('tlLastDur', dur(t.e - t.s));
      setT('tlLastAvg', r1(t.avg).toFixed(1));
      setT('tlLastFuel', r1(t.fl).toFixed(1));
      setT('tlLastArrive', hm(t.e) + ' 到达');
      setT('tlLastKm', t.km.toFixed(1));
      if(box){ box.classList.add('has'); box.classList.remove('empty'); }
    }else{
      setT('tlLastTime', '最近一段 / 暂无行程记录');
      setT('tlLastDur', '--');
      setT('tlLastAvg', '--');
      setT('tlLastFuel', '--');
      setT('tlLastArrive', '--');
      setT('tlLastKm', '--');
      if(box){ box.classList.remove('has'); box.classList.add('empty'); }
    }
    fillCardLocs(t);
  }

  /* 卡片里的起终点地址：与抽屉列表共用同一套逆地理缓存 */
  function fillCardLocs(t){
    var a = $('tlLocA'), b = $('tlLocB'), box = $('tlLastBox');
    if(!a || !b || !box) return;
    if(!t || !t.a || !t.b || !isFinite(t.a.lat) || !isFinite(t.a.lon) || !isFinite(t.b.lat) || !isFinite(t.b.lon)){
      setT('tlLocA', '未上报');
      setT('tlLocB', '未上报');
      box.removeAttribute('data-s');
      return;
    }
    var stamp = String(t.s);
    box.setAttribute('data-s', stamp);
    setT('tlLocA', '读取中…');
    setT('tlLocB', '读取中…');
    rgx(t.a.lat, t.a.lon, function(o){
      if(box.getAttribute('data-s') === stamp) setT('tlLocA', geoFullShort(o) || '位置暂缺');
    });
    rgx(t.b.lat, t.b.lon, function(o){
      if(box.getAttribute('data-s') === stamp) setT('tlLocB', geoFullShort(o) || '位置暂缺');
    });
  }
  function dayLabel(k){
    var d = days();
    if(k === dk(d.today)) return '今天 · ' + k.slice(5);
    var y = new Date(d.today); y.setDate(y.getDate() - 1);
    if(k === dk(y.getTime())) return '昨天 · ' + k.slice(5);
    return k.slice(5);
  }

  function diag(d){
    if(!d) return rd('xr_trip_diag', null);
    wr('xr_trip_diag', d);
    if(SHEET) renderSheet();
    return d;
  }

  function renderSheet(){
    var box = $('tripList'); if(!box) return;
    var a = list();
    if(!a.length){
      var d0 = diag(), line = '云端近 30 天没有返回行程 · 抽屉内下拉可重试';
      if(d0){
        line = '最近一次：HTTP ' + (d0.http || '-') + ' · code ' + (d0.code === undefined || d0.code === '' ? '-' : d0.code)
             + ' · ' + (d0.n || 0) + ' 条' + (d0.err ? (' · ' + d0.err) : '');
      }
      box.innerHTML = '<div class="tsheet-empty"><b>暂无行程记录</b><s>' + line + '</s></div>';
      return;
    }
    var g = {}, order = [];
    for(var i = 0; i < a.length; i++){
      var k = dk(a[i].s);
      if(!g[k]){ g[k] = []; order.push(k); }
      g[k].push(a[i]);
    }
    order.sort(); order.reverse();
    var html = '';
    for(var j = 0; j < order.length; j++){
      var key = order[j], arr = g[key], km = 0;
      for(var m = 0; m < arr.length; m++) km += arr[m].km;
      html += '<div class="tsday"><div class="tsday-h"><b>' + dayLabel(key) + '</b><s>'
            + arr.length + ' 段 · ' + r1(km).toFixed(1) + ' km</s></div>';
      for(var n = 0; n < arr.length; n++){
        var t = arr[n];
        html += '<div class="tsrow" data-s="' + t.s + '"><div class="tsr-l"><b>' + hm(t.s) + ' → ' + hm(t.e) + '</b><s>'
              + dur(t.e - t.s) + ' · 均速 ' + r1(t.avg) + ' km/h · 耗油 ' + r1(t.fl) + ' L</s>'
              + '<em class="ts-loc wait"'
              + (t.a && t.b ? ' data-la="' + t.a.lat + '" data-lo="' + t.a.lon + '" data-lb="' + t.b.lat + '" data-lob="' + t.b.lon + '"' : '')
              + '></em></div>'
              + '<div class="tsr-r"><b>' + t.km.toFixed(1) + '<u>km</u></b><i class="ts-chev">›</i></div></div>';
      }
      html += '</div>';
    }
    box.innerHTML = html;
    [].forEach.call(box.querySelectorAll('.tsrow'), function(row){
      row.onclick = function(){
        var st = +row.getAttribute('data-s'), a = list();
        for(var q = 0; q < a.length; q++){ if(a[q].s === st){ openDetail(a[q]); return; } }
      };
    });
    fillLocs();
  }

  /* ---- 列表里的「大致地点」：省市区/街道，异步补 --- */
  function shortAddr(s){
    s = rgClean(s || '');
    s = stripAdminPrefix(s);
    return s;
  }
  function paintLoc(c){
    var a = c.getAttribute('data-a'), b = c.getAttribute('data-b');
    if(a && b){ c.textContent = (a === b ? a : a + ' → ' + b); if(c.className) c.className = 'ts-loc'; }
  }
  function fillLocs(){
    var box = $('tripList'); if(!box) return;
    var cells = box.querySelectorAll('.ts-loc');
    for(var i = 0; i < cells.length; i++){
      (function(c){
        var la = parseFloat(c.getAttribute('data-la')), lo = parseFloat(c.getAttribute('data-lo')),
            lb = parseFloat(c.getAttribute('data-lb')), lob = parseFloat(c.getAttribute('data-lob'));
        if(isNaN(la) || isNaN(lo) || isNaN(lb) || isNaN(lob)){
          c.textContent = '位置未上报'; c.className = 'ts-loc na'; return;
        }
        rgx(la, lo, function(o){ c.setAttribute('data-a', geoFullShort(o) || '位置暂缺'); paintLoc(c); });
        rgx(lb, lob, function(o){ c.setAttribute('data-b', geoFullShort(o) || '位置暂缺'); paintLoc(c); });
      })(cells[i]);
    }
  }

  function stateOn(){ try{ return !!(history.state && history.state.tripSheet); }catch(e){ return false; } }
  function openSheet(){
    var s = $('tripSheet'); if(!s) return;
    SHEET = true;
    renderSheet();
    /* 有缓存先渲染；节流窗口外仍会静默刷新，避免打开抽屉时空白或重复请求 */
    fetch(false);
    s.classList.add('on'); s.setAttribute('aria-hidden', 'false');
    if(!stateOn()){ try{ history.pushState({ tripSheet: 1 }, ''); }catch(e){} }
  }
  function closeSheet(){
    var s = $('tripSheet'); if(!s) return;
    var had = stateOn();
    SHEET = false;
    s.classList.remove('on'); s.setAttribute('aria-hidden', 'true');
    if(had){ try{ history.back(); }catch(e){} }
  }
  /* 系统返回手势（小米/全面屏）走 WebView 历史时也能收掉抽屉 */
  window.addEventListener('popstate', function(){
    if(SHEET){
      SHEET = false;
      var s = $('tripSheet');
      if(s){ s.classList.remove('on'); s.setAttribute('aria-hidden', 'true'); }
    }
  });

  /* 抽屉把手下拉关闭（触摸手势兜底） */
  (function(){
    var bar = document.querySelector('#tripSheet .tsheet-bar');
    if(!bar || bar.__drag) return;
    bar.__drag = 1;
    var sy = 0, dy = 0, moving = false;
    bar.addEventListener('touchstart', function(e){
      moving = true; dy = 0; sy = e.touches[0].clientY;
    }, false);
    bar.addEventListener('touchmove', function(e){
      if(!moving) return; dy = e.touches[0].clientY - sy;
    }, false);
    bar.addEventListener('touchend', function(){
      if(moving && dy > 60){ try{ closeSheet(); }catch(e){} }
      moving = false;
    }, false);
  })();

  /* ---- 坐标解码：车机 GPS 以 1/3,600,000 度（毫角秒）上报，WGS84 ---- */
  var DEC = 3600000;

  function decPos(p){
    if(!p) return null;
    if(p.position) p = p.position;
    var la = parseFloat(p.latitude !== undefined ? p.latitude : p.lat),
        lo = parseFloat(p.longitude !== undefined ? p.longitude : (p.lon !== undefined ? p.lon : p.lng));
    if(isNaN(la) || isNaN(lo)) return null;
    if(Math.abs(la) > 90 || Math.abs(lo) > 180){ la = la / DEC; lo = lo / DEC; }
    return { lat: la, lon: lo };
  }

    /* ---- 瓦片地图：WGS84 → GCJ-02 后取高德路网瓦片（中文注记、无需 key） ---- */
  function outCN(la, lo){ return lo < 72.004 || lo > 137.8347 || la < 0.8293 || la > 55.8271; }
  function tfLat(x, y){
    var r = -100 + 2 * x + 3 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * Math.sqrt(Math.abs(x));
    r += (20 * Math.sin(6 * x * Math.PI) + 20 * Math.sin(2 * x * Math.PI)) * 2 / 3;
    r += (20 * Math.sin(y * Math.PI) + 40 * Math.sin(y / 3 * Math.PI)) * 2 / 3;
    r += (160 * Math.sin(y / 12 * Math.PI) + 320 * Math.sin(y * Math.PI / 30)) * 2 / 3;
    return r;
  }
  function tfLon(x, y){
    var r = 300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * Math.sqrt(Math.abs(x));
    r += (20 * Math.sin(6 * x * Math.PI) + 20 * Math.sin(2 * x * Math.PI)) * 2 / 3;
    r += (20 * Math.sin(x * Math.PI) + 40 * Math.sin(x / 3 * Math.PI)) * 2 / 3;
    r += (150 * Math.sin(x / 12 * Math.PI) + 300 * Math.sin(x / 30 * Math.PI)) * 2 / 3;
    return r;
  }
  function wgs2gcj(la, lo){
    if(outCN(la, lo)) return { lat: la, lon: lo };
    var a = 6378245.0, ee = 0.00669342162296594323;
    var dLat = tfLat(lo - 105, la - 35), dLon = tfLon(lo - 105, la - 35);
    var rad = la / 180 * Math.PI, m = Math.sin(rad);
    m = 1 - ee * m * m;
    var sm = Math.sqrt(m);
    dLat = (dLat * 180) / ((a * (1 - ee)) / (m * sm) * Math.PI);
    dLon = (dLon * 180) / (a / sm * Math.cos(rad) * Math.PI);
    return { lat: la + dLat, lon: lo + dLon };
  }

  function mercY(lat){
    var r = lat * Math.PI / 180;
    return (1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2;
  }
  function proj(lat, lon, z){
    var s = 256 * Math.pow(2, z);
    return { x: (lon + 180) / 360 * s, y: mercY(lat) * s };
  }
  function renderMap(box, a, b, pts){
    if(!box) return;
    var w = box.clientWidth || 720, h = box.clientHeight || 300;
    var g = [], i;
    var onlyAB = !(pts && pts.length > 2) && a && b;
    if(pts && pts.length > 1){
      for(i = 0; i < pts.length; i++) g.push(wgs2gcj(pts[i].lat, pts[i].lon));
    } else if(a && b){
      g = [wgs2gcj(a.lat, a.lon), wgs2gcj(b.lat, b.lon)];
    }
    if(!g.length) return;
    if(g.length === 1) g.push(g[0]);
    var minLa = g[0].lat, maxLa = g[0].lat, minLo = g[0].lon, maxLo = g[0].lon;
    for(i = 1; i < g.length; i++){
      if(g[i].lat < minLa) minLa = g[i].lat;
      if(g[i].lat > maxLa) maxLa = g[i].lat;
      if(g[i].lon < minLo) minLo = g[i].lon;
      if(g[i].lon > maxLo) maxLo = g[i].lon;
    }
    var z = 16, p1, p2;
    for(; z > 9; z--){
      p1 = proj(minLa, minLo, z); p2 = proj(maxLa, maxLo, z);
      if(Math.abs(p1.x - p2.x) < w * .8 && Math.abs(p1.y - p2.y) < h * .66) break;
    }
    /* 长行程降到 z=9 仍放不下时，循环退出时 p1/p2 还停在 z=10，必须按最终 z 重算一次 */
    p1 = proj(minLa, minLo, z); p2 = proj(maxLa, maxLo, z);
    var x0 = (p1.x + p2.x) / 2 - w / 2, y0 = (p1.y + p2.y) / 2 - h / 2;
    var max = Math.pow(2, z) - 1;
    var t0x = Math.floor(x0 / 256), t1x = Math.floor((x0 + w) / 256);
    var t0y = Math.floor(y0 / 256), t1y = Math.floor((y0 + h) / 256);
    var html = '';
    for(var tx = t0x; tx <= t1x; tx++){
      for(var ty = t0y; ty <= t1y; ty++){
        if(ty < 0 || ty > max) continue;
        var wx = ((tx % (max + 1)) + (max + 1)) % (max + 1);
        var host = 'webrd0' + (Math.abs(tx + ty) % 4 + 1) + '.is.autonavi.com';
        html += '<img class="tdmt" src="https://' + host + '/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x='
             + wx + '&y=' + ty + '&z=' + z + '" style="left:' + Math.round(tx * 256 - x0)
             + 'px;top:' + Math.round(ty * 256 - y0) + 'px">';
      }
    }
    if(g.length > 2){
      var d = '';
      for(i = 0; i < g.length; i++){
        var pp = proj(g[i].lat, g[i].lon, z);
        d += (i ? 'L' : 'M') + (pp.x - x0).toFixed(1) + ' ' + (pp.y - y0).toFixed(1);
      }
      html += '<svg class="tdline" viewBox="0 0 ' + w + ' ' + h + '" preserveAspectRatio="none">'
           +  '<path d="' + d + '" fill="none" stroke="rgba(4,18,10,.5)" stroke-width="11" stroke-linecap="round" stroke-linejoin="round"/>'
           +  '<path d="' + d + '" fill="none" stroke="#35D06A" stroke-width="6.5" stroke-linecap="round" stroke-linejoin="round"/>'
           +  '</svg>';
    } else if(onlyAB){
      /* 轨迹接口没回点时，用虚线连起终点：明确是“仅起终点”，不能冒充真实轨迹 */
      var da = 'M' + (proj(g[0].lat,g[0].lon,z).x-x0).toFixed(1) + ' ' + (proj(g[0].lat,g[0].lon,z).y-y0).toFixed(1)
             + 'L' + (proj(g[1].lat,g[1].lon,z).x-x0).toFixed(1) + ' ' + (proj(g[1].lat,g[1].lon,z).y-y0).toFixed(1);
      html += '<svg class="tdline" viewBox="0 0 ' + w + ' ' + h + '" preserveAspectRatio="none">'
           +  '<path d="' + da + '" fill="none" stroke="rgba(216,181,106,.78)" stroke-width="3" stroke-dasharray="9 7" stroke-linecap="round"/>'
           +  '</svg>';
    }
    var pa = proj(g[0].lat, g[0].lon, z), pb = proj(g[g.length - 1].lat, g[g.length - 1].lon, z);
    var ax = pa.x - x0, ay = pa.y - y0, bx = pb.x - x0, by = pb.y - y0;
    html += '<i class="tdmk a" style="left:' + Math.round(ax - 11) + 'px;top:' + Math.round(ay - 11) + 'px">A</i>'
         +  '<i class="tdmk b" style="left:' + Math.round(bx - 11) + 'px;top:' + Math.round(by - 11) + 'px">B</i>';
    if(g.length > 2) html += '<i class="tdtp">' + g.length + ' 个轨迹点</i>';
    else if(onlyAB) html += '<i class="tdtp abonly">仅起终点 · 无轨迹点</i>';
    html += '<i class="tdatt">© 高德地图</i>';
    box.className = box.className.replace(/\s*dk/, '') + (/light/.test(document.body.className || '') ? '' : ' dk');
    box.innerHTML = html;
  }

  /* ---- 通用 GET：优先走原生桥（绕开 file:// 的跨域限制），否则 XHR ---- */
  var HCB = {}, HN = 0;
  window.__http = function(id, body, err){
    var f = HCB[id]; if(!f) return;
    delete HCB[id];
    f(body || '', err || '');
  };
  function httpGet(url, cb){
    if(window.Android && typeof Android.webGet === 'function'){
      HN++;
      var id = 'g' + HN;
      HCB[id] = function(body, err){
        if(!body && err) cb('', err);
        else cb(body || '', '');
      };
      try{ Android.webGet(id, url); return; }catch(e){ delete HCB[id]; }
    }
    var x = new XMLHttpRequest();
    try{ x.open('GET', url, true); }catch(e){ cb('', 'xhr'); return; }
    x.timeout = 10000;
    x.onload = function(){ cb(x.responseText || '', ''); };
    x.onerror = x.ontimeout = function(){ cb('', 'net'); };
    try{ x.send(); }catch(e){ cb('', 'xhr'); }
  }
  window.__xrHttpGet = httpGet;

  /* ---- 逆地理：省市区 + 街道（bigdatacloud） ---- */
  var RGPEND = {};
  function rgParse(body, lat, lon, cb){
    var txt = '';
    try{
      var j = JSON.parse(body);
      var ad = (((j.localityInfo || {}).administrative) || []), p = [], st = '';
      for(var i = 0; i < ad.length; i++){
        var lv = +ad[i].adminLevel, nm = (ad[i].name || '').replace(/\s/g, '');
        if(!nm) continue;
        if(nm === '中华人民共和国' || nm === '中国') continue;
        if(lv <= 6) p.push(nm);
        else if(lv >= 8) st = nm;
      }
      txt = p.join('') + (st || '');
    }catch(e){}
    if(txt){ try{ localStorage.setItem('rgv2:' + lat.toFixed(3) + ',' + lon.toFixed(3), txt); }catch(e){} }
    cb(txt);
  }
  function rgClean(s){
    s = (s || '').replace(/^中华人民共和国/, '').replace(/^中国/, '');
    return s;
  }
  function rgRoad(lat, lon, cb){
    var hit = '';
    try{ hit = localStorage.getItem('rgv2:' + lat.toFixed(3) + ',' + lon.toFixed(3)) || ''; }catch(e){}
    if(hit){ cb(rgClean(hit)); return; }
    var k = lat.toFixed(4) + ',' + lon.toFixed(4);
    if(RGPEND[k]){ RGPEND[k].push(cb); return; }
    RGPEND[k] = [cb];
    var done = function(txt){
      var arr = RGPEND[k] || [];
      delete RGPEND[k];
      for(var i = 0; i < arr.length; i++){ try{ arr[i](txt || '地址暂缺'); }catch(e){} }
    };
    var url = 'https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=' + lat.toFixed(6)
            + '&longitude=' + lon.toFixed(6) + '&localityLanguage=zh';
    /* 先走高德（国内可达），失败再退回 bigdatacloud */
    var g = gps2gcj(lat, lon);
    httpGet('https://ditu.amap.com/service/regeo?longitude=' + g.lon.toFixed(6)
        + '&latitude=' + g.lat.toFixed(6), function(abody){
      var t = '';
      try{
        var j = JSON.parse(abody || 'null') || {};
        var d = j.data || {};
        var rl = d.road_list || [], best = null, bl = 999;
        for(var i = 0; i < rl.length; i++){
          var lv = parseInt(rl[i].level, 10);
          if(!lv || isNaN(lv)) lv = 99;
          if(lv < bl){ bl = lv; best = rl[i]; }
        }
        var city = d.city || d.province || '';
        var dist = (d.district && d.district !== city) ? d.district : '';
        t = city + dist;
        if(best && best.name) t += (t ? '·' : '') + best.name;
      }catch(e){}
      if(t){ done(t); return; }
      httpGet(url, function(body, err){
        if(!body){ done(''); return; }
        rgParse(body, lat, lon, done);
      });
    });
  }

  /* 优先高德 JS 精确逆地理，失败退回道路级 */
  function rgx(lat, lon, cb){
    geoLookup(lat, lon, function(o){
      if(o && o.full){ cb(o); return; }
      rgRoad(lat, lon, function(s){
        cb({ full: s || '', district: '', township: '', road: '', no: '', spot: '', src: 'road' });
      });
    });
  }

  var TDSEQ = 0, TWAIT = {}, TDTRIP = null;
  function trackKey(t){ return 'xr_tp_' + (t.id || (t.s + '_' + t.e)); }
  function cachedTrack(t){
    try{ var a = JSON.parse(localStorage.getItem(trackKey(t)) || 'null'); return (a && a.length > 1) ? a : null; }catch(e){ return null; }
  }
  function saveTrack(t, a){ try{ localStorage.setItem(trackKey(t), JSON.stringify(a)); }catch(e){} }
  function pickPts(o, d){
    if(!o || d > 3) return null;
    if(o.length !== undefined){
      if(o.length && typeof o[0] === 'object') return o;
      return null;
    }
    if(typeof o !== 'object') return null;
    for(var k in o){
      if(!Object.prototype.hasOwnProperty.call(o, k)) continue;
      var r = pickPts(o[k], d + 1);
      if(r) return r;
    }
    return null;
  }
  function track(t, cb){
    try{ licReadCfg(); if(!licIsOk()){ window.__licOpenDlg('NOT_LICENSED'); toast('行程轨迹需要激活授权'); cb([]); return; } }catch(eLic5){}
    var hit = cachedTrack(t);
    if(hit){ cb(hit); return; }
    if(typeof Android === 'undefined' || !Android.ngTripReq){ cb([]); return; }
    /* 按 tripId 分桶登记回调：车端 T-Box 轨迹接口可能 30s 以上才回，
       旧实现用单个全局回调，晚到的上一条轨迹会被错画到下一条行程上 */
    var key = String(t.id || (t.s + '_' + t.e));
    if(TWAIT[key] && TWAIT[key].tm) clearTimeout(TWAIT[key].tm);
    TWAIT[key] = { t: t, cb: cb, tm: setTimeout(function(){
      var w = TWAIT[key]; if(!w) return; delete TWAIT[key]; if(TWAIT._cur === key) delete TWAIT._cur; w.cb([]);
    }, 45000) };
    /* 原生 TrackTask 的第 3 个参数只作为回调 tid；TrackTask 会把它从 GET 请求体里摘掉。
       轨迹服务对带 body 的 GET 直接 400，但 tid 仍需回传，故这里继续传 key。 */
    TWAIT._cur = key;
    try{
      Android.ngTripReq('GET', '/ms-vehicle-trail/api/v1.0/journalLog/trackpoint/list?tripId='
        + encodeURIComponent(t.id) + '&startTime=' + t.s + '&endTime=' + t.e, key);
    }
    catch(e){ var w0 = TWAIT[key]; if(w0){ clearTimeout(w0.tm); delete TWAIT[key]; } if(TWAIT._cur === key) delete TWAIT._cur; cb([]); }
  }
  function onTrack(res){
    var key = String((res && res.tid) || '');
    if(!key) key = TWAIT._cur || '';
    var w = key ? TWAIT[key] : null;
    if(!w) return;  /* 已超时或不属于当前行程的响应，直接丢弃 */
    if(TWAIT._cur === key) delete TWAIT._cur;
    if(w.tm) clearTimeout(w.tm);
    delete TWAIT[key];
    var out = [];
    try{
      var d = res && res.data;
      if(typeof d === 'string') d = JSON.parse(d);
      var arr = pickPts(d, 0) || [];
      for(var i = 0; i < arr.length; i++){
        var p = decPos(arr[i]);
        if(p && isFinite(p.lat) && isFinite(p.lon)) out.push({ lat: p.lat, lon: p.lon });
      }
    }catch(e){}
    if(out.length > 1 && w.t) saveTrack(w.t, out);
    if(w.cb) w.cb(out);
  }

  function openDetail(t){
    var el = $('tripDetail'); if(!el || !t) return;
    TDSEQ++; var seq = TDSEQ;
    TDTRIP = String(t.id || (t.s + '_' + t.e));
    el.classList.add('on'); el.setAttribute('aria-hidden', 'false');
    setT('tdDate', dk(t.s).slice(5) + '  ' + hm(t.s) + ' → ' + hm(t.e));
    setT('tdKm', t.km.toFixed(1) + ' km');
    setT('tdDur', dur(t.e - t.s));
    setT('tdAvg', r1(t.avg) + ' km/h');
    setT('tdFuel', r1(t.fl) + ' L');
    setT('tdTimeA', dk(t.s).slice(5) + ' ' + hm(t.s));
    setT('tdTimeB', hm(t.e));
    setT('tdNote', '起点 / 终点由车机上报坐标解算（WGS84），地址由高德逆地理精确到街道 / 门牌 / 小区');
    var map = $('tdMap'), ph = $('tdMapPh');
    var ct = cachedTrack(t), lastPts = ct || null;
    function draw(pts){
      if(pts) lastPts = pts;
      if(!el.classList.contains('on') || TDTRIP !== String(t.id || (t.s + '_' + t.e))) return;
      if(map) map.classList.remove('empty');
      if(ph) ph.style.display = 'none';
      try{ renderMap(map, t.a, t.b, lastPts); }catch(e){}
    }
    if(ct || (t.a && t.b)){
      draw(ct);
      /* 360ms 后再按最新点重绘一次：若轨迹接口先回，必须用新点，不能拿旧的空值把轨迹盖回起终点虚线 */
      setTimeout(function(){ draw(lastPts); }, 360);
      setT('tdAddrA', '解析中…'); setT('tdAddrB', '解析中…');
      if(t.a) rgx(t.a.lat, t.a.lon, function(o){
        if(!el.classList.contains('on')) return;
        setT('tdAddrA', geoFull(o) || '地址暂缺');
        setT('tdTimeA', dk(t.s).slice(5) + ' ' + hm(t.s));
      });
      if(t.b) rgx(t.b.lat, t.b.lon, function(o){
        if(!el.classList.contains('on')) return;
        setT('tdAddrB', geoFull(o) || '地址暂缺');
        setT('tdTimeB', hm(t.e));
      });
      if(ct) setT('tdNote', '轨迹点 ' + ct.length + ' 个 · 车机 T-Box 上报');
    } else {
      if(map){ map.classList.add('empty'); map.innerHTML = '<i class="tdmap-ph">这段行程没有上报起终点坐标</i>'; }
      setT('tdAddrA', '未上报'); setT('tdAddrB', '未上报');
    }
    if(!ct){
      track(t, function(pts){
        if(TDTRIP !== String(t.id || (t.s + '_' + t.e))) return;
        if(pts.length > 1){
          draw(pts);
          setT('tdNote', '轨迹点 ' + pts.length + ' 个 · 车机 T-Box 上报');
        } else if(map && !(t.a && t.b)){
          map.classList.add('empty');
          map.innerHTML = '<i class="tdmap-ph">这段行程没有上报轨迹</i>';
        } else {
          setT('tdNote', '轨迹接口未返回轨迹点 · 图中虚线仅连接起点与终点');
        }
      });
    }
    if(SHEET) closeSheet();
    el.classList.add('on'); el.setAttribute('aria-hidden', 'false');
  }
  function closeDetail(){
    var el = $('tripDetail'); if(!el) return;
    TDSEQ++;
    TDTRIP = null;
    el.classList.remove('on'); el.setAttribute('aria-hidden', 'true');
  }

  function fail(){
    BUSY = false;
    if(WATCH){ clearTimeout(WATCH); WATCH = null; }
    renderCard();
    if(SHEET) renderSheet();
  }

  return { fetch: fetch, ingest: ingest, renderCard: renderCard, renderSheet: renderSheet,
           openSheet: openSheet, closeSheet: closeSheet, list: list, fail: fail, diag: diag,
           openDetail: openDetail, closeDetail: closeDetail, onTrack: onTrack,
           openLast: function(){
             var a = list(); if(a.length) openDetail(a[0]);
           } };
})();

(function(){
  var more = $('tlMore'); if(more) more.onclick = function(){ TripLog.openSheet(); };
  var x = $('tripClose'); if(x) x.onclick = function(){ TripLog.closeSheet(); };
  var mk = $('tripMask'); if(mk) mk.onclick = function(){ TripLog.closeSheet(); };
  var lb = $('tlLastBox');
  if(lb) lb.onclick = function(){ if(lb.classList.contains('has')) TripLog.openLast(); };
  var dc = $('tdClose'); if(dc) dc.onclick = function(){ TripLog.closeDetail(); };
  var dm = $('tdMask'); if(dm) dm.onclick = function(){ TripLog.closeDetail(); };

  TripLog.renderCard();
})();

function render(data){
  LAST = data;
  /* 新车况落地后，结算“最近操作”里等待确认的指令是否已在车端生效 */
  try{ settleOps(); }catch(e0){}
  var v = (data && data.vehicleStatus) || {};
  var basic = v.basicVehicleStatus || {};
  var add = v.additionalVehicleStatus || {};
  var maint = add.maintenanceStatus || {};
  var run = add.runningStatus || {};
  var clim = add.climateStatus || {};
  var safe = add.drivingSafetyStatus || {};
  var bat = maint.mainBatteryStatus || {};
  var has = !!(data && data.vehicleStatus);
  var odo = num(maint.odometer);
  var spd = num(basic.speed);
  var fcm = num(run.aveFuelConsumption);

  /* 行车日志：拉取云端 journalLogV4（1 分钟内不重复请求） */
  TripLog.fetch(false);

  var on = basic.engineStatus === 'engine_on';
  var locked = safe.doorLockStatusDriver === '1';
  var brake = (safe.handBrakeStatus === '1' || safe.electricParkBrakeStatus === '1');
  var winShut = ['winStatusDriver','winStatusPassenger','winStatusDriverRear','winStatusPassengerRear']
    .every(function(k){ return clim[k] === '2'; });

  /* ---- 首页 ---- */
  var rangeNum = num(basic.distanceToEmpty);
  if(isNaN(rangeNum)){
    __rangeAnim.last = NaN; __rangeAnim.cur = 0; setT('hRangeQuick', '--');
  } else {
    __rangeAnim.last = rangeNum;
    if(navState().cur !== 'pHome'){
      __rangeAnim.cur = Math.round(rangeNum); setT('hRangeQuick', String(Math.round(rangeNum)));
    } else if(__rangeAnim.pending){
      rangeIntro();
    } else if(Date.now() >= __rangeAnim.introUntil){
      /* 轮询刷新只更新数值，不再从 0 重播 */
      __rangeAnim.cur = Math.round(rangeNum); setT('hRangeQuick', String(Math.round(rangeNum)));
    }
  }
  setRangeFuel(run.fuelLevel, run.fuelLevelStatus);
  setBadge('stDoor', has ? (locked ? '车门已锁' : '车门未锁') : '车门 --', has && !locked);
  setBadge('stWin', has ? (winShut ? '车窗已关' : '车窗未关') : '车窗 --', has && !winShut);
  /* 手刹释放不是故障，不再标黄；只有「未启用且有溜车风险」才提示 */
  setBadge('stBrake', has ? (brake ? '手刹已启用' : '手刹已释放') : '手刹 --', false);

  var cpT = $('connPillT'), cpB = $('connPill');
  var hcT = $('heroConnT'), hcB = $('heroConn');
  if(cpT) cpT.textContent = has ? '已连接' : (CFG.token ? '等待连接' : '未登录');
  if(hcT) hcT.textContent = has ? '已连接' : (CFG.token ? '等待连接' : '未连接');
  if(cpB){
    cpB.classList.toggle('on', !!has);
    cpB.classList.toggle('bad', !has && !!CFG.token);
  }
  if(hcB){
    hcB.classList.toggle('on', !!has);
    hcB.classList.toggle('bad', !has && !!CFG.token);
  }
  var upTxt = has ? ago(v.updateTime || (data||{}).updateTime) : '';
  setT('updT', upTxt ? ('· ' + upTxt) : '');

  var svc = num(maint.distanceToService);
  setT('hSvcV', isNaN(svc) ? '--' : comma(Math.round(svc)));
  setLoc(basic);
  LOC.ts = (data && data.vehicleStatus) ? data.vehicleStatus.updateTime : 0;

  var qd = $('qLockDisc'), qt = $('qLockTxt');
  if(qd) qd.classList.toggle('on', !locked);
  if(qt) qt.textContent = locked ? '解锁' : '上锁';
  var asL2 = assertOf('lock'), lockedU = (asL2 !== null) ? asL2 : locked;
  var asT2 = assertOf('trunk'), trunkU = (asT2 !== null) ? asT2 : (safe.trunkOpenStatus === '1');
  var qls = $('qLockS');
  if(qls){ qls.textContent = has ? (lockedU ? '已锁车' : '已解锁') : '--'; qls.className = (has && !lockedU) ? 'on' : ''; }
  var qts = $('qTrunkS');
  if(qts){ qts.textContent = has ? (trunkU ? '已开启' : '已关') : '--';
    qts.className = (has && trunkU) ? 'on' : ''; }

  paintCtrl();

  /* ---- 车况页：诊断头 ---- */
  var h = healthOf(data);
  var score = has ? h.score : 0;
  setT('healthV', has ? String(score) : '--');
  setT('healthBig', has ? String(score) : '--');
  var word = !has ? '暂无数据' : (score >= 95 ? '状态良好' : (score >= 85 ? '需留意' : '建议检查'));
  setT('healthT', word);
  setT('healthBigT', word);
  setT('condTs', has ? ('上次同步 · ' + (ago(v.updateTime || (data || {}).updateTime) || '刚刚'))
    : '上次同步 · --');

  function dotOf(id, cls){
    var e = $(id);
    if(e) e.className = 'dt ' + cls;
  }

  /* 发动机 */
  var engState = !has ? 'gr' : 'ok';
  setT('engV', !has ? '--' : (on ? '运行中' : '正常'));
  dotOf('engDot', engState);
  setT('engT', !has ? '暂无数据' : (on ? '运转中' : '已熄火'));

  /* 蓄电池 */
  var volt = num(bat.voltage);
  var batState = isNaN(volt) ? 'gr' : (volt < 11.8 ? 'bd' : (volt < 12.2 ? 'wt' : 'ok'));
  setT('batV', isNaN(volt) ? '--' : (volt.toFixed(1) + 'V'));
  dotOf('batDot', batState);
  setT('batT', isNaN(volt) ? '暂无数据'
    : (volt < 11.8 ? '电压偏低' : (volt < 12.2 ? '电压略低' : '电压正常')));

  /* 胎压 */
  var tKeys = ['tyreStatusDriver','tyreStatusPassenger','tyreStatusDriverRear','tyreStatusPassengerRear'];
  var wKeys = ['tyrePreWarningDriver','tyrePreWarningPassenger','tyrePreWarningDriverRear','tyrePreWarningPassengerRear'];
  var tVals = [], tBad = 0, tWatch = 0;
  tKeys.forEach(function(k, i){
    var bar = num(maint[k]) / 100;
    tVals.push(bar);
    if(isNaN(bar)) return;
    if(maint[wKeys[i]] === '1' || bar < 2.0 || bar > 2.9) tBad++;
    else if(bar < 2.2 || bar > 2.75) tWatch++;
  });
  var tNames = ['左前','右前','左后','右后'];
  var okT = [], tLbl = [];
  tVals.forEach(function(x, i){
    if(!isNaN(x)){ okT.push(x); tLbl.push(tNames[i]); }
  });
  var avg = okT.length ? okT.reduce(function(x, y){ return x + y; }, 0) / okT.length : NaN;
  setT('tyreV', isNaN(avg) ? '--' : avg.toFixed(2));
  var tyreState = isNaN(avg) ? 'gr' : (tBad ? 'bd' : (tWatch ? 'wt' : 'ok'));
  dotOf('tyreDot', tyreState);
  setT('tyreT', isNaN(avg) ? '暂无数据'
    : (tBad ? (tBad + ' 轮偏低') : (tWatch ? (tWatch + ' 轮略低') : '四轮正常')));

  /* 其它项判定 */
  var cool = num(run.engineCoolantTemperature);
  var coolState = isNaN(cool) ? 'gr' : (cool > 105 ? 'bd' : (cool > 100 ? 'wt' : 'ok'));
  fcm = num(run.aveFuelConsumption);
  var fcState = isNaN(fcm) ? 'gr' : (fcm > 12 ? 'wt' : 'ok');
  var trunkState = !has ? 'gr' : (safe.trunkOpenStatus === '1' ? 'wt' : 'ok');
  var lockState = !has ? 'gr' : (locked ? 'ok' : 'wt');
  var winState = !has ? 'gr' : (winShut ? 'ok' : 'wt');
  var svc = num(maint.distanceToService);
  var svcState = isNaN(svc) ? 'gr' : (svc < 0 ? 'bd' : (svc < 500 ? 'wt' : 'ok'));
  var sunPos = num(clim.sunroofPos);
  var sunState = has ? (sunPos > 0 ? 'wt' : 'ok') : 'gr';

  var cnt = { ok: 0, wt: 0, bd: 0 };
  [engState, batState, tyreState, coolState, fcState,
   trunkState, lockState, winState, svcState, sunState].forEach(function(x){
    if(x === 'ok') cnt.ok++;
    else if(x === 'wt') cnt.wt++;
    else if(x === 'bd') cnt.bd++;
  });
  setT('cOk', String(cnt.ok));
  setT('cWatch', String(cnt.wt));
  setT('cBad', String(cnt.bd));
  paintRing3(cnt.ok, cnt.wt, cnt.bd);

  /* 保养进度：周期按 10,000 km 推算 */
  var CYCLE = 10000;
  var svcEl = $('svcLeft');
  var svcFill = $('svcFill');
  if(isNaN(svc)){
    if(svcEl) svcEl.textContent = '距下次保养 --';
    if(svcFill) svcFill.style.width = '0%';
    setT('svcTip', '暂无里程数据');
  } else {
    if(svcEl) svcEl.textContent = '距下次保养 ' + comma(Math.round(Math.max(0, svc))) + ' km';
    var done = Math.max(0, Math.min(1, 1 - (svc / CYCLE)));
    if(svcFill) svcFill.style.width = (done * 100).toFixed(1) + '%';
    setT('svcTip', svc < 0 ? '已超期，尽快进店'
      : (svc < 500 ? '即将到期' : ('周期已过 ' + Math.round(done * 100) + '%')));
  }
  setT('svcOdo', isNaN(odo) ? '已行驶 --' : ('已行驶 ' + comma(Math.round(odo)) + ' km'));

  /* 明细 */
  var dEl;
  dEl = $('dWarn');
  if(dEl){
    var ws = [];
    if(tBad) ws.push('胎压异常 ' + tBad + ' 个');
    if(safe.trunkOpenStatus === '1') ws.push('后备箱未关');
    if(!isNaN(volt) && volt < 11.8) ws.push('电压偏低');
    if(!winShut) ws.push('车窗未关');
    if(!has){
      dEl.textContent = '--'; dEl.className = '';
    } else if(ws.length){
      dEl.textContent = ws.join(' · '); dEl.className = 'warn';
    } else {
      dEl.textContent = '无'; dEl.className = '';
    }
  }
  dEl = $('dCool');
  if(dEl) dEl.textContent = isNaN(cool) ? '--' : (Math.round(cool) + '℃');
  dEl = $('dFc');
  if(dEl) dEl.textContent = isNaN(fcm) ? '--' : (fcm.toFixed(1) + ' L/100km');
  dEl = $('dSpd');
  if(dEl) dEl.textContent = isNaN(spd) ? '--' : (Math.round(spd) + ' km/h');
  dEl = $('dTyreS');
  if(dEl) dEl.textContent = isNaN(avg) ? '暂无数据'
    : (tBad ? (tBad + ' 轮偏低') : (tWatch ? (tWatch + ' 轮略低') : '四轮正常'));
  ['dT0', 'dT1', 'dT2', 'dT3'].forEach(function(id, i){
    var e = $(id);
    if(e) e.textContent = isNaN(tVals[i]) ? '--' : tVals[i].toFixed(2);
  });
  dEl = $('dBrake');
  if(dEl) dEl.textContent = !has ? '--' : (brake ? '已启用' : '已释放');
  dEl = $('dSun');
  if(dEl) dEl.textContent = !has ? '--' : (isNaN(sunPos) ? '--' : (sunPos > 0 ? '已开' : '已关'));

  /* ---- 车身状态明细 ---- */
  var beh = add.drivingBehaviourStatus || {};
  var hv = function(o, k){ return !!(o && o[k] !== undefined && o[k] !== null && o[k] !== ''); };

  var doorK = ['doorOpenStatusDriver','doorOpenStatusPassenger','doorOpenStatusDriverRear','doorOpenStatusPassengerRear'];
  var doorN = ['左前','右前','左后','右后'];
  var dKnown = doorK.filter(function(k2){ return hv(safe, k2); }).length;
  var dOpen = [];
  doorK.forEach(function(k2, idx){ if(safe[k2] === '1') dOpen.push(doorN[idx]); });
  var doorTxt = '--';
  if(has){
    if(dOpen.length) doorTxt = dOpen.join('、') + ' 未关';
    else if(dKnown === 4) doorTxt = '四门已关';
  }

  var hood = safe.engineHoodOpenStatus;
  var hoodTxt = !has ? '--' : (hv(safe,'engineHoodOpenStatus') ? (hood === '1' ? '未关' : '已关') : '--');

  function beltOf(v){ if(v === 'true' || v === true) return 1; if(v === 'false' || v === false) return 0; return -1; }
  var b1 = beltOf(safe.seatBeltStatusDriver), b2 = beltOf(safe.seatBeltStatusPassenger);
  var beltTxt = '--';
  if(b1 === 0 || b2 === 0){
    var miss = [];
    if(b1 === 0) miss.push('主驾未系');
    if(b2 === 0) miss.push('副驾未系');
    beltTxt = miss.join(' · ');
  } else if(b1 === 1 && b2 === 1){
    beltTxt = '均系好';
  }

  var gearTxt = '--';
  if(has){
    var gHas = hv(beh,'transimissionGearPostion'), rHas = hv(beh,'engineSpeed');
    var rN = num(beh.engineSpeed);
    if(gHas && rHas) gearTxt = '挡位 ' + beh.transimissionGearPostion + ' · ' + Math.round(rN) + ' rpm';
    else if(gHas) gearTxt = '挡位 ' + beh.transimissionGearPostion;
    else if(rHas) gearTxt = Math.round(rN) + ' rpm';
  }

  var heat = [
    ['主驾', clim.drvHeatSts], ['副驾', clim.passHeatingSts],
    ['左后', clim.rlHeatingSts], ['右后', clim.rrHeatingSts]
  ];
  var heatKnown = heat.filter(function(x){ return hv(clim, ({
    '主驾':'drvHeatSts','副驾':'passHeatingSts','左后':'rlHeatingSts','右后':'rrHeatingSts'
  })[x[0]]); }).length;
  var heatOn = heat.filter(function(x){ var n = num(x[1]); return !isNaN(n) && n > 0; });
  var heatTxt = '--';
  if(has && heatKnown > 0){
    heatTxt = heatOn.length ? heatOn.map(function(x){ return x[0] + ' ' + x[1] + ' 档'; }).join(' · ') : (heatKnown === 4 ? '全关' : '--');
  }

  var airTxt = !has ? '--' : (hv(clim,'airCleanSts') ? (clim.airCleanSts === '1' ? '运行中' : '关闭') : '--');

  var twK = ['tyrePreWarningDriver','tyrePreWarningPassenger','tyrePreWarningDriverRear','tyrePreWarningPassengerRear'];
  var twKnown = twK.filter(function(k2){ return hv(maint, k2); }).length;
  var twN = twK.filter(function(k2){ return maint[k2] !== undefined && maint[k2] !== '0' && maint[k2] !== ''; }).length;
  var tyreWTxt = !has ? '--' : (twKnown === 0 ? '--' : (twN ? (twN + ' 处预警') : (twKnown === 4 ? '无预警' : '--')));

  var alarmTxt = !has ? '--' : (hv(safe,'vehicleAlarm') ? (safe.vehicleAlarm === '1' ? '已设防' : '未设防') : '--');

  var gd = $('gDoor');
  if(gd){ gd.textContent = doorTxt; gd.className = (doorTxt !== '--' && dOpen.length) ? 'warn' : ''; }
  var gh = $('gHood');
  if(gh){ gh.textContent = hoodTxt; gh.className = (hoodTxt === '未关') ? 'warn' : ''; }
  var gb = $('gBelt');
  if(gb){ gb.textContent = beltTxt; gb.className = (beltTxt !== '--' && beltTxt !== '均系好') ? 'warn' : ''; }
  var ggear = $('gGear'); if(ggear) ggear.textContent = gearTxt;
  var gheat = $('gHeat'); if(gheat) gheat.textContent = heatTxt;
  var gair = $('gAir'); if(gair) gair.textContent = airTxt;
  var gtw = $('gTyreW');
  if(gtw){ gtw.textContent = tyreWTxt; gtw.className = (tyreWTxt !== '--' && twN) ? 'warn' : ''; }
  var gal = $('gAlarm');
  if(gal){ gal.textContent = alarmTxt; gal.className = (alarmTxt === '未设防') ? 'warn' : ''; }

  /* ---- 明细卡：无值项折叠进「未上报」 ---- */
  (function(){
    var box = $('dl2'), miss = $('dl2m');
    if(!box) return;
    var names = [];
    [].forEach.call(box.querySelectorAll('.dl2c'), function(cl){
      if(cl.getAttribute('data-k') === '四轮胎压'){ cl.classList.remove('off'); return; }
      var b = cl.querySelector('b');
      var v = b ? (b.textContent || '').replace(/\s+/g, ' ').trim() : '';
      var none = (v === '--' || v === '');
      cl.classList.toggle('off', none);
      if(none) names.push(cl.getAttribute('data-k'));
    });
    if(miss){
      if(names.length){
        miss.style.display = 'block';
        miss.textContent = '未上报 ' + names.length + ' 项：' + names.join('、');
      } else {
        miss.style.display = 'none';
      }
    }
  })();

  /* 数据状态条 */
  var failed = !has || CFG.tokenState === 'bad';
  dotOf('cfDot', failed ? 'wt' : 'ok');
  setT('cfTxt', !has ? '云端未连接 · 点右侧重连'
    : ((CFG.tokenState === 'bad') ? '令牌失效 · 需重新登录' : ('云端已连接 · ' + (ago(v.updateTime) || '实时'))));
  var rf = $('cfRetry');
  if(rf) rf.classList.toggle('off', !failed);

  /* ---- 车控页 ---- */
  var inT = num(clim.interiorTemp), exT = num(clim.exteriorTemp);
  setT('tempV', isNaN(inT) ? '--' : (Math.round(inT) + '℃'));
  setT('tempSub', isNaN(exT) ? '外部 --' : ('外部 ' + Math.round(exT) + '℃'));

  /* ---- 首页：温度 / 电压 / 行驶 / 车窗 ---- */
  var ins = num(clim.interiorTemp), outs = num(clim.exteriorTemp);
  setT('hInT', isNaN(ins) ? '--' : String(Math.round(ins)));
  setT('hOutT', isNaN(outs) ? '车外 --' : ('车外 ' + Math.round(outs) + '℃'));


  setT('hOdoV', isNaN(odo) ? '--' : comma(Math.round(odo)));
  setT('hFcV', isNaN(fcm) ? '--' : fcm.toFixed(1));
  setT('hSpdV', isNaN(spd) ? '--' : (Math.round(spd) + ' km/h'));

  function winW(k){
    var x = clim[k];
    if(x === '2') return '已关';
    if(x) return '已开';
    return '--';
  }
  setT('wDR', has ? winW('winStatusDriver') : '--');
  setT('wPR', has ? winW('winStatusPassenger') : '--');
  setT('wDRR', has ? winW('winStatusDriverRear') : '--');
  setT('wPRR', has ? winW('winStatusPassengerRear') : '--');

  var sp2 = num(clim.sunroofPos);
  setT('hSun', has ? (isNaN(sp2) ? '--' : (sp2 > 0 ? '已开' : '已关')) : '--');
  setT('hTrunk', has ? (safe.trunkOpenStatus === '1' ? '已开' : '已关') : '--');

  /* ---- 我的页 ---- */
  var mDte = num(basic.distanceToEmpty), mFl = num(run.fuelLevel), mSvc = num(maint.distanceToService);
  setT('meSum', (isNaN(mDte) ? '续航 --' : ('续航 ' + Math.round(mDte) + ' km'))
    + ' · ' + (isNaN(mFl) ? '油量 --' : ('油量 ' + (mFl <= 50.5 ? mFl : mFl / 100 * 50).toFixed(1) + ' L'))
    + ' · ' + (isNaN(mSvc) ? '距保养 --' : ('距保养 ' + comma(Math.round(mSvc)) + ' km')));
  setT('meVeh', CFG.vin ? ('尾号 ' + String(CFG.vin).slice(-4)) : '--');
  setT('meMaintSub', isNaN(mSvc) ? '--' : (comma(Math.round(mSvc)) + ' km'));
  paintMe();
}


/* ---------- 桥回调 ---------- */
window.__gwResult = function(id, res){
  if(id === 'status'){
    BUSY = false;
    if(!res || !res.ok || !res.data){
      /* 新网关失败就直接重试一次新网关，不再退回旧接口 */
      if(res && res._ng && CFG && CFG.ngw === '1' && window.Android && Android.ngRefresh){
        try{ Android.ngRefresh(); return; }catch(eN){}
      }
      hideLoading();
      cmdState('云端已连接 · 待指令', 0, false);
      /* 把失败位置分开写清楚：无响应=网络层没连上；HTTP 4xx/5xx=网关拒绝 */
      var why = (!res || !res.http) ? '网络没连上'
              : ((res.http === 401 || res.http === 403) ? ('凭据被拒 HTTP ' + res.http)
              : ('HTTP ' + res.http));
      var ngSummary = '';
      try{
        if(res && res.ngHttp !== undefined){
          ngSummary = '（新网关 ' + res.ngHttp + (res.ngCode ? (' / code ' + res.ngCode) : '')
            + (res.ngVeh ? (' / 车辆 ' + String(res.ngVeh).slice(0, 36)) : '') + '）';
        }
      }catch(e5){}
      try{ if(res && res.ngDiag) CFG.ngDiag = res.ngDiag; }catch(e7){}
      toast('状态获取失败 · ' + why + ngSummary);
      try{ setT('cfTxt', '云端未连接 · ' + why + '，点右侧重连'); }catch(e0){}
      /* 新网关探针结果：有原始响应就摊在诊断行上，便于对照字段 */
      try{
        var ngHttp = (res && res.ngHttp !== undefined) ? res.ngHttp : 0;
        var ngCode = (res && res.ngCode) ? res.ngCode : '';
        var ngErr = (res && res.error) ? String(res.error) : ((CFG && CFG.ngRaw) ? String(CFG.ngRaw) : '');
        if(ngErr || (res && res.ngVeh)){
          var vraw2 = (res && res.ngVeh) ? maskSensitiveJson(String(res.ngVeh)) : '';
          var metaTxt = '';
          try{
            var mObj = (res && res.ngMeta) ? JSON.parse(res.ngMeta) : null;
            if(mObj){
              metaTxt = ' ｜参数 尾号' + (mObj.vin ? String(mObj.vin).slice(-4) : '空')
                + ' / ' + (mObj.seriesCode || '无车型') + ' / tsp ' + (mObj.tspPlatform || '?');
            }
          }catch(e6){}
          setT('cfTxt', '新网关 HTTP ' + ngHttp + (ngCode ? (' · code ' + ngCode) : '')
            + (ngErr ? (' · ' + ngErr.slice(0, 120)) : '')
            + metaTxt
            + (vraw2 ? (' ｜车辆 ' + vraw2.slice(0, 200)) : ''));
        }
      }catch(e4){}
      return;
    }
    var d = res.data;
    if(d.code !== '1000'){
      hideLoading();
      if(d.code === '1402'){ tokenBad(); toast('令牌已失效 · 到「我的」点红色提示重登'); }
      else if(d.code === 'NOT_LICENSED' || d.err === 'NOT_LICENSED' || d.code === 'VIN_MISMATCH' || d.code === 'EXPIRED' || d.err === 'VIN_MISMATCH' || d.err === 'EXPIRED'){ try{ licRefresh(); window.__licOpenDlg(d.code === 'VIN_MISMATCH' || d.err === 'VIN_MISMATCH' ? 'VIN_MISMATCH' : (d.code === 'EXPIRED' || d.err === 'EXPIRED' ? 'TICKET_EXPIRED' : 'NOT_LICENSED')); }catch(eLic2){} toast('该功能需要激活授权'); }
      else toast(d.message || '请求失败');
      return;
    }
    try{ render(d.data); }catch(e){ console.log('render err', e); }
    /* 新网关可能刚把 VIN / 车型补出来，回读一次让“我的”页跟着变 */
    try{
      var c2 = JSON.parse(Android.cfg());
      if(c2.vin) CFG.vin = c2.vin;
      if(c2.series) CFG.series = c2.series;
      if(c2.plate) CFG.plate = c2.plate;
      if(c2.ngKeys) CFG.ngKeys = c2.ngKeys;
      ['vehModel','vehModelCode','vehColor','vehColorCode','vehEngine'].forEach(function(k){
        if(c2[k]) CFG[k] = c2[k];
      });
      if(c2.authState) CFG.authState = c2.authState;
      if(c2.authExp !== undefined) CFG.authExp = c2.authExp;
      if(c2.authGraceDays !== undefined) CFG.authGraceDays = c2.authGraceDays;
      paintMe();
      try{ licRefresh(); }catch(eLic4){}
    }catch(e2){}
    try{
      localStorage.setItem('cacheStatus', JSON.stringify(d.data));
      localStorage.setItem('cacheAt', String(Date.now()));
    }catch(e){}
    try{ scheduleWidgetPush(); }catch(we){}
    CFG.tokenState = 'ok';
    try{ localStorage.setItem('lastOp', String(collectOp(d.data)).slice(0, 600)); }catch(e){}
    hideLoading();
    cmdIdle();
    try{ if(vis('setup') && CFG.tokenState === 'ok'){ closeSetup(); } }catch(e){}
    try{ if(window.__xrRefreshBleAcct) window.__xrRefreshBleAcct(false); }catch(eBleS){}
  } else if(id === 'trip'){
    /* 只有连不上（没有拿到任何 HTTP 响应）才算同步失败；
       没有新行程时云端常回 404 / 空数据，这属于正常“暂无” */
    if(!res || (res.ok !== true && !res.http)){
      try{ TripLog.diag({ http: 0, code: '', n: 0, err: '连不上云端' }); TripLog.fail(); }catch(e){}
      setT('tlSrc', '同步失败 · 连不上云端');
      toast('行车日志同步失败');
      return;
    }
    var td = res.data;
    if(typeof td === 'string'){ try{ td = JSON.parse(td); }catch(e){ td = {}; } }
    if(!td) td = {};
    try{
      TripLog.diag({ http: res.http || 0, code: (td.code === undefined ? '' : String(td.code)),
                     n: ((td.data && (((td.data.list || td.data.data) || []).length)) || 0),
                     err: (res.error ? String(res.error).slice(0, 40) : '') });
    }catch(e){}
    if(res.ok && td.code === '1000'){
      try{ TripLog.ingest(td.data || {}); }
      catch(e){ console.log('trip err', e); try{ TripLog.fail(); }catch(e1){} }
      var lst = ((td.data && (td.data.list || td.data.data)) || []);
      if(!lst.length) setT('tlSrc', '暂无新行程');
      return;
    }
    if(td.code === '1402'){
      try{ TripLog.fail(); }catch(e){}
      setT('tlSrc', '令牌失效');
      toast('令牌已失效 · 到「我的」重登');
      return;
    }
    if(res.http === 404 || res.http === 204 || res.http === 304
       || (td.code !== '1000' && !td.message)){
      try{ TripLog.fail(); }catch(e){}
      setT('tlSrc', '暂无新行程');
      return;
    }
    try{ TripLog.fail(); }catch(e){}
    setT('tlSrc', td.message || '暂无新行程');
  } else if(id === 'track'){
    try{ TripLog.onTrack(res); }catch(e){ console.log('track err', e); }
  } else if(id === 'ctrl'){
    /* 新网关车控结果：先 POST 下发，再轮询 queryProcessResult */
    var okc = !!(res && res.ok);
    var code3 = (res && res.code) ? String(res.code) : '';
    var m3 = (res && (res.desc || res.msg)) ? String(res.desc || res.msg) : '';
    try{ localStorage.setItem('lastRaw', JSON.stringify(res).slice(0, 600)); }catch(e){}
    if(okc){
      AC_PEND = null;
      markCmd(LAST_SID, true, code3 || '0', '');
      btnDone(true);
      var doneTxt = (res.status === 1) ? (m3 || '执行成功') : (m3 || '指令已下发 · 等待车端确认');
      cmdState(doneTxt, 100, false);
      toast(doneTxt, 'ok');
      if(PEND){
        ASSERT[PEND.kind] = { want: PEND.want, until: Date.now() + 26000 };
        confSet(PEND.kind, PEND.want, 26, PEND.label || '指令');
        PEND = null;
      }
      scheduleSync();
      if(AWAY) setTimeout(awayStep, 420);
    } else {
      markCmd(LAST_SID, false, code3, m3);
      if(PEND){ confClear(PEND.kind); PEND = null; }
      btnDone(false); cmdState(m3 || '指令被拒绝', 0, false);
      animRollback();
      if(AWAY){ awayEnd(false); }
      if(AC_PEND) acFail(m3 || '指令被拒绝');
      toast((m3 || '指令被拒绝')
        + (code3 ? ' · ' + code3 : '')
        + ((res && res.http) ? ' · HTTP ' + res.http : ''), 'bad');
    }
  } else if(id === 'cmd'){
    if(!res || !res.ok){
      if(PEND){ confClear(PEND.kind); PEND = null; }
      btnDone(false); cmdState('指令发送失败', 100, false);
      animRollback();
      toast('指令发送失败 · 网关无响应');
      if(AWAY){ awayEnd(false); }
      if(AC_PEND) acFail('指令发送失败');
      return;
    }
    var d2 = res.data;
    var m2 = String(d2.message || '');
    /* 目标已达成（车本来就熄火/已关）不算失败，只当成功处理 */
    var already = (LAST_SID === 'RES' && /已熄火|未启动|已关闭|无需/.test(m2));
    if(d2.code === '1000' || already){
      AC_PEND = null;
      markCmd(LAST_SID, true, '1000', '');
      try{ localStorage.setItem('lastRaw', JSON.stringify(res.data).slice(0, 600)); }catch(e){}
      btnDone(true);
      cmdState('指令已下发 · 等待车端确认', 100, false);
      toast(already ? '车端已是目标状态' : '指令已下发 · 等待车端确认', 'ok');
      if(PEND){
        ASSERT[PEND.kind] = { want: PEND.want, until: Date.now() + 26000 };
        confSet(PEND.kind, PEND.want, 26, PEND.label || '指令');
        PEND = null;
      }
      scheduleSync();
      if(AWAY) setTimeout(awayStep, 420);
    } else if(d2.code === '1402'){
      markCmd(LAST_SID, false, '1402', '访问令牌无效');
      try{ localStorage.setItem('lastRaw', JSON.stringify(res.data).slice(0, 600)); }catch(e){}
      if(PEND){ confClear(PEND.kind); PEND = null; }
      btnDone(false); cmdState('令牌已失效', 0, false); tokenBad();
      animRollback();
      if(AWAY){ awayEnd(false); }
      if(AC_PEND) acFail('令牌已失效，车端未收到');
      toast('令牌已失效 · 到「我的」点红色提示重登');
    } else {
      markCmd(LAST_SID, false, d2.code, m2);
      try{ localStorage.setItem('lastRaw', JSON.stringify(res.data).slice(0, 600)); }catch(e){}
      if(PEND){ confClear(PEND.kind); PEND = null; }
      btnDone(false); cmdState(m2 || '指令被拒绝', 0, false);
      animRollback();
      if(AWAY){ awayEnd(false); }
      if(AC_PEND) acFail(m2 || '指令被拒绝');
      toast((m2 || '指令被拒绝') + (d2.code ? ' · ' + d2.code : '')
        + ((LAST_SID === 'RES' && !m2) ? ' · 确认车辆在 P 挡' : ''), 'bad');
      refresh();
    }
  }
};

function collectOp(o){
  var out = [];
  (function dig(v, d){
    if(!v || typeof v !== 'object' || d > 7) return;
    Object.keys(v).forEach(function(k){
      var x = v[k];
      if(x && typeof x === 'object'){ dig(x, d + 1); return; }
      if(/operation|result|success|fail/i.test(k) && x !== '' && x !== null && x !== undefined) out.push(k + '=' + x);
    });
  })(o, 0);
  return out.join(' · ') || '（状态里没有操作结果字段）';
}
function scheduleSync(){
  [900, 2200, 4200, 7000, 11000, 16000, 22000].forEach(function(d){
    setTimeout(function(){ if(!BUSY) refresh(); }, d);
  });
}

/* ---------- 令牌失效 ---------- */
function tokenBad(){
  CFG.tokenState = 'bad';
  var cpT = $('connPillT'), cpB = $('connPill');
  var hcT = $('heroConnT'), hcB = $('heroConn');
  if(cpT) cpT.textContent = '凭据失效';
  if(hcT) hcT.textContent = '凭据失效';
  if(cpB){ cpB.classList.remove('on'); cpB.classList.add('bad'); }
  if(hcB){ hcB.classList.remove('on'); hcB.classList.add('bad'); }
  showTokBar();
}

function showTokBar(){
  var b = $('tokbar');
  if(!b){
    b = document.createElement('div');
    b.id = 'tokbar';
    b.style.cssText = 'position:fixed;right:2.2rem;top:calc(var(--top,2.6rem) + 1.9rem);z-index:66;'
      + 'text-align:center;padding:.8rem 1.3rem;line-height:1.2;'
      + 'border-radius:99rem;font-size:1.16rem;letter-spacing:.02em;'
      + 'color:#E0737A;background:rgba(255,255,255,.06);border:none;box-shadow:none;';
    b.textContent = '令牌已失效 · 点此重登';
    b.onclick = function(){ b.style.display = 'none'; openSetup(); };
    document.body.appendChild(b);
  }
  b.style.display = 'block';
}

/* ---------- 登录层 ---------- */
function openSetup(){
  var s = $('setup');
  if(!s) return;
  s.style.display = 'flex';
  hideLoading();
}
function closeSetup(){
  var s = $('setup');
  if(s) s.style.display = 'none';
  hideLoading();
  try{
    if(CFG && CFG.token && CFG.tokenState !== 'bad' && window.XR_GUEST !== true && window.__xrRefreshBleAcct){
      window.__xrRefreshBleAcct(false);
    }
  }catch(eCs){}
}
function hideLoading(){
  var el = $('loading');
  if(!el) return;
  el.style.opacity = '0';
  setTimeout(function(){ el.style.display = 'none'; }, 380);
}

(function(){
  /* 密码框固定遮挡：不再提供“显示”切换 */
  var fc = $('fCode');
  if(fc) fc.type = 'password';
  var lb = $('loginBtn');
  var sb = $('sendBtn');
  var fs = $('fSms');
  var MODE = 'pwd';

  /* 登录方式：仅保留密码登录（对齐原版安卓：吉利验证码登录有 login_device_check 限制） */
  function setMode(m){
    MODE = 'pwd';
    var lm = $('lMode');
    if(lm) lm.style.display = 'none';
    var rs = $('rowSms'), rp = $('rowPwd');
    if(rs) rs.style.display = 'none';
    if(rp) rp.style.display = '';
    setMsg('', false);
    if(lb){ lb.disabled = false; lb.textContent = '登录并连接'; }
    if(sb){ clearInterval(CD_TIMER); sb.disabled = false; sb.textContent = '获取验证码'; }
  }
  try{ setMode('pwd'); }catch(e0){}
  try{
    var fp0 = $('fPhone');
    if(fp0 && !fp0.value){
      var savedPhone = '';
      try{ savedPhone = localStorage.getItem('phone') || ''; }catch(e1){}
      fp0.value = savedPhone;
    }
  }catch(e2){}

  /* 获取验证码：走原生极验 → /message/sendSmsCode */
  if(sb) sb.onclick = function(){
    var p = $('fPhone').value.trim();
    if(!/^1\d{10}$/.test(p)){ toast('请输入 11 位手机号'); return; }
    try{ localStorage.setItem('phone', p); }catch(eSave1){}
    if(sb.disabled) return;
    sb.disabled = true; sb.textContent = '发送中…';
    setMsg('', false);
    toast('先完成一次人机验证');
    try{ Android.smsSend(p); }
    catch(e){
      sb.disabled = false; sb.textContent = '获取验证码';
      toast('发送失败');
      return;
    }
    setTimeout(function(){
      if(sb && sb.disabled && /发送中/.test(sb.textContent || '')){
        sb.disabled = false; sb.textContent = '重新获取';
      }
    }, 12000);
  };

  if(lb) lb.onclick = function(){
    var p = $('fPhone').value.trim();
    if(!/^1\d{10}$/.test(p)){ toast('请输入 11 位手机号'); return; }
    try{ localStorage.setItem('phone', p); }catch(eSave2){}
    if(lb.disabled) return;
    if(MODE === 'sms'){
      var code = ($('fSms') && $('fSms').value) ? $('fSms').value.trim() : '';
      if(!/^\d{4,6}$/.test(code)){ toast('请输入短信验证码'); return; }
      lb.disabled = true; lb.textContent = '验证中…';
      try{ Android.smsLogin(p, code); }
      catch(e){ lb.disabled = false; lb.textContent = '登录并连接'; toast('登录调用失败'); }
      return;
    }
    var c = $('fCode').value.trim();
    if(c.length < 6){ toast('请输入吉利账号密码（至少 6 位）'); return; }
    lb.disabled = true; lb.textContent = '验证中…';
    toast('先完成一次人机验证');
    try{ Android.pwLogin(p, c); }
    catch(e){ lb.disabled = false; lb.textContent = '登录并连接'; toast('登录调用失败'); }
  };

  /* DEBUG: 自动发码已移除，避免每次进登录页都触发真实短信 */

  /* 手机号显隐：输入框内眼睛图标（睁眼=可见，闭眼=已遮挡）。
     隐私优先：隐藏态直接把 input 切成 password —— 连键入的那一下都不会闪出明文；
     -webkit-text-security 作为双保险；切换后若原本正在输入，重新聚焦并回填光标，键盘不会掉 */
  var eye = $('eyePhone'), fp = $('fPhone');
  if(eye && fp){
    var HKEY = 'xr_phone_hide', on = false;
    try{ on = localStorage.getItem(HKEY) === '1'; }catch(e0){}
    var hasSec = ('webkitTextSecurity' in document.documentElement.style);
    var paintEye = function(){
      var focused = (document.activeElement === fp), sel = null;
      try{ sel = fp.selectionStart; }catch(ea){}
      fp.type = on ? 'password' : 'tel';
      try{ fp.setAttribute('inputmode', 'numeric'); }catch(eb){}
      try{
        fp.setAttribute('autocomplete', 'off');
        fp.setAttribute('autocorrect', 'off');
        fp.setAttribute('autocapitalize', 'off');
        fp.setAttribute('spellcheck', 'false');
      }catch(ec){}
      if(hasSec){ try{ fp.style.webkitTextSecurity = on ? 'disc' : 'none'; }catch(ed){} }
      var so = $('eyeOpen'), sc = $('eyeClose');
      if(so) so.style.display = on ? 'none' : 'block';
      if(sc) sc.style.display = on ? 'block' : 'none';
      eye.className = 'eye' + (on ? ' off' : '');
      eye.setAttribute('aria-label', on ? '显示手机号' : '隐藏手机号');
      if(focused){
        try{ fp.focus(); }catch(ee){}
        if(sel !== null && sel !== undefined){ try{ fp.setSelectionRange(sel, sel); }catch(ef){} }
      }
    };
    eye.onclick = function(e){
      if(e){ e.preventDefault(); e.stopPropagation(); }
      on = !on;
      try{ localStorage.setItem(HKEY, on ? '1' : '0'); }catch(eg){}
      paintEye();
    };
    paintEye();
  }
})();

/* 车身扫光：rAF 驱动 */
(function(){
  var sw = document.querySelector('#setup .sweep i');
  if(!sw) return;
  var DUR = 5400, t0 = 0;
  var loop = function(ts){
    if(!t0) t0 = ts;
    var p = ((ts - t0) % DUR) / DUR;
    var x = 44, o = 0;
    if(p < .06){ x = -24; o = 0; }
    else if(p < .48){
      var k = (p - .06) / .42;
      x = -24 + 68 * k;
      o = k < .18 ? (k / .18) : (k > .82 ? (1 - k) / .18 : 1);
    }
    sw.style.transform = 'translateX(' + x.toFixed(2) + 'rem) skewX(-14deg)';
    sw.style.opacity = o.toFixed(3);
    requestAnimationFrame(loop);
  };
  requestAnimationFrame(loop);
})();

var CD_TIMER = null;
function setMsg(s, bad){
  var m = $('loginMsg');
  if(!m) return;
  m.textContent = s || '';
  m.style.color = bad ? '#E07361' : '#9BA1AA';
}

window.__plateSaved = function(v){
  CFG.plate = v || '';
  try{ paintMe(); }catch(e){}
  try{ paintCtrl(); }catch(e){}
  toast(v ? ('车牌已设为 ' + maskPlate(v)) : '已清除车牌', 'ok');
};

window.__bindCar = function(o){
  if(!o || !o.vin) return;
  CFG.vin = o.vin;
  if(o.series) CFG.series = o.series;
  if(o.plate) CFG.plate = o.plate;
  if(o.name) CFG.name = o.name;
  var se = $('meSeries');
  if(se) se.textContent = carTitle();
  toast('已绑定 ' + (CFG.plate ? maskPlate(CFG.plate) : maskVin(CFG.vin)));
  try{ if(window.__xrRefreshBleAcct) window.__xrRefreshBleAcct(false); }catch(eBleB){}
};

window.__loginResult = function(type, msg){
  var b = $('sendBtn');
  if(type === 'captcha'){
    var lbc = $('loginBtn'); if(lbc){ lbc.disabled = false; lbc.textContent = '登录并连接'; }
    setMsg(msg || '验证未通过', true);
    toast(msg || '验证未通过');
  } else if(type === 'sms'){
    if(msg === '已发送'){
      var left = 60;
      if(b){ b.disabled = true; b.textContent = left + 's'; }
      clearInterval(CD_TIMER);
      CD_TIMER = setInterval(function(){
        left--;
        if(b) b.textContent = left + 's';
        if(left <= 0){ clearInterval(CD_TIMER); if(b){ b.disabled = false; b.textContent = '重新获取'; } }
      }, 1000);
      setMsg('验证码已发出，请查收短信', false);
      toast('验证码已发送');
    } else {
      if(b){ b.disabled = false; b.textContent = '重新获取'; }
      setMsg(msg || '发送失败', true);
      toast(msg || '发送失败');
    }
  } else if(type === 'ok'){
    var lbk = $('loginBtn'); if(lbk){ lbk.disabled = false; lbk.textContent = '登录并连接'; }
    try{ localStorage.removeItem('xr_guest'); }catch(e){}
    window.XR_GUEST = false;
    try{ CFG = JSON.parse(Android.cfg()); }catch(e){}
    try{ licBindDlg(); licRefresh(); }catch(eLicLg){}
    try{
      var fp = $('fPhone');
      if(fp && fp.value && fp.value.replace(/\D/g, '').length >= 11){
        localStorage.setItem('phone', fp.value.trim());
      }
    }catch(e){}
    try{ var tb = $('tokbar'); if(tb) tb.style.display = 'none'; }catch(eTb){}
    closeSetup();
    toast('登录成功 · 新网关' + (CFG.ngLog === '换取成功' ? '已接入' : (CFG.ngLog ? '：' + String(CFG.ngLog).slice(0, 50) : '未接入')));
    var se = $('meSeries');
    if(se) se.textContent = carTitle();
    try{ if(window.__xrRefreshBleAcct) window.__xrRefreshBleAcct(true); }catch(eBleL){}
    refresh();
  } else if(type === 'err'){
    var lbf = $('loginBtn'); if(lbf){ lbf.disabled = false; lbf.textContent = '登录并连接'; }
    if(b){ b.disabled = false; b.textContent = '重新获取'; }
    setMsg(msg || '登录失败', true);
    toast(msg || '登录失败');
  }
};

/* ---------- 返回键 ---------- */
window.__onBack = function(){
  function vis(id){
    var e = $(id);
    if(!e) return false;
    try{
      var cs = window.getComputedStyle(e);
      if(!cs || cs.display === 'none' || cs.visibility === 'hidden') return false;
    }catch(e1){}
    return e.offsetWidth > 0;
  }

  /* 弹层从最上层开始逐层关（一律按 class 状态判断，不依赖元素尺寸） */
  function hasC(id, c){ var e = $(id); return !!(e && e.classList.contains(c)); }
  function hasEl(id){ return !!$(id); }
  if(hasC('tripDetail', 'on')){ try{ TripLog.closeDetail(); }catch(e0){} return true; }
  if(hasC('tripSheet', 'on')){ try{ TripLog.closeSheet(); }catch(e0){} return true; }
  if(hasC('infoSheet', 'on')){ infoClose(); return true; }
  if(hasC('notifyPop', 'on')){ $('notifyPop').classList.remove('on'); return true; }
  if(hasC('mapPop', 'on')){ $('mapPop').classList.remove('on'); return true; }
  if(hasEl('btSheet') && !hasC('btSheet', 'off')){ $('btSheet').classList.add('off'); return true; }
  if(hasEl('sheet') && !hasC('sheet', 'off')){ try{ closeSheet(); }catch(e2){} return true; }
  if(vis('setup')){
    /* 登录页按返回不再进 App：原来会落到游客模式直接进首页，现在只吞掉这次返回，
       既不进入、也不替用户退出（要退出得点「游客模式」或自己按主页键） */
    return true;
  }

  /* 页面：退回上一页（没历史就回首页） */
  var ns = navState();
  var cur = ns.cur;
  if(!cur || !/(^|\s)on(\s|$)/.test(($(cur) || {}).className || '')){
    var on = document.querySelector('.page.on');
    cur = on ? on.id : 'pHome';
  }
  if(cur !== 'pHome'){
    var prev = '';
    while(ns.stack.length){
      var q = ns.stack.pop();
      if(q && q !== cur){ prev = q; break; }
    }
    ns.quiet = true;
    try{ showPage(prev || 'pHome'); }catch(e2){}
    ns.quiet = false;
    if((prev || 'pHome') === 'pHome'){
      try{ window.scrollTo(0, 0); }catch(e3){}
    }
    return true;
  }
  return false;
};


/* ---------- 启动 ---------- */
function init(){
  var dpr = window.devicePixelRatio || 2.5;
  try{ document.documentElement.style.setProperty('--top', Math.round(Android.top()/dpr) + 'px'); }catch(e){}
  try{ document.documentElement.style.setProperty('--bot', '0px'); }catch(e){}
  try{ CFG = JSON.parse(Android.cfg()); }catch(e){ CFG = {}; }
  CFG.token = (CFG.token || '').trim();
  try{ licBindDlg(); licRefresh(); }catch(eLicInit){}
  try{ setTimeout(function(){ try{ licRefresh(); }catch(eLicInit2){} }, 3500); }catch(eLicInit3){}
  var se = $('meSeries');
  if(se) se.textContent = carTitle();

  loadPrefs(); bindPrefs(); bindMe();
  /* 我的页顶部卡片：未登录/游客态点一下就回登录页 */
  var mecEl = document.querySelector('#pMe .mec');
  if(mecEl) mecEl.onclick = function(ev){
    if(window.XR_GUEST === true || !CFG.token){
      window.XR_GUEST = false;
      var s0 = $('setup'); if(s0) s0.classList.remove('nocard');
      openSetup();
      return;
    }
    if(window.meCardToggle) window.meCardToggle(ev);
  };
  var mc = $('mpClose'); if(mc) mc.onclick = closeMap;
  var mp = $('mapPop'); if(mp) mp.onclick = function(e){ if(e.target && e.target.id === 'mapPop') closeMap(); };
  var mg = $('mpGo');
  if(mg) mg.onclick = function(e){ if(e.stopPropagation) e.stopPropagation(); routeToCar(); };
  var lc = $('locCard');
  if(lc) lc.onclick = function(){ openMap(); };
  paintCtrl();
  paintRing3(10, 0, 0);
  recall();
  if(!CFG.token) cmdState('未登录 · 到「我的」页重新登录', 0, false);

  if(CFG.demo === '1'){
    render({ vehicleStatus: {
      basicVehicleStatus: { distanceToEmpty:'420', engineStatus:'engine_off' },
      additionalVehicleStatus: {
        maintenanceStatus: { tyreStatusDriver:'247', tyreStatusPassenger:'246',
          tyreStatusDriverRear:'249', tyreStatusPassengerRear:'251',
          odometer:'12800', distanceToService:'7200',
          mainBatteryStatus:{ voltage:'12.7' } },
        runningStatus: { fuelLevel:'36.0', aveFuelConsumption:'6.8' },
        climateStatus: { interiorTemp:'22.0' },
        drivingSafetyStatus: { doorLockStatusDriver:'1' }
      } } });
    hideLoading(); return;
  }
  render(null);
  window.LAUNCH_HAS_TOKEN = !!CFG.token;
  var stEl = $('setup');
  if(stEl){ stEl.classList.remove('nocard'); }
  var GUEST = false;
  /* 游客态只活在本次进程里：重开 App 一律回登录页 */
  try{ localStorage.removeItem('xr_guest'); }catch(e){}
  if(window.XR_GUEST === true) GUEST = true;
  if(window.LAUNCH_HAS_TOKEN){
    /* 已保存令牌：跳过登录页，直接进首页 */
    closeSetup();
    try{
      var cached = JSON.parse(localStorage.getItem('cacheStatus') || 'null');
      if(cached) render(cached);
    }catch(e){}
    window.XR_GUEST = false;
    setTimeout(refresh, 60);
    return;
  }
  if(GUEST){
    /* 游客模式：不请求云端 */
    closeSetup();
    window.XR_GUEST = true;
    prepareGuest();
    return;
  }
  window.XR_GUEST = false;
  openSetup();
  return;
}

/* 游客态：本地空态展示 */
function prepareGuest(){
  try{ if($('locMap')) $('locMap').classList.add('empty'); var lg=document.querySelector('.loc-line'); if(lg) lg.classList.add('guest'); }catch(e){}
  setT('locV', '未连接车辆');
  setT('locT', '登录后查看定位');
  cmdState('游客模式 · 未连接车辆', 0, false);
  var se = $('meSeries'); if(se) se.textContent = '游客模式';
  var nm = $('meName'); if(nm) nm.textContent = '访客';
  var ph = $('mePhone'); if(ph) ph.textContent = '未登录';
  var ms = $('meState'); if(ms) ms.textContent = '未登录 · 点击登录';
  var av = $('meAv'); if(av) av.textContent = '访';
  try{ fitLocCard(); }catch(e){}
}

/* 软键盘：登录卡片整体上移，避开键盘
   以输入框焦点为准（键盘必然随焦点出现/消失），测量值只用来抬高下限 */
var __KBN = 0, __KBV = 0, __KBF = false, __KBON = null, __KBSeen = false, __KBLastIn = 0;
function __kbPaint(){
  var vh = window.innerHeight || 800;
  var vis;
  if(__KBF){
    /* 焦点一进入就立刻上移，不等系统回报；
       但只要系统已经确认过「键盘打开」，后续回报 false（被手势收起）就落回 */
    vis = !(__KBSeen && __KBON === false);
  } else {
    vis = false;
  }
  var h = 0;
  if(vis){
    /* 可见时抬 30% 视高：卡片刚好落在键盘上沿附近，不抬到屏幕正中 */
    h = Math.max(Math.round(vh * 0.30), __KBN, __KBV);
  }
  try{ document.documentElement.style.setProperty('--kb', h + 'px'); }catch(e){}
  try{ document.documentElement.classList.toggle('kb-open', h > 0); }catch(e){}
}
window.__kbInset = function(px, on){
  /* 原生两条通道都会回调：insets 通道带真实像素高度，全局布局通道只带 0+开关；
     像素为 0 时不要覆盖已经量到的键盘高度 */
  if(px && px > 0) __KBN = Math.round(px / (window.devicePixelRatio || 2.5));
  else if(on === false) __KBN = 0;
  if(on === true || on === false){
    __KBON = on;
    if(on === true) __KBSeen = true;
  }
  __kbPaint();
};
(function(){
  document.addEventListener('focusin', function(e){
    var t = e.target;
    if(!t) return;
    if(t.tagName !== 'INPUT' && t.tagName !== 'TEXTAREA') return;
    __KBF = true; __KBSeen = false; __KBON = null; __KBN = 0; __KBV = 0;
    __KBLastIn = Date.now();
    __kbPaint();
  }, true);
  document.addEventListener('focusout', function(e){
    var t = e.target;
    if(!t) return;
    if(t.tagName !== 'INPUT' && t.tagName !== 'TEXTAREA') return;
    setTimeout(function(){
      /* 刚刚切到另一个输入框：视为键盘还在，别落回 */
      if(Date.now() - __KBLastIn < 320) return;
      __KBF = false; __KBON = null; __KBSeen = false; __KBN = 0; __KBV = 0;
      __kbPaint();
    }, 160);
  }, true);
  var vv = window.visualViewport;
  if(vv && vv.addEventListener){
    var calc = function(){
      var occl = (window.innerHeight - vv.height - (vv.offsetTop || 0));
      __KBV = occl > 40 ? Math.round(occl) : 0;
      __kbPaint();
    };
    vv.addEventListener('resize', calc);
    vv.addEventListener('scroll', calc);
  }
})();

function boot(){ setTimeout(init, 30); }
window.onload = boot;
if(document.readyState === 'complete'){ boot(); }

/* ---------- 首页车模：循环自播（无拖拽）+ 声音开关 ---------- */
(function(){
  var v = document.getElementById('spinVid');
  if(!v) return;
  var btn = document.getElementById('sndBtn');
  var KEY = 'xr_home_snd';
  /* 默认静音：冷启动就响不合规也不礼貌，按钮开一次后记住选择 */
  var on = false;
  try{ on = localStorage.getItem(KEY) === '1'; }catch(e){}
  v.loop = true;
  try{ v.setAttribute('loop',''); }catch(e){}
  function homeOn(){
    var p = document.getElementById('pHome');
    return !!(p && p.classList.contains('on'));
  }
  function applySnd(){
    var audible = on && homeOn();
    try{
      v.muted = !audible;
      if(audible){ try{ v.volume = 0.85; }catch(e){} }
    }catch(e){}
    if(btn){
      btn.classList.toggle('off', !on);
      btn.setAttribute('aria-label', on ? '车模声音已开' : '车模声音已关');
    }
  }
  function kick(){
    applySnd();
    try{
      var p = v.play();
      if(p && p.catch){ p.catch(function(){}); }
    }catch(e){}
  }
  function reveal(){ v.classList.add('rdy'); v.style.setProperty('opacity','1','important'); }
  v.addEventListener('loadeddata', reveal, false);
  v.addEventListener('canplay', reveal, false);
  if(v.readyState >= 2) setTimeout(reveal, 0);
  setTimeout(reveal, 1200);
  v.addEventListener('loadeddata', kick, false);
  v.addEventListener('canplay', kick, false);
  v.addEventListener('stalled', kick, false);
  v.addEventListener('ended', function(){ try{ v.currentTime = 0; }catch(e){} kick(); }, false);
  document.addEventListener('visibilitychange', function(){
    if(document.hidden){ try{ v.pause(); }catch(e){} }
    else { kick(); }
  }, false);
  if(btn){
    btn.onclick = function(ev){
      if(ev && ev.stopPropagation) ev.stopPropagation();
      on = !on;
      try{ localStorage.setItem(KEY, on ? '1' : '0'); }catch(e){}
      kick();
    };
  }
  /* 离开首页自动静音，回到首页恢复；不打断视频本身 */
  var ph = document.getElementById('pHome');
  if(ph && window.MutationObserver){
    new MutationObserver(function(){ applySnd(); }).observe(ph, {attributes:true, attributeFilter:['class']});
  }
  applySnd();
  kick();
  setTimeout(kick, 500);
  setTimeout(kick, 1800);
})();

/* ---------- login page video sync ---------- */
(function(){
  var box = document.getElementById('setup');
  var stage = document.getElementById('loginStage');
  if(!box || !stage) return;
  var v = null, pending = false, done = false, fallback = null;
  function enter(){
    if(done || !window.LAUNCH_HAS_TOKEN) return;
    done = true;
    if(fallback){ clearTimeout(fallback); fallback = null; }
    closeSetup();
  }
  function ensure(){
    if(v && stage.contains(v)) return v;
    v = document.createElement('video');
    v.id = 'loginVid';
    v.src = 'login.mp4';
    v.loop = false;
    v.poster = 'login_poster.jpg';
    v.setAttribute('poster', 'login_poster.jpg');
    v.setAttribute('playsinline', '');
    v.setAttribute('webkit-playsinline', '');
    v.style.cssText = 'width:100%;height:100%;object-fit:cover;object-position:50% 20%;display:block;position:absolute;left:0;top:0;';
    stage.innerHTML = '';
    var p = document.createElement('img');
    p.className = 'lposter';
    p.src = 'login_poster.jpg';
    var kill = function(){
      setTimeout(function(){ if(p && p.parentNode){ p.parentNode.removeChild(p); } }, 180);
    };
    v.addEventListener('playing', kill, false);
    v.addEventListener('timeupdate', function(){ if(v && v.currentTime > 0.12) kill(); }, false);
    stage.appendChild(v);
    stage.appendChild(p);
    return v;
  }
  function visible(){ return window.getComputedStyle(box).display !== 'none'; }
  function sync(){
    if(!visible()){
      if(v){ try{ v.pause(); }catch(e){} stage.innerHTML = ''; v = null; }
      pending = false;
      return;
    }
    if(!v && !pending){
      pending = true;
      setTimeout(function(){
        pending = false;
        if(!visible() || v) return;
        var el = ensure();
        try{ el.play(); }catch(e){}
      }, 320);
    } else if(v && v.paused && !done){
      try{ v.play(); }catch(e){}
    }
  }
  try{ new MutationObserver(sync).observe(box, {attributes:true, attributeFilter:['style','class']}); }catch(e){}
  sync();
})();

/* ---------- 游客模式 + 登录页软键盘处理 ---------- */
(function(){
  var box = document.getElementById('setup');
  var g = document.getElementById('guestBtn');
  if(g) g.addEventListener('click', function(){
    window.XR_GUEST = true;
    window.LAUNCH_HAS_TOKEN = false;
    closeSetup();
    try{ prepareGuest(); }catch(e){}
    toast('游客模式 · 未连接车辆');
  });
  if(!box) return;
})();

window.addEventListener('resize', function(){ setTimeout(fitLocCard, 120); });
window.addEventListener('load', function(){ setTimeout(fitLocCard, 200); });


/* ---------- 消息通知设置 ---------- */
(function(){
  var box = document.getElementById('notifyPop');
  if(!box) return;
  function get(k, def){
    try{ var v = localStorage.getItem('notify_' + k); return v === null ? def : (v === '1'); }
    catch(e){ return def; }
  }
  function put(k, v){ try{ localStorage.setItem('notify_' + k, v ? '1' : '0'); }catch(e){} }
  function paint(){
    var c = document.getElementById('nvCtrlV'), s = document.getElementById('nvStatV');
    if(c) c.className = 'switch' + (get('ctrl', true) ? ' on' : '');
    if(s) s.className = 'switch' + (get('stat', true) ? ' on' : '');
  }
  paint();
  var open = document.getElementById('meNotify');
  if(open) open.onclick = function(){ paint(); box.classList.add('on'); };
  var b1 = document.getElementById('nvCtrl');
  if(b1) b1.onclick = function(){ put('ctrl', !get('ctrl', true)); paint(); };
  var b2 = document.getElementById('nvStat');
  if(b2) b2.onclick = function(){ put('stat', !get('stat', true)); paint(); };
  var ok = document.getElementById('npOk');
  if(ok) ok.onclick = function(){
    box.classList.remove('on');
    toast('消息通知设置已保存');
  };
  box.onclick = function(e){ if(e.target === box) box.classList.remove('on'); };
})();

/* ---------- 蓝牙钥匙 ---------- */
(function(){
  var BT = { mac:'', name:'', timer:null };
  function g(k){ try{ return localStorage.getItem(k) || ''; }catch(e){ return ''; } }
  function p(k, v){ try{ localStorage.setItem(k, v); }catch(e){} }
  function esc(s){
    return String(s == null ? '' : s).replace(/&/g, '&amp;').replace(/</g, '&lt;')
      .replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  }
  function sig(r){
    if(!(r > -120)) return 0;
    if(r >= -50) return 4;
    if(r >= -62) return 3;
    if(r >= -74) return 2;
    if(r >= -86) return 1;
    return 0;
  }
  function api(){ return (typeof Android !== 'undefined' && Android) ? Android : null; }
  function st(){
    var a = api();
    if(!a || !a.btState) return 'none';
    try{ return a.btState() || 'none'; }catch(e){ return 'none'; }
  }
  function scanning(){
    var a = api();
    if(!a || !a.btScanning) return false;
    try{ return a.btScanning() === '1'; }catch(e){ return false; }
  }
  function sync(){
    BT.mac = g('carBtMac');
    BT.name = g('carBtName');
    var s = document.getElementById('meBtSub');
    if(s) s.textContent = BT.mac ? ('已绑定 · ' + (BT.name || '车机')) : '未启用';
  }
  function paintState(){
    var el = document.getElementById('btSt');
    if(!el) return;
    var s = st();
    if(s === 'on') el.textContent = scanning() ? '蓝牙已开启 · 正在扫描附近设备…' : '蓝牙已开启 · 点下面开始扫描';
    else if(s === 'off') el.textContent = '系统蓝牙未开启，请先在手机设置里打开蓝牙';
    else if(s === 'perm') el.textContent = '需要位置权限才能扫描蓝牙，点下面按提示允许';
    else el.textContent = '这台设备没有可用蓝牙';
  }
  var SIG_ON = 'var(--teal)', SIG_OFF = 'rgba(255,255,255,.2)';
  function sigColors(){
    var lt = false; try{ lt = document.body.classList.contains('light'); }catch(e){}
    SIG_ON = lt ? '#12895B' : 'var(--teal)';
    SIG_OFF = lt ? 'rgba(22,24,30,.18)' : 'rgba(255,255,255,.2)';
  }
  function btMine(d){
    var dm = String(d.m || '').toUpperCase();
    if(BT.mac && dm && dm === String(BT.mac).toUpperCase()) return true;
    if(BT.name && String(d.n || '') === BT.name) return true;
    return false;
  }
  function btStat(r, mine){
    var n = Number(r);
    if(!(n > -120)) return mine ? '未在附近' : '信号未知';
    var w = n >= -50 ? '就在车边' : n >= -62 ? '信号很强' : n >= -74 ? '信号较好'
          : n >= -86 ? '信号较弱' : '信号很弱';
    /* 这里表达的是「本轮扫到了」而不是「系统蓝牙已连上」，避免和首页卡片的连接状态互相打架 */
    return (mine ? '在附近 · ' : '') + w + ' · ' + n + ' dBm';
  }
  function render(){
    var box = document.getElementById('btList');
    if(!box) return;
    sigColors();
    var a = api(), arr = [];
    if(a && a.btList){ try{ arr = JSON.parse(a.btList() || '[]'); }catch(e){ arr = []; } }
    /* 我的车永远排第一：扫到了就用真实信号，没扫到就占位显示未在附近 */
    var mineRow = null, rest = [], i = 0;
    if(BT.mac || BT.name){
      for(i = 0; i < arr.length; i++){
        if(mineRow === null && btMine(arr[i])) mineRow = arr[i];
        else rest.push(arr[i]);
      }
      if(mineRow === null) mineRow = {m: BT.mac || '', n: BT.name || '我的车', r: -127, s: 'off'};
      rest.unshift(mineRow);
      arr = rest;
    }
    if(!arr.length){
      box.innerHTML = '<div class="bt-empty">' + (scanning() ? '正在扫描附近设备…' : '还没有设备，点上面的按钮开始') + '</div>';
      paintState();
      return;
    }
    var h = '';
    for(i = 0; i < arr.length; i++){
      var d = arr[i], mine = (mineRow !== null && d === mineRow), lv = sig(d.r);
      h += '<div class="bt-row' + (mine ? ' mine' : '') + '" data-mac="' + esc(d.m) + '" data-name="' + esc(d.n || '') + '">'
        + '<div class="bt-sig">'
        + (lv >= 1 ? '<i style="background:' + SIG_ON + '"></i>' : '<i style="background:' + SIG_OFF + '"></i>')
        + (lv >= 2 ? '<i style="background:' + SIG_ON + '"></i>' : '<i style="background:' + SIG_OFF + '"></i>')
        + (lv >= 3 ? '<i style="background:' + SIG_ON + '"></i>' : '<i style="background:' + SIG_OFF + '"></i>')
        + (lv >= 4 ? '<i style="background:' + SIG_ON + '"></i>' : '<i style="background:' + SIG_OFF + '"></i>')
        + '</div>'
        + '<div class="bt-info"><div class="bt-nm">' + (d.n ? esc(d.n) : '未知设备') + '</div>'
        + '<div class="bt-mac">' + btStat(d.r, mine) + '</div></div>'
        + (mine ? '<span class="bt-tag">我的车</span>' : '')
        + '</div>';
    }
    if(box._sig !== h){
      box._sig = h;
      box.innerHTML = h;
    }
    paintState();
  }
  function stop(){
    if(BT.timer){ clearInterval(BT.timer); BT.timer = null; }
    var a = api();
    if(a && a.btStop){ try{ a.btStop(); }catch(e){} }
    var go = document.getElementById('btGo');
    if(go){ go.textContent = '重新扫描'; go.disabled = false; }
  }
  function start(){
    var a = api();
    if(!a || !a.btStart){ toast('这台设备不支持蓝牙探测'); return; }
    var s = st();
    if(s === 'off'){ toast('请先在系统设置里打开蓝牙'); return; }
    if(s === 'perm' || s === 'none'){
      if(a.btAsk){ try{ a.btAsk(); }catch(e){} }
      toast('在弹出的权限提示里点允许，然后再次扫描');
      paintState();
      return;
    }
    if(window.__btWatchOff) window.__btWatchOff();
    try{ a.btStart(); }catch(e){ toast('扫描启动失败'); return; }
    var go = document.getElementById('btGo');
    if(go){ go.textContent = '扫描中…'; go.disabled = true; }
    render();
    if(BT.timer) clearInterval(BT.timer);
    BT.timer = setInterval(function(){
      render();
      if(!scanning()){
        clearInterval(BT.timer); BT.timer = null;
        if(go){ go.textContent = '重新扫描'; go.disabled = false; }
        render();
      }
    }, 700);
  }
  function openSheet(){
    var s = document.getElementById('btSheet');
    if(!s) return;
    s.classList.remove('off');
    sync();
    render();
  }
  function closeSheet(){
    stop();
    var s = document.getElementById('btSheet');
    if(s) s.classList.add('off');
    if(window.__btRescan) window.__btRescan();
  }
  window.openBtSheet = openSheet;
  var mb = document.getElementById('meBt');
  if(mb) mb.onclick = openSheet;
  var bc = document.getElementById('btClose');
  if(bc) bc.onclick = closeSheet;
  var bg = document.getElementById('btGo');
  if(bg) bg.onclick = start;
  var bd = document.getElementById('btDiag');
  if(bd) bd.onclick = function(){
    try{
      if(!Android.btGattDump){ toast('这台设备不支持诊断'); return; }
      Android.btGattDump();
    }catch(e){ toast('诊断调用失败'); }
  };
  var bp = document.getElementById('btProbe');
  if(bp) bp.onclick = function(){
    try{
      if(!Android.btDkProbe){ toast('这台设备不支持探测'); return; }
      Android.btDkProbe();
    }catch(e){ toast('探测调用失败'); }
  };
  var bs = document.getElementById('btSheet');
  if(bs) bs.onclick = function(e){ if(e.target === bs) closeSheet(); };
  /* 事件委托：列表重建也不丢点击 */
  var listBox = document.getElementById('btList');
  if(listBox) listBox.onclick = function(e){
    var t = e.target, r = null;
    while(t && t !== listBox){
      if(t.classList && t.classList.contains('bt-row')){ r = t; break; }
      t = t.parentNode;
    }
    if(!r) return;
    var mac = r.getAttribute('data-mac'), nm = r.getAttribute('data-name') || '';
    if(!mac) return;
    confirmSheet('设为我的车',
      '把这台设备（' + (nm || mac) + '）记为星瑞的车机蓝牙，之后信号够强就判定车在身边。',
      '设为我的车',
      function(){
        BT.mac = mac;
        BT.name = nm || '我的车';
        p('carBtMac', mac);
        p('carBtName', BT.name);
        try{ Android.btCar(mac, BT.name); }catch(e){}
        sync();
        render();
        if(window.__btRescan) window.__btRescan();
        toast('已绑定 ' + (nm || mac));
      });
  };
  sync();
  /* v201 已绑定的车机 MAC 也同步给原生后台服务：两边存储不互通，不同步后台会一直显示「未设定」 */
  try{ if(Android.btCar) Android.btCar(g('carBtMac') || '', g('carBtName') || ''); }catch(e1){}
})();

(function(){
  var dg = document.getElementById('meDiag');
  if(!dg) return;
  dg.onclick = function(){
    var t = CFG.token || '', exp = '--';
    try{
      var p = t.split('.')[1];
      var o = JSON.parse(atob(p.replace(/-/g,'+').replace(/_/g,'/')));
      if(o && o.exp) exp = new Date(o.exp * 1000).toLocaleDateString();
    }catch(e){}
    var st = '未验证（还没成功请求过）', cd = '--';
    if(CFG.tokenState === 'ok') st = '有效（最近一次请求通过）';
    else if(CFG.tokenState === 'bad') st = '已失效（服务端返回 1402）';
    try{
      var d = JSON.parse(localStorage.getItem('lastCmd') || 'null');
      if(d) cd = d.t + ' · ' + (d.ok ? '已下发' : ((d.code || '') + ' ' + (d.msg || '')));
    }catch(e){}
    confirmSheet('凭据诊断',
      '凭据：' + st + '\n有效期至：' + exp + '\ntoken：' + (t ? (t.slice(0, 14) + '…') : '空') +
      '\n最近指令：' + cd +
      '\n车端回传：' + (function(){ try{ return localStorage.getItem('lastOp') || '--'; }catch(e){ return '--'; } })() +
      '\n服务端原始返回：' + (function(){ try{ return (localStorage.getItem('lastRaw') || '--').slice(0, 240); }catch(e){ return '--'; } })() + '\n\n若显示已失效：官方 App 登录过就会把这份凭据顶掉，在本 App 重登即可。',
      '知道了', null);
  };
})();

/* ---------- 首页 · 蓝牙钥匙（MOLO 同款：云端记录 → 本机比对 → 待激活下载 → 近场 BLE） ---------- */
(function(){
  var card = document.getElementById('dkbCard');
  if(!card) return;
  var elPill = document.getElementById('dkbPill'),
      elPillT= document.getElementById('dkbPillT'),
      elVin  = document.getElementById('dkbVin'),
      elSig  = document.getElementById('dkbSig'),
      elKey  = document.getElementById('dkbKey'),
      elBar  = document.getElementById('dkbBarI'),
      elBn   = document.getElementById('dkbBn'),
      elBnT  = document.getElementById('dkbBnT'),
      elBnS  = document.getElementById('dkbBnS'),
      bMain  = document.getElementById('dkbMain'),
      bLock  = document.getElementById('dkbLock'),
      bFind  = document.getElementById('dkbFind');

  var S = {
    mode:'boot',                 // boot | nologin | nokey | cloud | busy | active
    phase:'idle', detail:'', message:'',
    vin:'', logged:false, msg:'', busy:false,
    cloud:{ count:0, dkId:'', bindDevice:'', dkStatus:'' },
    local:{ has:0, cert:0, key:0, dkId:'' },
    injected:false, injectMsg:'', dl:false, dlAt:0, act:false, actAt:0,
    addr:'', devName:'', rssi:0, seen:0, cand:0, matched:0, reportAt:0,
    devAll:0, bestScore:0, bestAddr:'', bestName:'', bestRssi:0,
    lastEvtAt:0, lastRssiAt:0,
    autoTried:false, scanAt:0, lastPoll:0, busyUntil:0,
    unlocked:false, weakAt:0, leaveAt:0, leaveLocked:false, rssiFailN:0, autoScanAt:Date.now(), autoSeek:false, seekFail:0, seekGap:0,
    /* b1403 · 断连 5 分钟后停止自动扫描/重连，直到用户手动唤醒；保活仅在有已激活钥匙时运行 */
    reconnFromAt:0, reconnSleep:false, kaNative:null, lastMode:'',
    /* b1402 · 同一条已认证连接内可多次自动解锁：RSSI 远(-82 以下)→近(-76 以上)重新武装 */
    autoAway:false, autoUnlockAt:0, autoUnlockN:0, autoUnlockWhy:'', doorLocked:null, doorLockedAt:0,
    /* b1342 · 认证成功过的车机 MAC 持久化：进程被杀 / 页面重建后第一拍直接回连，不用重新扫描 */
    lastGoodAddr:(function(){ try{ var o = JSON.parse(localStorage.getItem('xr_last_car') || 'null'); if(o && o.addr && (!o.at || Date.now() - o.at < 14 * 86400000)) return String(o.addr).toUpperCase(); }catch(eLG){} return ''; })(),
    directTries:0, freshPage:true, strongAddrs:{},
    badGatt:false, authErr:'', authMsg:'', lastBleEvent:'', peOn:false, linkAlive:false,
    adv:false, advAt:0, beatN:0, beatAt:0, beatOk:false,
    advN:0, seenN:0, candN:0, hitN:0,
    devEvt:0, connTry:0, connAddr:'', connRssi:0, connErr:'', connErrAt:0, lastTryAddr:'',
    ver:null, vs:null, vsAt:0, vsN:0,
    rcTries:0, rcNextAt:0, rcWhy:'', authStartAt:0, authCostMs:0,
    lastCode:'', lastCodeAt:0, lastFrame:'', mtu:0, connAt:0,
    peAck:null, peMsg:'', peAt:0, peFrameAt:0,
    bleEnabled:(function(){ try{ return localStorage.getItem('ble_key_enabled') !== '0'; }catch(e){ return true; } })(),
    pendingEnable:(function(){ try{ return localStorage.getItem('ble_pending_enable') === '1'; }catch(e){ return false; } })()
  };

  /* b1342 · 干扰设备黑名单：连上却不给通知 / 无广播随机数 / GATT link-err 的弱候选设备（非 VIN 匹配），
     30 分钟内直接忽略，避免每次重连都先连错设备再切回真车浪费 5~10 秒 */
  var _badAddr = (function(){ try{ var o = JSON.parse(localStorage.getItem('xr_bad_addrs') || '{}'); return (o && typeof o === 'object') ? o : {}; }catch(eBA){ return {}; } })();
  function isBadAddr(a){
    if(!a) return false;
    var t = _badAddr[String(a).toUpperCase()];
    return !!(t && t > Date.now());
  }
  function markBadAddr(a){
    if(!a) return;
    var k = String(a).toUpperCase(), now = Date.now();
    for(var i in _badAddr){ if(!(_badAddr[i] > now)) delete _badAddr[i]; }
    _badAddr[k] = now + 30 * 60000;
    try{ localStorage.setItem('xr_bad_addrs', JSON.stringify(_badAddr)); }catch(eBA2){}
  }

  function api(){ return (typeof Android !== 'undefined' && Android) ? Android : null; }
  function hasDk(){ var a = api(); return !!(a && a.dk); }
  function hasBle(){ var a = api(); return !!(a && a.dkble); }
  try{
    if(S.pendingEnable){
      var _dg = bleJson('diagnose');
      var _dd = (_dg && _dg.data && typeof _dg.data === 'object') ? _dg.data : _dg;
      if(_dd && (_dd.btPermission !== undefined || _dd.locationPermission !== undefined)){
        if(dTrue(_dd.btEnabled) && dTrue(_dd.btPermission) && dTrue(_dd.locationEnabled) && dTrue(_dd.locationPermission)){
          S.bleEnabled = true;
          try{ localStorage.removeItem('ble_pending_enable'); }catch(eP){}
        }
      }
    }
    }catch(eSync){}
  function dkc(m, arg){
    var a = api(); if(!a || !a.dk) return null;
    try{ return JSON.parse(a.dk(m, arg || '') || 'null'); }catch(e){ return null; }
  }
  function ble(m, arg){
    var a = api(); if(!a || !a.dkble) return '';
    try{ return a.dkble(m, arg ? JSON.stringify(arg) : '') || ''; }
    catch(e){ return JSON.stringify({ok:false, error:String((e && e.message) || e)}); }
  }
  function bleJson(m, arg){
    try{ return JSON.parse(ble(m, arg) || 'null'); }catch(e){ return null; }
  }
  function drain(){
    var a = api(); if(!a || !a.dkblePoll) return [];
    var out = [];
    try{
      var r = JSON.parse(a.dkblePoll() || 'null'), ev = (r && r.events) || [];
      for(var i=0;i<ev.length;i++){
        var e = ev[i];
        try{ out.push(typeof e === 'string' ? JSON.parse(e) : e); }catch(err){}
      }
    }catch(e){}
    return out;
  }
  function toastMsg(m){ try{ if(window.toast) toast(m); }catch(e){} }
  function vinTail(){ return (S.vin && S.vin.length >= 4) ? S.vin.slice(-4) : ''; }
  function maskDev(s){ if(!s) return '—'; return s.length > 8 ? (s.slice(0,4) + '…' + s.slice(-4)) : s; }

  /* ---------------- b1107 · P3 错误码字典 + P1 物料自检 ---------------- */

  var CODE_DICT = {
    '133':'系统断链（GATT 133）：连接参数不匹配，或车端那条唯一连接被别的设备占着',
    '-301':'车端拒绝执行：钥匙权限位不够，或当前车辆状态不允许',
    'auth-timeout':'握手超时：车端没在 12 秒内回帧，先把手机贴近门把手',
    'link-lost':'链路静默：蓝牙实际已断，但没收到断开回调',
    'no-notify':'连到了没有数字钥匙通知特征的设备，多半不是本车',
    'notify-failed':'通知订阅失败，车端没进数字钥匙模式',
    '1051P024':'车端证书不存在：TBOX 没建证书、证书没上传',
    '1036B013':'车辆钥匙未同步到车端',
    '1002B047':'当前状态下无法触发激活（在途操作或钥匙状态冲突）',
    '1036B026':'该账号只能有一把车主钥匙',
    '1036B324':'数字钥匙不存在',
    '1051P004':'请求参数不正确',
    '1002B052':'钥匙获取失败',
    'dk15-no-bqrand':'DK1.5 握手缺少广播随机数（强制直连前未命中车辆广播，请靠近车辆重新扫描）',
    'dk15-auth-failed':'车端拒绝 DK1.5 握手（设备标识/对称密钥不匹配或广播随机数已过期，将自动重新扫描校验）',
    '0x100E':'DK1.5 握手报文加密失败（本地 identity/comm 密钥缺失或未就绪）',
    '0x100F':'DK1.5 握手报文构造为空（缺少广播随机数或设备标识 mobile_id）',
    '0x4E21':'DK1.5 认证载荷校验失败（车端响应长度或格式异常）',
    '0x4E25':'DK1.5 认证密钥校验失败（对称密钥或会话状态不匹配）',
    '0x4E27':'DK1.5 车端拒绝认证（设备标识 mobile_id 或对称密钥与车端绑定不一致）',
    '0x7531':'DK1.5 随机数校验失败（车端广播随机数已刷新，需重新扫描）',
    '0x7532':'DK1.5 密文校验失败（对称密钥不匹配，请重新同步云端钥匙）',
    '0x7536':'DK1.5 握手状态异常（车端拒绝当前步骤，正在重置会话）'
  };
  function codeText(code){
    var k = String(code || '').trim();
    if(!k) return '';
    if(CODE_DICT[k]) return CODE_DICT[k];
    var m = k.replace(/^auth-err-/, '');
    if(CODE_DICT[m]) return CODE_DICT[m];
    var si = k.indexOf('/');
    if(si > 0){
      var sub = k.slice(si + 1).trim();
      var base = k.slice(0, si).trim();
      var subU = sub.toUpperCase().replace(/^0X/, '0x');
      if(CODE_DICT[sub]) return CODE_DICT[sub];
      if(CODE_DICT[subU]) return CODE_DICT[subU];
      if(CODE_DICT[base]) return CODE_DICT[base] + (sub ? (' [' + sub + ']') : '');
    }
    return '';
  }
  function noteCode(code, frame){
    if(!code) return;
    S.lastCode = String(code); S.lastCodeAt = Date.now();
    if(frame) S.lastFrame = String(frame).slice(0, 120);
  }

  /* 权限位只做客观展示：把 16 位十六进制里“哪些位是 1”列出来，不臆断每一位的语义 */
  function permBits(p){
    var s = String(p || '').replace(/^0x/i, '');
    var out = [];
    if(!s) return out;
    for(var i = 0; i < s.length; i++){
      var v = parseInt(s.charAt(s.length - 1 - i), 16);
      if(isNaN(v)) continue;
      for(var b = 0; b < 4; b++){ if(v & (1 << b)) out.push(i * 4 + b); }
    }
    return out;
  }

  /* P1 · 证书链四步自检（只读）：设备绑定 → 应用证书 → 车端证书/密钥下发 → 激活态 */
  function certChain(){
    var st = {};
    try{ st = dkc('state') || {}; }catch(e){}
    var mat = {};
    try{
      var bb = dkc('bundle');
      var bm = bb && (bb.dk || bb.bundle || bb);
      if(bm && typeof bm === 'object'){
        for(var k in bm){
          if(bm[k] === undefined || bm[k] === null || bm[k] === '') continue;
          var patch = {}; patch[k] = bm[k];
          mat = Object.assign({}, mat, patch);
        }
      }
    }catch(e3){}
    var dkStatus = String(S.cloud.dkStatus || '');
    var bindDev = S.cloud.bindDevice || mat.phoneId || mat.mobileId || '';
    var cert = mat.appCertPem || '';
    var cmac = mat.cmacKeyCert || '';
    var coef = mat.phoneCoef;
    var coefZero = true;
    try{
      var cs = Array.isArray(coef) ? coef.join('') : String(coef || '');
      coefZero = !cs || /^[0,\s]*$/.test(cs);
    }catch(e2){ coefZero = true; }
    return {
      step1: !!bindDev,
      step2: cert.indexOf('BEGIN CERTIFICATE') >= 0,
      step3: !!cmac && !coefZero,
      step4: (dkStatus === '4' || dkStatus === '5') || !!st.ready || S.local.has === 1,
      perm: mat.permission || '', dkStatus: dkStatus
    };
  }

  /* P2 · 断链自愈：2 → 5 → 10 → 30 → 60 秒退避，连上就重置（防重复定时叠加） */
  var RC_GAP = [2, 5, 10, 30, 60];
  var RECONN_WINDOW_MS = 5 * 60 * 1000;
  function clearReconnectTimer(){
    if(S.rcTimer){ try{ clearTimeout(S.rcTimer); }catch(e){} S.rcTimer = 0; }
  }
  function resetReconnWindow(now){
    S.reconnFromAt = now || Date.now();
    S.reconnSleep = false;
  }
  function reconnWindowExpired(now){
    now = now || Date.now();
    return !!(S.reconnFromAt && now - S.reconnFromAt >= RECONN_WINDOW_MS);
  }
  /* 用户手动唤醒（打开 App、点连接/扫描/诊断/重连、重新同步、开启钥匙）：重新给 5 分钟重连窗口 */
  function wakeReconnWindow(why){
    S.reconnSleep = false;
    S.reconnFromAt = Date.now();
    S.rcTries = 0; S.rcNextAt = 0;
    S.autoTried = false; S.autoScanAt = 0; S.seekFail = 0; S.seekGap = 0;
    syncKeepAlive();
  }
  function stopAutoReconnect(now){
    if(S.reconnSleep || S.phase === 'authenticated') return;
    S.reconnSleep = true;
    S.reconnFromAt = S.reconnFromAt || now || Date.now();
    clearReconnectTimer();
    S.rcTries = 0; S.rcNextAt = 0; S.rcWhy = 'window-timeout';
    S.scanIntent = false; S.autoSeek = false;
    var p = S.phase;
    if(p === 'scanning' || p === 'connecting' || p === 'connected' || p === 'subscribed' || p === 'authenticating'){
      try{ ble('stopScan'); }catch(eR0){}
      try{ ble('disconnect'); }catch(eR2){}
      S.phase = 'idle'; S.addr = ''; S.devName = ''; S.rssi = 0;
      S.lastEvtAt = 0; S.lastRssiAt = 0;
    }
    try{ ble('stopAdvertise'); }catch(eR1){}
    S.adv = false; S.advReal = 'stopped'; S.peOn = false;
    render();
  }
  /* 原生保活只随“已开启蓝牙钥匙 + 已登录且已激活注入钥匙 + 未进入断连休眠”运行；
     未登录/未激活、或断连满 5 分钟进入休眠后，停掉保活服务与闹钟 */
  function syncKeepAlive(){
    try{
      var m = S.mode;
      if(m === 'boot' || m === 'busy') return;
      var want = !!(S.bleEnabled && m === 'active' && S.injected && !S.injectMsg && !S.reconnSleep);
      if(S.kaNative === want) return;
      var a = api();
      if(!a || !a.set) return;
      a.set('ble_key_enabled', want ? '1' : '0');
      S.kaNative = want;
    }catch(eKA){}
  }
  function syncBgState(){
    if(S.mode === 'active' && S.lastMode !== 'active'){
      if(S.phase !== 'authenticated') resetReconnWindow();
      S.rcTries = 0; S.rcNextAt = 0;
    }
    S.lastMode = S.mode;
    syncKeepAlive();
  }
  /* b1342 · 缓存车机地址直连两次没成：丢弃缓存，回退到扫描（由 matchedVin 广播重新确认车辆） */
  function dropGoodAddr(){
    S.lastGoodAddr = ''; S.lastTryAddr = ''; S.connAddr = ''; S.directTries = 0;
    try{ localStorage.removeItem('xr_last_car'); }catch(eDG){}
  }
  function scheduleReconnect(why){
    if(S.mode !== 'active' || !S.bleEnabled || !S.injected || S.injectMsg || S.badGatt) return false;
    var now = Date.now();
    if(!S.reconnFromAt) S.reconnFromAt = now;
    if(S.reconnSleep || now - S.reconnFromAt >= RECONN_WINDOW_MS){ stopAutoReconnect(now); return false; }
    var forceScan = (why === 'dk15-auth-failed' || why === 'dk15-auth-resync' || why === 'dk15-no-bqrand');
    var targetAddr = forceScan ? '' : (S.lastGoodAddr || S.lastTryAddr || S.connAddr || ((S.bestScore || 0) > 0 ? S.bestAddr : '') || '');
    if(targetAddr && isBadAddr(targetAddr)) targetAddr = '';
    clearReconnectTimer();
    var n = S.rcTries || 0;
    var gap = RC_GAP[Math.min(n, RC_GAP.length - 1)];
    S.rcTries = n + 1; S.rcWhy = why || ''; S.rcNextAt = now + gap * 1000;
    S.rcTimer = setTimeout(function(){
      S.rcTimer = 0;
      if(S.reconnSleep) return;
      if(!S.reconnFromAt) S.reconnFromAt = Date.now();
      if(reconnWindowExpired()){ stopAutoReconnect(); return; }
      if(S.mode === 'active' && S.phase === 'idle' && S.bleEnabled && S.injected){
        if(targetAddr){
          if(targetAddr === S.lastGoodAddr && (S.directTries || 0) >= 2){ dropGoodAddr(); startScan(); }
          else connect(targetAddr);
        }
        else startScan();
      }
    }, gap * 1000);
    return true;
  }

  /* ---------------- 云端：记录 vs 本机 ---------------- */

  /* b1124 · 账号/VIN 一致性校验：换号或切车导致 VIN 变化时，自动断开旧车、清理旧本地钥匙并重拉新车钥匙 */
  function curAcctVin(st){
    return String((st && st.vin) || (typeof CFG !== 'undefined' && CFG && CFG.vin) || S.vin || '').trim();
  }
  function checkVinSwitch(st){
    var cv = curAcctVin(st);
    if(!cv) return false;
    var ov = '';
    try{ ov = localStorage.getItem('dkOwnerVin') || ''; }catch(e0){}
    if(ov && ov !== cv){
      try{ ble('stopScan'); ble('disconnect'); ble('stopAdvertise'); }catch(e1){}
      try{ dkc('wipe'); }catch(e2){}
      clearReconnectTimer();
      fbInjected = false;
      S.injected = false; S.injectedDkId = ''; S.injectedVin = ''; S.injectMsg = '';
      S.local = { has:0, cert:0, key:0, dkId:'' };
      S.phase = 'idle'; S.linkAlive = false; S.addr = ''; S.lastGoodAddr = ''; S.directTries = 0;
      _badAddr = {};
      try{ localStorage.removeItem('xr_last_car'); localStorage.removeItem('xr_bad_addrs'); }catch(e3x){}
      S.bestAddr = ''; S.bestScore = 0; S.bestRssi = 0; S.peOn = false; S.cfAt = 0; S.lastPeSig = undefined;
      S.vin = cv;
      try{ localStorage.setItem('dkOwnerVin', cv); }catch(e3){}
      return true;
    }
    return false;
  }

  /* b1159 · 区分“未登录”与“已登录但钥匙通道待同步”，避免登录后误显「去登录」把用户踢回登录页 */
  var _lastCloudRefreshAt = 0;
  function isAppLogged(){
    try{
      return !!(typeof CFG !== 'undefined' && CFG && CFG.token && CFG.tokenState !== 'bad' && window.XR_GUEST !== true);
    }catch(e){ return false; }
  }

  /* b1123 · 离线优先：地下车库弱网/断网时，本机 DK1.5 钥匙已就绪就绝不把 S.mode 降级为 busy/nokey，
     避免冻结蓝牙事件、打断 cycle_fire 点火授权 */
  function refreshCloud(){
    _lastCloudRefreshAt = Date.now();
    /* fix10：下载/激活进行中只同步云端计数与当前任务文案，绝不覆盖 S.mode 或触发额外轮询覆盖卡片 */
    if(S.dl || S.act){
      try{
        var stF = dkc('state');
        if(stF){
          if(stF.vin) S.vin = stF.vin;
          if(stF.msg) S.msg = stF.msg;
        }
        var klF = dkc('keylist');
        if(klF && !klF.async){
          S.cloud.count = klF.count || 0;
          S.cloud.dkId = klF.dkId || '';
          S.cloud.bindDevice = klF.bindDevice || '';
          S.cloud.dkStatus = klF.dkStatus || '';
          if(klF.local) S.local = klF.local;
        }
      }catch(eF){}
      return;
    }
    if(!hasDk()){ S.mode = 'boot'; render(); return; }
    var st = dkc('state');
    if(st){
      S.logged = !!st.hasToken;
      S.busy = !!st.busy;
      S.msg = st.msg || '';
      if(st.vin) S.vin = st.vin;
    }
    var switched = checkVinSwitch(st);
    var localOk = !switched && ((S.mode === 'active' && S.injected) || ensureLocalKey());
    if(localOk && (S.phase === 'authenticated' || S.linkAlive)){
      S.mode = 'active';
      render();
      return;
    }
    if(!S.logged){
      if(localOk){ S.mode = 'active'; render(); return; }
      S.mode = isAppLogged() ? 'syncfail' : 'nologin';
      render();
      return;
    }
    if(!localOk){
      S.mode = 'busy'; S.msg = switched ? '已切换车辆，正在同步新钥匙' : '正在读取云端钥匙'; render();
    } else {
      S.mode = 'active';
    }
    var kl = dkc('keylist');
    if(kl && kl.local) S.local = kl.local;
    if(kl && kl.async){ pollKey(0); return; }
    applyCloud(kl);
  }

  function pollKey(n){
    if(S.dl || S.act) return; /* fix10：下载/激活中禁止残留 pollKey 改卡片状态 */
    if(n > 16){
      S.mode = ensureLocalKey() ? 'active' : 'nokey';
      if(S.mode === 'active') S.cloudNote = '车库弱网/离线 · 已保持本机 DK1.5 钥匙可用';
      render();
      return;
    }
    setTimeout(function(){
      var kl = dkc('keylist');
      if(kl && kl.local) S.local = kl.local;
      if(kl && kl.async){ pollKey(n + 1); return; }
      applyCloud(kl);
    }, 700);
  }

  /* b1156 · 用完整物料指纹（含 phoneId/identityKey/communicateKey/savedAt）判断是否需要重新注入 BleKey：
     防止同 dkId 轮换 phoneId 或点击「重新同步凭证」后被旧缓存短路，导致车端报 dk15-auth-failed */
  var fbInjected = false;
  function bundleSig(b){
    if(!b || !b.dkId) return '';
    return [
      b.dkId || '',
      b.vin || '',
      b.protocol || '',
      b.mobileId || b.phoneId || '',
      String(b.identityKey || '').slice(0, 8),
      String(b.communicateKey || b.communicationKey || '').slice(0, 8),
      b.savedAt || ''
    ].join('|');
  }
  function ensureLocalKey(force){
    if(checkVinSwitch()) return false;
    var cv = curAcctVin();
    var b = dkc('bundle');
    if(b && b.ok && b.dkId){
      var sig = bundleSig(b);
      if(!force && fbInjected && S.injected && S.injectedSig && S.injectedSig === sig && (!cv || !S.injectedVin || S.injectedVin === cv)){
        S.injectMsg = '';
        return true;
      }
      var r = bleJson('setDigitalKey', b);
      if(r && (r.ok !== false && r.data !== false)){
        fbInjected = true; S.injected = true; S.injectedDkId = b.dkId || ''; S.injectedVin = b.vin || cv; S.injectedSig = sig; S.injectMsg = '';
        if(S.injectedVin) try{ localStorage.setItem('dkOwnerVin', S.injectedVin); }catch(eV1){}
        return true;
      }
    }
    var st = null;
    try{ st = bleJson('status'); }catch(e){}
    var isDk = !!(st && st.data && st.data.isDk15);
    if(isDk && !force && (!cv || !S.injectedVin || S.injectedVin === cv)){
      fbInjected = true; S.injected = true; if(cv) S.injectedVin = cv; S.injectMsg = '';
      if(cv) try{ localStorage.setItem('dkOwnerVin', cv); }catch(eV0){}
      return true;
    }
    return false;
  }
  function applyCloud(kl){
    if(kl){
      S.cloud.count = kl.count || 0;
      S.cloud.dkId = kl.dkId || '';
      S.cloud.bindDevice = kl.bindDevice || '';
      S.cloud.dkStatus = kl.dkStatus || '';
      if(kl.local) S.local = kl.local;
    }
    /* fix10：下载/激活中只更新云端钥匙计数，严禁把 S.mode 从 busy 覆盖回 cloud/nokey */
    if(S.dl || S.act) return;
    if(S.cloud.count > 0){
      var same = !S.local.has || !S.local.dkId || (S.local.dkId === S.cloud.dkId) || ((S.local.proto||'') === 'dk15') || (String(S.local.dkId).length === 16);
      /* 云端 v2.0 钥匙与本机 v1.5 老物料不是同一把：必须按云端 dkId 重新下载/激活。 */
      S.mode = (S.local.has && same) ? 'active' : 'cloud';
    } else {
      /* 云端 key-list 为空：只要本机有 DK1.5 物料就照常可用（本地优先） */
      S.mode = ensureLocalKey() ? 'active' : 'nokey';
      S.cloudNote = '云端无钥匙记录 · 使用本机 DK1.5 物料';
    }
    if(S.mode === 'active'){
      /* b1096 · 只在链路真的不在时重置。以前这里无条件清 phase，
         一次 key-list 刷新就能把「已认证」的活链路从状态机里抹掉，
         轮询随之停摆、原生 GATT 却没人关，最后僵到车端监督超时。 */
      var _live = (S.phase === 'authenticated' || S.phase === 'subscribed'
                   || S.phase === 'connected' || S.phase === 'connecting'
                   || S.phase === 'authenticating');
      if(!_live){
        S.phase = 'idle'; S.addr = ''; S.devName = ''; S.rssi = 0;
        S.lastEvtAt = 0; S.lastRssiAt = 0;
      }
    }
    injectBundle();
    render();
  }

  /** 本机物料注入 BleKey（进程重启或物料轮换后必须重注）。 */
  function injectBundle(force){
    var b = dkc('bundle');
    if(!b){ S.injectMsg = '钥匙模块未响应'; return false; }
    if(!b.ok){
      S.injectMsg = ensureLocalKey(force) ? '' : (b.msg || '钥匙物料不完整');
      return !S.injectMsg;
    }
    /* 云端钥匙被替换、phoneId/对称密钥轮换或切换车辆 VIN 时，必须重新注入 */
    var bVin = b.vin || curAcctVin();
    var sig = bundleSig(b);
    if(!force && S.injected && S.injectedSig && sig && S.injectedSig === sig && (!bVin || S.injectedVin === bVin)) return true;
    var r = null;
    try{ r = bleJson('setDigitalKey', b); }catch(e){ r = null; }
    if(r && r.ok !== false && r.data !== false){
      fbInjected = true; S.injected = true; S.injectedDkId = b.dkId || ''; S.injectedVin = bVin; S.injectedSig = sig; S.injectMsg = '';
      if(bVin) try{ localStorage.setItem('dkOwnerVin', bVin); }catch(eV2){}
      return true;
    }
    else { S.injectMsg = (r && (r.error || r.message)) || '蓝牙钥匙模块注入失败'; return false; }
  }

  /* ---------------- 动作 ---------------- */

  function startDownload(){
    if(S.dl || S.act) return; /* fix10：防重复点击并发启动多个轮询 */
    S.actFailMsg = '';
    S.dlBar = 18;
    /* 597：下发前先让车端 TBOX 激活（DK1.5 CMD_TBOX_ACTIVE）。
       云端 repush 报 1051P024「车辆证书不存在」，根因是车端没被点过激活、证书没上传。 */
    var ta = null;
    try{
      if(S.phase === 'authenticated') ta = bleJson('dk15TboxActive');
    }catch(e){ ta = null; }
    var tboxOk = !!(ta && (ta.data === true || ta.ok === true));
    var go = function(){
      S.actFailMsg = '';
      var r = dkc('download');
      if(!r || !r.ok){
        S.dl = false; S.mode = S.cloud.count > 0 ? 'cloud' : 'nokey';
        S.actFailMsg = (r && r.msg) || '同步任务启动失败，请稍后重试';
        toastMsg(S.actFailMsg); render();
        return;
      }
      /* 原生若已有任务在跑（busy=true 但 started=false），这里直接接管它的状态轮询，幂等安全 */
      S.dl = true; S.dlAt = Date.now(); S.dlBar = 20;
      S.msg = (r && r.msg) || '正在同步云端钥匙到本机';
      S.mode = 'busy'; render();
      watchDownload(0);
    };
    if(tboxOk){
      S.msg = '已通知车端激活，等 TBOX 建证书…'; S.mode = 'busy'; S.dlBar = 15; render();
      setTimeout(go, 1800);
      return;
    }
    go();
  }

  function startActivate(){
    if(S.act || S.dl) return;
    S.actFailMsg = '';
    S.dlBar = 15;
    var r = dkc('go');
    if(!r || !r.ok){ var em0 = (r && r.msg) || '激活未启动'; S.actFailMsg = em0; toastMsg(em0); render(); return; }
    S.act = true; S.actAt = Date.now(); S.msg = '正在申请证书并创建钥匙';
    S.mode = 'busy'; render();
    watchActivate(0);
  }

  function phaseProgress(st, n, isDl){
    var p = String((st && st.phase) || '');
    var m = String((st && st.msg) || '');
    var t = p + ' ' + m;
    if(t.indexOf('证书') >= 0) return 25;
    if(t.indexOf('钥匙列表') >= 0 || t.indexOf('查询云端') >= 0) return 38;
    if(t.indexOf('DK1.5') >= 0) return 52;
    if(t.indexOf('拉取') >= 0 || t.indexOf('物料') >= 0 || t.indexOf('下载密钥') >= 0) return 66;
    if(t.indexOf('下发') >= 0) return 75;
    if(t.indexOf('等待车辆') >= 0) return 82;
    if(t.indexOf('认证') >= 0) return 90;
    if(t.indexOf('激活') >= 0) return 95;
    if(t.indexOf('已完成') >= 0) return 100;
    var base = S.dlBar || 20;
    return Math.min(90, base + (n % 3 === 0 ? 1 : 0));
  }

  function finishFlowUi(okFlag, finalMsg, okToast, failDefault){
    S.dl = false; S.act = false;
    /* 先清状态锁，再用 refreshCloud 同步最新云端钥匙数与本机物料（busy 守卫已放开） */
    refreshCloud();
    if(okFlag){
      S.actFailMsg = '';
      S.injectMsg = '';
      try{ injectBundle(true); }catch(eIn){}
      var hasNow = false;
      try{ hasNow = ensureLocalKey(true); }catch(eLk){}
      if(hasNow || (S.mode !== 'active' && S.injected)){ S.mode = 'active'; }
      S.msg = finalMsg || okToast;
      toastMsg(okToast);
    } else {
      S.actFailMsg = finalMsg || failDefault;
      /* 云端已确认有钥匙时留在 cloud 分支展示「上次同步失败原因」，否则 nokey 分支也会展示 S.actFailMsg */
      if(S.mode !== 'active'){
        S.mode = (S.cloud.count > 0) ? 'cloud' : (S.mode === 'nokey' ? 'nokey' : 'cloud');
      }
      S.msg = S.actFailMsg;
      toastMsg(S.actFailMsg.length > 48 ? (S.actFailMsg.slice(0, 48) + '…') : S.actFailMsg);
    }
    try{ sheetState(); }catch(eSh){}
    render();
  }

  function watchDownload(n){
    if(S.dl === false && n > 0) return;
    if(n > 220){
      finishFlowUi(false, '同步等待超时（约 3 分钟未完成）。请保持手机联网并靠近车辆后点「重试下载」', '', '');
      return;
    }
    setTimeout(function(){
      var st = null;
      try{ st = dkc('state'); }catch(eSt){ st = null; }
      if(!st){
        /* 桥瞬时抖动：累计少量次数继续观察，绝不直接静默退回 */
        var miss = (S.dlMiss || 0) + 1;
        S.dlMiss = miss;
        if(miss < 8){ S.dl = true; watchDownload(n + 1); }
        else { S.dlMiss = 0; finishFlowUi(false, '读取原生钥匙任务状态超时，请重试下载', '', ''); }
        return;
      }
      S.dlMiss = 0;
      if(st.busy){
        S.dl = true;
        S.msg = st.msg || S.msg;
        S.dlBar = phaseProgress(st, n, true);
        render();
        watchDownload(n + 1);
        return;
      }
      var okDl = !!(st.ready && st.lastOk !== false);
      var msgDl = st.msg || '';
      if(S.phase !== 'authenticated'){ try{ ble('stopScan'); ble('disconnect'); }catch(eD0){} S.phase = 'idle'; }
      finishFlowUi(okDl, msgDl, '钥匙已同步并注入本机', '钥匙下载未完成，请稍后重试');
    }, 850);
  }

  function watchActivate(n){
    if(S.act === false && n > 0) return;
    if(n > 260){
      finishFlowUi(false, '激活等待超时（约 3.5 分钟未完成）。请靠近车辆并唤醒车机后重试', '', '');
      return;
    }
    setTimeout(function(){
      var st = null;
      try{ st = dkc('state'); }catch(eSt2){ st = null; }
      if(!st){
        var missA = (S.dlMiss || 0) + 1;
        S.dlMiss = missA;
        if(missA < 8){ S.act = true; watchActivate(n + 1); }
        else { S.dlMiss = 0; finishFlowUi(false, '读取原生激活任务状态超时，请重试', '', ''); }
        return;
      }
      S.dlMiss = 0;
      if(st.busy){
        S.act = true;
        S.msg = st.msg || S.msg;
        S.dlBar = phaseProgress(st, n, false);
        render();
        watchActivate(n + 1);
        return;
      }
      var okAct = !!(st.ready && st.lastOk !== false);
      var msgAct = st.msg || '';
      if(S.phase !== 'authenticated'){ try{ ble('stopScan'); ble('disconnect'); }catch(eA0){} S.phase = 'idle'; }
      finishFlowUi(okAct, msgAct, '蓝牙钥匙激活成功', '云端钥匙激活未完成，请展开「智能诊断」查看失败步骤');
    }, 850);
  }

  function startScan(){
    if(!hasBle()){ toastMsg('蓝牙钥匙模块未加载'); return; }
    if(S.mode !== 'active'){ toastMsg('请先完成钥匙激活'); return; }
    if(S.injectMsg || !S.injected){
      injectBundle();
      if(S.injectMsg || !S.injected){
        var blockReason = S.injectMsg ? 'inject-msg' : 'not-injected';
        try{ if(api() && api().dk) api().dk('evt', JSON.stringify({act:'startScanBlocked', reason:blockReason, msg:S.injectMsg||''})); }catch(ex){}
        toastMsg(S.injectMsg || '钥匙物料尚未注入，请先同步钥匙');
        return;
      }
    }
    S.addr = ''; S.autoTried = false; S.seen = 0; S.cand = 0; S.rssi = 0; S.autoSeek = false; S.scanIntent = true;
    S.candScore = 0; S.devAll = 0; S.bestScore = 0; S.bestAddr = ''; S.bestName = ''; S.bestRssi = 0; S.strongAddrs = {};
    S.badGatt = false; S.detail = ''; S.message = ''; S.authErr = ''; S.authMsg = ''; S.lastBleEvent = '扫描中';
    var r = bleJson('startScan');
    try{ if(api() && api().dk) api().dk('evt', JSON.stringify({act:'startScan'})); }catch(ex){}
    if(r && r.ok){ S.phase = 'scanning'; S.scanAt = Date.now(); }
    else toastMsg((r && (r.error || r.message)) || '扫描启动失败');
    render();
  }
  function connect(addr){
    if(!addr){ toastMsg('先搜索到车辆再连接'); return; }
    S.badGatt = false; S.detail = ''; S.message = ''; S.authErr = ''; S.authMsg = ''; S.lastBleEvent = '连接中';
    /* b1342 · 直连缓存车机地址计入次数（2 次不成改回扫描）；lastEvtAt 打点，后台保活 22s 无事件能兜底复位 */
    if(S.lastGoodAddr && String(addr).toUpperCase() === String(S.lastGoodAddr).toUpperCase()) S.directTries = (S.directTries || 0) + 1;
    S.lastEvtAt = Date.now();
    /* b1111 · 连接尝试留痕：车边连不上时，能区分“没发起连接”还是“发起了但 GATT 失败” */
    S.connTry = (S.connTry || 0) + 1; S.connAt = Date.now();
    S.connAddr = addr; S.lastTryAddr = addr; S.connRssi = S.rssi || 0; S.connErr = '';
    var r = bleJson('connect', { address: addr });
    try{ if(api() && api().dk) api().dk('evt', JSON.stringify({act:'connect', address:addr})); }catch(ex){}
    if(r && r.ok) S.phase = 'connecting';
    else toastMsg((r && (r.error || r.message)) || '连接失败');
    render();
  }
  function bleControl(action){
    var r = null;
    try{ r = bleJson('sendControlCmd', { action: action }); }catch(e){ r = null; }
    var innerFail = !!(r && r.data && typeof r.data === 'object' && r.data.ok === false);
    if(!r || r.ok === false || innerFail){
      try{ var r2 = bleJson('command', { action: action }); if(r2 && r2.ok !== false) return r2; }catch(e2){}
    }
    return r;
  }

  /* b1106 · PE 广播：认证后让手机持续发 0x7F99 可连接广播，车端才能被动识别这把钥匙。
     BleKey 认证成功时会自己开一次，这里负责在断链后补开、并回填真实状态。 */
  /* b1108 · PE 使能回执：peCommand 返回的 ok 只说明指令写出去了，
     这里把回执与当时的车端回帧一起留档，车边一试就知道车端收没收到 */
  function peArm(on, force){
    var r = null;
    try{ r = bleJson('peCommand', { type: 1, value: on ? 1 : 0 }); }catch(e){ r = null; }
    var d = (r && (r.data && typeof r.data === 'object' ? r.data : r)) || {};
    if(r && r.async === true){
      S.peAck = null; S.peDone = false;
      S.peMsg = '已下发，等待车端 0x0501 回执';
      S.peAt = Date.now();
      if(force) toastMsg('PE ' + (on ? '使能' : '关闭') + '已下发，等待车端确认');
      return true;
    }
    S.peDone = true;
    S.peAck = !!(r && r.ok !== false && d.ok !== false && r.data !== false);
    S.peMsg = (d.message || d.msg || (r && r.error) || '');
    S.peAt = Date.now();
    if(force) toastMsg(S.peAck ? ('PE ' + (on ? '使能' : '关闭') + '已下发') : ('PE 指令发送失败' + (S.peMsg ? (' · ' + S.peMsg) : '')));
    return S.peAck;
  }
  function advArm(force){
    var r = null;
    try{ r = bleJson('startAdvertise'); }catch(e){ r = null; }
    S.advAt = Date.now();
    if(r && r.async === true){
      S.advReal = 'starting';
      S.advMsg = '等待系统广播回调';
      if(force) toastMsg('PE 广播启动中，等待系统回调…');
      return true;
    }
    var on = !!(r && r.ok !== false && r.data === true);
    S.adv = on;
    S.advReal = on ? 'running' : 'failed';
    S.advMsg = on ? '运行中(b1=true)' : ((r && r.error) || '返回 false（检查蓝牙广播权限/硬件支持）');
    if(on) S.advN = (S.advN || 0) + 1;
    if(force) toastMsg(on ? 'PE 广播运行中' : 'PE 广播没开起来 · 检查「附近的设备」权限和系统蓝牙');
    return on;
  }

  /* b1123 · DK1.5 自动循环点火授权（cycle_fire / 0x0100 controlType=8）：
     不再被 carMode=1（熄火未开门 ACC/待机态）或车库弱网拦截：
     未着车/熄火态每 10s 补发，其余态每 15s 温和维持，车端状态变化时立刻补发（3s 防抖），
     且原生非阻塞通道不占 M0 锁、不弹提示、不干扰解闭锁。 */
  function isDk15Link(){
    try{
      if(S.detail === 'dk15' || (S.ver && S.ver.dkVersion === 'DK15')) return true;
      var st0 = bleJson('status');
      return !!(st0 && st0.data && st0.data.isDk15);
    }catch(e0){ return false; }
  }
  function cfArm(reason, force){
    if((S.mode !== 'active' && !S.injected) || S.phase !== 'authenticated') return false;
    if(!isDk15Link()) return false;
    var now = Date.now();
    if(S.lastUserCmdAt && (now - S.lastUserCmdAt < 2800)) return false;
    var pe = S.vs && S.vs.blePeStatus;
    var cm = (pe && pe.carMode !== undefined && pe.carMode !== null) ? Number(pe.carMode) : 0;
    var minGap = force ? 3000 : ((cm > 0) ? 15000 : 10000);
    if(S.cfAt && (now - S.cfAt < minGap)) return false;
    S.cfAt = now;
    try{
      var r = bleJson('sendControlCmd', { action: 'cycle_fire_auto' });
      var d = (r && r.data && typeof r.data === 'object') ? r.data : (r || {});
      var ok = !!(r && r.ok !== false && d.ok !== false);
      if(ok){
        S.cfN = (S.cfN || 0) + 1;
        S.cfWhy = reason || 'auto';
      }
      return ok;
    }catch(e){ return false; }
  }

  /* b1119 · 链路保活与实时 RSSI：对齐 MOLO 2.0.6，DK1.5 用轻量 readRssi 刷新实时信号，并静默维持 cycle_fire 点火授权 */
  function linkBeat(){
    if((S.mode !== 'active' && !S.injected) || S.phase !== 'authenticated') return false;
    var r = null;
    S.beatN = ((S.beatN || 0) + 1) & 0xff;
    var isDk15 = isDk15Link();
    S.beatAt = Date.now();
    if(isDk15){
      try{ bleJson('readRssi'); }catch(eR){}
      cfArm('tick', false);
      S.beatOk = true;
      return true;
    }
    try{ r = bleJson('wakeUpPolling', { value: S.beatN || 1 }); }catch(e){ r = null; }
    S.beatOk = !!(r && r.ok !== false && r.data !== false && r !== false);
    return S.beatOk;
  }
  function cmd(action){
    S.lastUserCmdAt = Date.now();
    if(action === 'unlock'){ S.leaveLocked = false; S.weakAt = 0; S.leaveAt = 0; S.autoAway = false; }
    try{ if(api() && api().dk) api().dk('evt', JSON.stringify({act:'command', action:action})); }catch(ex){}
    var r = bleControl(action);
    var d = (r && r.data) || r || {};
    var cmdFail = !!(d && d.ok === false) || !!(r && r.ok === false);
    if(!cmdFail){
      if(action === 'lock'){ S.doorLocked = true; S.doorLockedAt = Date.now(); }
      else if(action === 'unlock'){ S.doorLocked = false; S.doorLockedAt = Date.now(); }
    }
    if(d && d.ok === false){
      var m = d.message || d.msg || '';
      if(!m && r && r.error) m = String(r.error);
      if(!m && d.code) m = '失败码 ' + d.code;
      toastMsg(m || '车端未响应');
    }
    else if(d && d.ok === true) toastMsg(d.message || ('已下发 · ' + action));
    else if(r && r.ok === false) toastMsg(r.error || '下发失败');
    S.busyUntil = Date.now() + 9000;
  }

  /* ================= b1401 · 离开自动闭锁 v2 =================
     旧逻辑三处导致“几乎锁不上”：① 只处理 rssi 事件，原生 readRssi 回包其实走 callResult；
     ② -86 dBm / 连续 12 秒太苛刻，人走远时 GATT 往往先断链，断链后收不到 RSSI 就永远不会锁；
     ③ 锁屏后 DK2.0 不发 wakeUpPolling，后台没有新 RSSI。
     现在：RSSI 弱信号（-82 dBm 持续 6s，-76 回滞清零）+ 认证链路断开 8s 确认，
     断链锁不到就用云端 RDL 兜底；锁过一次后等信号恢复/重新靠近才允许下一次，避免重复下发。 */
  var LEAVE_RSSI_ON = -82, LEAVE_RSSI_OFF = -76, LEAVE_HOLD_MS = 6000, LEAVE_LOST_MS = 8000;

  function autoLockReady(){
    return !!(AUT.l && S.bleEnabled && S.mode === 'active' && S.injected && !S.injectMsg && !S.badGatt && !S.leaveLocked);
  }
  function markLinkLostDeparture(){
    if(!autoLockReady()) return;
    if(!S.leaveAt) S.leaveAt = Date.now();
    S.weakAt = 0;
  }
  function readDoorLocked(st){
    try{
      if(!st) return null;
      var cand = [st.doorLockStatusDriver,
        st.drivingSafetyStatus && st.drivingSafetyStatus.doorLockStatusDriver,
        st.basicVehicleStatus && st.basicVehicleStatus.doorLockStatusDriver];
      for(var i = 0; i < cand.length; i++){
        var v = cand[i];
        if(v === undefined || v === null || v === '') continue;
        if(v === true) return true;
        if(v === false) return false;
        var s = String(v).trim().toLowerCase();
        if(s === '1' || s === 'true' || s === 'locked' || s === 'lock') return true;
        if(s === '0' || s === 'false' || s === 'unlocked' || s === 'unlock') return false;
      }
    }catch(e){}
    return null;
  }
  function triggerAutoUnlock(force, why){
    try{
      if(!AUT.u || !S.bleEnabled || S.mode !== 'active' || S.phase !== 'authenticated') return false;
      var now = Date.now();
      if(!force && S.doorLocked === false){
        var dlFresh = S.doorLockedAt && (now - S.doorLockedAt < 15000);
        if(dlFresh) return false;
      }
      if(S.autoUnlockAt && now - S.autoUnlockAt < 3500) return false;
      S.unlocked = true;
      S.autoUnlockAt = now;
      S.autoUnlockN = (S.autoUnlockN || 0) + 1;
      S.autoUnlockWhy = why || 'auth';
      setTimeout(function(){
        if(S.mode === 'active' && S.bleEnabled && S.phase === 'authenticated' && AUT.u){
          cmd('unlock');
          toastMsg('已靠近车辆，自动解锁');
        }
      }, 600);
      return true;
    }catch(eA){ return false; }
  }
  function doLeaveLock(viaCloud){
    if(!autoLockReady()) return false;
    S.weakAt = 0; S.leaveAt = 0; S.leaveLocked = true; S.unlocked = false; S.autoAway = true;
    if(!viaCloud){
      cmd('lock');
      toastMsg('已离开车辆，自动闭锁');
      return true;
    }
    var ok = false;
    try{ ok = (typeof window.__xrCloudLock === 'function') ? window.__xrCloudLock() : false; }catch(eCL){ ok = false; }
    if(ok){ toastMsg('已离开车辆，自动闭锁'); return true; }
    try{ toastMsg('已离开车辆 · 自动闭锁未发出，请手动锁车'); }catch(eTL){}
    return false;
  }
  function evalLeaveTick(now){
    try{
      if(!S.bleEnabled || S.mode !== 'active' || !S.injected || S.injectMsg || S.badGatt){
        S.weakAt = 0; S.leaveAt = 0; return;
      }
      now = now || Date.now();
      if(S.phase === 'authenticated'){
        var r = Number(S.rssi) || 0;
        if(r && r < LEAVE_RSSI_ON){
          if(!S.autoAway) S.autoAway = true;
          if(AUT.l){
            if(!S.weakAt) S.weakAt = now;
            else if(!S.leaveLocked && now - S.weakAt >= LEAVE_HOLD_MS){ doLeaveLock(false); return; }
          }
        } else if(r && r >= LEAVE_RSSI_OFF){
          S.weakAt = 0; S.leaveAt = 0;
          if(S.leaveLocked) S.leaveLocked = false;
          if(S.autoAway){
            S.autoAway = false;
            if(AUT.u) triggerAutoUnlock(false, 'approach');
          }
        }
        /* 回连成功：给新链路 15 秒拿 RSSI；一直拿不到就按“已回到车边”取消待闭锁，避免误锁 */
        if(S.leaveAt && now - S.leaveAt >= LEAVE_LOST_MS + 7000) S.leaveAt = 0;
      } else if(S.leaveAt && AUT.l){
        /* 离线/重连中：离开确认窗口内回连成功会改走上面的分支，不会执行到这里；
           正在 connect/握手说明原生还在尝试回连，给足 18s，只有真的停在 idle 才按 8s 确认 */
        var _p = S.phase;
        var _busyLink = (_p === 'connecting' || _p === 'connected' || _p === 'subscribed' || _p === 'authenticating');
        var _wait = _busyLink ? (LEAVE_LOST_MS + 10000) : LEAVE_LOST_MS;
        if(!S.leaveLocked && now - S.leaveAt >= _wait){ doLeaveLock(true); return; }
      }
    }catch(eLv){}
  }

  /* ---------------- 渲染 ---------------- */

  var PH = {
    idle:{ t:'未连接', c:'', m:'靠近车辆' },
    off:{ t:'蓝牙未开', c:'warn', m:'打开蓝牙' },
    denied:{ t:'无蓝牙权限', c:'warn', m:'去授权' },
    unsupported:{ t:'不支持', c:'warn', m:'不支持' },
    scanning:{ t:'搜索中', c:'', m:'停止搜索' },
    connecting:{ t:'连接中', c:'', m:'连接中…' },
    connected:{ t:'已连接', c:'on', m:'握手中…' },
    subscribed:{ t:'握手中', c:'on', m:'握手中…' },
    authenticating:{ t:'握手中', c:'on', m:'握手中…' },
    authenticated:{ t:'已连接', c:'on', m:'开锁' }
  };

  function render(){
    syncBgState();
    try{ if(window.__xrPlusKeySync) window.__xrPlusKeySync(false); }catch(ePk){}
    var banner = false, bar = 0;

    if(S.mode === 'active'){
      var p = PH[S.phase] || PH.idle;
      var label = p.t;
      if(S.phase === 'scanning') label = S.autoSeek ? '待连接' : (S.addr ? '发现车辆' : '搜索中');
      elPillT.textContent = label;
      elPill.className = 'dkb-pill' + (p.c ? ' ' + p.c : '');
      elKey.textContent = '钥匙已就绪';
      var rssiFresh = !!S.rssi && (!S.lastRssiAt || (Date.now() - S.lastRssiAt < 12000));
      if(rssiFresh) elSig.textContent = '信号 ' + S.rssi + ' dBm' + (S.adv ? ' · 广播中' : '');
      else if(S.phase === 'scanning' && S.autoSeek) elSig.textContent = S.cand ? ('自动寻车 · 近场 ' + S.cand + ' 台') : '自动寻车中…';
      else if(S.phase === 'scanning') elSig.textContent = S.cand ? ('近场 ' + S.cand + ' 台') : ('已扫 ' + S.seen);
      else elSig.textContent = '信号 —';
      var authed = S.phase === 'authenticated';
      bMain.textContent = p.m;
      if(S.phase === 'scanning' && S.autoSeek) bMain.textContent = '取消寻车';
      bMain.className = 'dkb-b dkb-pri' + (authed ? ' ready' : '') + (p.c === 'warn' ? ' warn' : '');
      bMain.disabled = (S.phase === 'connecting' || S.phase === 'subscribed' || S.phase === 'authenticating');
      bLock.disabled = !authed;
      bFind.disabled = !authed;
      bar = rssiFresh ? Math.max(6, Math.min(100, Math.round((S.rssi + 100) * 2)))
          : (S.phase === 'authenticated' ? 100 : (S.phase === 'scanning' ? (S.autoSeek ? 10 : 34) : 0));
      if(S.injectMsg){
        elPillT.textContent = '物料不全'; elPill.className = 'dkb-pill warn';
        elKey.textContent = '待补全'; elSig.textContent = '钥匙字段缺失';
        bMain.textContent = '补全钥匙'; bMain.className = 'dkb-b dkb-pri warn'; bMain.disabled = false;
        bLock.disabled = true; bFind.disabled = true;
        banner = true;
        elBnT.textContent = '本机钥匙物料不完整';
        elBnS.textContent = S.injectMsg;
        bar = 12;
        authed = false;
        S.phase = 'idle';
      } else if(S.detail === 'no-notify' || S.detail === 'notify-failed'){
        elPillT.textContent = '协议不匹配'; elPill.className = 'dkb-pill warn';
        elKey.textContent = '未识别车钥匙通道'; elSig.textContent = '请确认连接的是本车数字钥匙';
        bMain.textContent = '重新搜索'; bMain.className = 'dkb-b dkb-pri warn'; bMain.disabled = false;
        bLock.disabled = true; bFind.disabled = true;
        banner = true;
        elBnT.textContent = S.detail === 'no-notify' ? '已连上 BLE 设备，但没有吉利数字钥匙通知特征' : '数字钥匙通知订阅失败';
        elBnS.textContent = '可能连到了其他蓝牙设备、钥匙盒，或车端尚未进入数字钥匙模式。请把手机贴近车门把手后重新搜索；仍失败就重新同步钥匙凭证。';
        bar = 12;
        authed = false;
        S.phase = 'idle';
      } else if(S.authErr || S.detail === 'auth-timeout' || (S.detail && S.detail.indexOf('auth-err') === 0)){
        var isTimeout = S.detail === 'auth-timeout' || (!S.authErr && S.message && S.message.indexOf('超时') >= 0);
        var authCode = String(S.authErr || (isTimeout ? 'timeout' : S.detail) || '').replace(/^auth-err-/, '');
        var authText = S.authMsg || S.message || (isTimeout ? '车端未在规定时间内返回认证结果' : '车端拒绝认证');
        elPillT.textContent = isTimeout ? '握手超时' : '握手失败'; elPill.className = 'dkb-pill warn';
        elKey.textContent = authCode ? ('错误码 ' + authCode) : '认证未通过'; elSig.textContent = '请贴近车门把手后重试';
        bMain.textContent = '重新搜索'; bMain.className = 'dkb-b dkb-pri warn'; bMain.disabled = false;
        bLock.disabled = true; bFind.disabled = true;
        banner = true;
        elBnT.textContent = (isTimeout ? '握手超时' : '车端拒绝握手') + (authCode ? '（' + authCode + '）' : '');
        var _dict = codeText(authCode);
        elBnS.textContent = (authCode ? ('错误码 ' + authCode + '：' + (_dict || '未收录') + '。') : '')
          + authText + '。可先贴近车门把手重试；连续失败时重新同步钥匙凭证，并确认没有同时用实体钥匙或另一台手机占用蓝牙钥匙连接。';
        bar = 12;
        authed = false;
        S.phase = 'idle';
      }
    } else {
      bLock.disabled = true; bFind.disabled = true;
      bMain.className = 'dkb-b dkb-pri';
      bMain.disabled = false;
      if(S.mode === 'nologin'){
        elPillT.textContent = '未登录'; elPill.className = 'dkb-pill';
        elKey.textContent = '未登录'; elSig.textContent = '信号 —';
        bMain.textContent = '去登录';
      } else if(S.mode === 'syncfail'){
        elPillT.textContent = '待同步'; elPill.className = 'dkb-pill warn';
        elKey.textContent = '钥匙通道未就绪'; elSig.textContent = '账号已登录 · 点击重试同步';
        bMain.textContent = '同步钥匙'; bMain.className = 'dkb-b dkb-pri warn';
      } else if(S.mode === 'nokey'){
        elPillT.textContent = S.actFailMsg ? '激活未完成' : '未绑定';
        elPill.className = S.actFailMsg ? 'dkb-pill warn' : 'dkb-pill';
        elKey.textContent = S.actFailMsg ? '激活未成功' : '云端无记录';
        elSig.textContent = S.actFailMsg ? '点下方原因查看详情' : '信号 —';
        bMain.textContent = '激活钥匙'; bMain.className = 'dkb-b dkb-pri warn';
        if(S.actFailMsg){
          banner = true;
          elBnT.textContent = '上次激活失败原因';
          elBnS.textContent = String(S.actFailMsg) + '（完整云端返回码请查看「智能诊断」运行轨迹）';
        }
      } else if(S.mode === 'cloud'){
        elPillT.textContent = S.actFailMsg ? '同步未完成' : '待激活'; elPill.className = 'dkb-pill warn';
        elKey.textContent = S.actFailMsg ? '下载未完成' : '云端待下载';
        elSig.textContent = S.actFailMsg ? '可点右侧重试' : ('绑定 ' + maskDev(S.cloud.bindDevice));
        bMain.textContent = S.actFailMsg ? '重试下载' : '一键下载'; bMain.className = 'dkb-b dkb-pri ready';
        banner = true;
        if(S.actFailMsg){
          elBnT.textContent = '上次同步失败原因';
          elBnS.textContent = String(S.actFailMsg);
        } else {
          elBnT.textContent = '检测到云端车主钥匙';
          elBnS.textContent = '点击一键激活并下载至本机';
        }
      } else if(S.mode === 'busy'){
        elPillT.textContent = S.dl ? '下载中' : (S.act ? '激活中' : '检测中');
        elPill.className = 'dkb-pill on';
        elKey.textContent = S.dl ? '同步钥匙' : (S.act ? '申请凭证' : '读取云端');
        elSig.textContent = S.msg || '请稍候';
        bMain.textContent = '处理中…'; bMain.disabled = true;
        banner = S.dl || S.act;
        if(banner){
          elBnT.textContent = S.dl ? '正在下载云端车主钥匙' : '正在申请证书并创建钥匙';
          elBnS.textContent = (S.msg || '请保持网络畅通') + '（若车辆休眠，建议在车旁操作）';
        }
        bar = S.dlBar || 45;
      } else {
        elPillT.textContent = '检测中'; elPill.className = 'dkb-pill';
        elKey.textContent = '读取中'; elSig.textContent = '信号 —';
        bMain.textContent = '…'; bMain.disabled = true;
        bar = 18;
      }
    }

    elVin.textContent = vinTail() ? ('VIN · ' + vinTail()) : 'VIN —';
    elBn.className = 'dkb-bn' + (banner ? ' on' : '');
    elBar.style.width = bar + '%';
    card.classList.toggle('busy', S.mode === 'busy' || (S.phase === 'scanning' && !S.autoSeek)
        || S.phase === 'connecting' || S.phase === 'subscribed' || S.phase === 'authenticating');
  }

  /* ---------------- BLE 事件 ---------------- */

  /* 原生通道（SncNearbyBleChannel）用的是 Flutter 事件名，这里翻译成 WebView 侧协议 */
  function normEvent(e){
    if(!e || !e.type) return e;
    var t = e.type;
    if(t === 'connectionState'){
      var st = e.state || e.phase || '';
      if(!st && typeof e.status === 'number'){
        var C = {0:'idle',1:'scanning',2:'connecting',3:'connected',4:'subscribed',5:'authenticating',6:'authenticated'};
        st = C[e.status] || '';
      }
      return { type:'state', state:st, detail:(e.detail || ''), message:(e.message || ''), err:(e.err !== undefined ? e.err : 0), mtu:(e.mtu || 0), hex:(e.hex || ''), frame:(e.frame || '') };
    }
    if(t === 'scanSummary'){
      return { type:'scan', seen:(e.seen || 0), candidates:(e.candidates || 0), matched:(e.matched || 0) };
    }
    if(t === 'scanResult'){
      var d = e.device, addr = '', name = '', rssi = 0, mv = false, lk = false;
      if(typeof d === 'string'){
        addr = d;
      } else if(d && typeof d === 'object'){
        addr = d.address || d.mac || '';
        name = d.name || '';
        rssi = Number(d.rssi) || 0;
        mv = !!d.matchedVin;
        lk = !!d.likely;
      }
      if(!addr) addr = e.address || e.mac || '';
      if(!name) name = e.name || '';
      if(!rssi) rssi = Number(e.rssi) || 0;
      if(!mv) mv = !!e.matchedVin;
      if(!lk) lk = !!e.likely;
      return { type:'device', address:addr, name:name, rssi:rssi, matchedVin:mv, likely:lk };
    }
    if(t === 'vehicleStatus') return { type:'status', status:(e.status && typeof e.status === 'object') ? e.status : e };
    return e;
  }

  function applyEvent(e){
    if(!e || !e.type) return;
    e = normEvent(e);
    if(!e || !e.type) return;
    if(e.type === 'natLog'){
      var lm = String(e.msg || '');
      if(lm){
        if(!S.natLogs) S.natLogs = [];
        S.natLogs.push(lm);
        if(S.natLogs.length > 20) S.natLogs.shift();
        if(lm.indexOf('SysBleAdvertise onStartSuccess') >= 0){
          S.adv = true; S.advReal = 'running'; S.advMsg = 'onStartSuccess'; S.advN = (S.advN || 0) + 1; S.advAt = Date.now();
        } else if(lm.indexOf('SysBleAdvertise ') >= 0){
          S.adv = false; S.advReal = 'failed'; S.advMsg = lm; S.advAt = Date.now();
        } else if(lm.indexOf('DK1.5 PE <- 0501') >= 0){
          S.pe0501 = lm;
          try{ if(api() && api().dk) api().dk('evt', JSON.stringify({type:'natLog', msg:lm})); }catch(eL0){}
        } else if(lm.indexOf('DK1.5 auto cycle_fire') >= 0){
          S.cfAt = Date.now(); S.cfN = (S.cfN || 0) + 1; S.cfWhy = 'auth-native';
          try{ if(api() && api().dk) api().dk('evt', JSON.stringify({type:'natLog', msg:lm})); }catch(eL1){}
        } else if(lm.indexOf('DK1.5 CtrlResult <- 0101') >= 0){
          S.cfAck = lm; S.cfAckAt = Date.now();
          try{ if(api() && api().dk) api().dk('evt', JSON.stringify({type:'natLog', msg:lm})); }catch(eL2){}
        }
        render();
        if(diagShown) try{ runDiag(false); }catch(eN){}
      }
      return;
    }
    if(e.type === 'callResult'){
      var cm = String(e.method || ''), cd = e.data;
      if(cm === 'startAdvertise'){
        var okAdv = !!(e.ok && cd === true);
        S.adv = okAdv; S.advReal = okAdv ? 'running' : 'failed';
        S.advMsg = e.error || (okAdv ? 'onStartSuccess' : 'onStartFailure/超时');
        if(okAdv) S.advN = (S.advN || 0) + 1;
        S.advAt = Date.now();
      } else if(cm === 'peCommand'){
        var dPe = (cd && typeof cd === 'object') ? cd : {};
        S.peDone = true;
        S.peAck = !!(e.ok && dPe.ok !== false && cd !== false);
        S.peMsg = dPe.message || dPe.msg || e.error || (S.peAck ? '车端已确认' : '车端拒绝/超时');
        S.peAt = Date.now();
      } else if(cm === 'readRssi'){
        var rv = Number(cd);
        if(!isNaN(rv) && rv < 0 && rv > -120){
          S.rssi = rv; S.lastRssiAt = Date.now(); S.lastEvtAt = Date.now(); S.rssiFailN = 0;
        } else if(S.phase === 'authenticated'){
          /* b1401 · readRssi 连续拿不到值（原生 GATT 已断但没回连接状态事件）：按断链处理，
             既触发离开确认，也把状态机拉回 idle 走正常回连/扫描，避免假“已连接”卡死 */
          S.rssiFailN = (S.rssiFailN || 0) + 1;
          if(S.rssiFailN >= 3){
            S.rssiFailN = 0;
            try{ ble('disconnect'); }catch(eRD){}
            S.phase = 'idle'; S.linkAlive = false; S.detail = 'link-lost';
            S.message = '蓝牙链路已静默，正在自动回连'; S.lastBleEvent = 'link-lost';
            S.rssi = 0; S.weakAt = 0; S.unlocked = false; S.autoAway = false; S.autoUnlockAt = 0; S.doorLocked = null; S.lastEvtAt = 0; S.lastRssiAt = 0;
            resetReconnWindow(Date.now()); S.rcTries = 0; S.rcNextAt = 0;
            markLinkLostDeparture();
            scheduleReconnect('link-lost');
          }
        }
        evalLeaveTick(Date.now());
      } else if(cm === 'command' || cm === 'sendControlCmd'){
        var dCmd = (cd && typeof cd === 'object') ? cd : {};
        var actC = dCmd.action || '';
        var msgC = dCmd.message || dCmd.msg || e.error || (dCmd.ok === false ? '失败' : '已响应');
        if(msgC !== 'auto_cycle_fire' && msgC !== 'auto_cycle_fire_busy' && actC !== 'cycle_fire_auto'){
          S.lastCmdRes = (actC ? (actC + ': ') : '') + (dCmd.ok === false ? '失败 ' : '成功 ') + msgC;
          if(actC === 'cycle_fire') toastMsg('cycle_fire 车端回执：' + msgC);
          if(e.ok !== false && (actC === 'lock' || actC === 'unlock') && dCmd && dCmd.ok !== false){ S.doorLocked = (actC === 'lock'); S.doorLockedAt = Date.now(); }
          if(actC === 'unlock' && dCmd.ok !== false){
            setTimeout(function(){ cfArm('after-unlock', true); }, 500);
          }
        }
      }
      render();
      if(diagShown) try{ runDiag(false); }catch(eC){}
      return;
    }
    try{
      if(api() && api().dk){
        var evOut = {type:e.type, state:e.state||'', detail:e.detail||'', err:(e.err||0), message:e.message||'', addr:e.address||'', rssi:e.rssi||'', matchedVin:!!e.matchedVin, likely:!!e.likely};
        if(e.type === 'status' && e.status && typeof e.status === 'object'){
          var pe0 = e.status.blePeStatus || {};
          var bs0 = e.status.basicVehicleStatus || {};
          var ds0 = e.status.drivingSafetyStatus || {};
          evOut.pe = { cm:pe0.carMode, acc:pe0.accStatus, pe:pe0.peStatus, ps:pe0.psStatus, eng:bs0.engineStatus, dl:ds0.doorLockStatusDriver, dop:ds0.doorOpenStatusDriver };
        }
        api().dk('evt', JSON.stringify(evOut));
      }
    }catch(ex){}
    if(S.mode !== 'active' && !S.injected){
      /* 钥匙未激活/未注入时也把扫描统计与候选信息更新给智能诊断页（只统计，绝不自动 connect） */
      if(e.type === 'scan'){
        S.seen = e.seen || 0; S.cand = e.candidates || 0;
        S.matched = e.matched || 0; S.reportAt = Date.now();
        if(diagShown){ render(); }
        return;
      }
      if(e.type === 'device'){
        if(e.address && isBadAddr(e.address)) return;
        var sc0 = e.matchedVin ? 2 : (e.likely ? 1 : 0);
        var er0 = e.rssi || 0;
        S.devAll = (S.devAll || 0) + 1;
        if(sc0 > 0){
          S.candScore = Math.max(S.candScore || 0, sc0);
          S.devEvt = (S.devEvt || 0) + 1;
          if(e.matchedVin) S.hitN = (S.hitN || 0) + 1;
        }
        if(!S.bestAddr || sc0 > (S.bestScore || 0) || (sc0 === (S.bestScore || 0) && er0 > (S.bestRssi || -999))){
          S.bestScore = sc0; S.bestAddr = e.address || S.bestAddr;
          S.bestName = e.name || S.bestName; S.bestRssi = er0;
        }
        if(S.bestAddr){ S.addr = S.bestAddr; S.rssi = S.bestRssi; S.lastEvtAt = Date.now(); }
        S.lastBleEvent = 'scanning (diagnostic only)';
        if(diagShown){ render(); try{ runDiag(false); }catch(eDG0){} }
        return;
      }
      return;
    }
    if(e.type === 'state'){
      var st = e.state || 'idle';
      var incomingDetail = e.detail || '';
      var errHex = '';
      if(e.err !== undefined && e.err !== null && e.err !== '' && Number(e.err) !== 0){
        var en = Number(e.err);
        errHex = (!isNaN(en) && en > 0) ? ('0x' + en.toString(16).toUpperCase()) : String(e.err);
      }
      if(incomingDetail && (incomingDetail.indexOf('auth-err') === 0 || incomingDetail === 'dk15-auth-failed')){
        var authTag = errHex ? (incomingDetail + '/' + errHex) : incomingDetail;
        S.authErr = authTag;
        S.authMsg = e.message || (incomingDetail === 'dk15-auth-failed' ? ('车端拒绝 DK1.5 握手' + (errHex ? (' (' + errHex + ')') : '')) : '');
        noteCode(authTag, S.authMsg);
      }
      if(st === 'scanning' || st === 'connecting' || st === 'authenticated'){
        S.authErr = ''; S.authMsg = '';
        if(st === 'authenticated') S.dk15AuthFails = 0;
      }
      if(st === 'subscribed' && incomingDetail === 'dk15-auth-failed'){
        S.dk15AuthFails = (S.dk15AuthFails || 0) + 1;
        S.lastBleEvent = st + ' · ' + (S.authErr || incomingDetail);
        S.phase = 'idle'; S.linkAlive = false; S.detail = S.authErr || incomingDetail; S.message = S.authMsg || '';
        S.lastEvtAt = 0; S.autoTried = false;
        try{ ble('stopScan'); ble('disconnect'); }catch(eDf){}
        /* b1156 · DK1.5 握手被拒自愈：立刻拆掉僵死 GATT、强制重注最新物料；连续 2 次被拒自动向云端补拉最新 phoneId/对称密钥 */
        if(S.dk15AuthFails >= 2 && S.logged && hasDk() && (Date.now() - (S.autoResyncAt || 0) > 60000)){
          S.autoResyncAt = Date.now();
          fbInjected = false; S.injected = false; S.injectedDkId = ''; S.injectedSig = '';
          try{ dkc('download'); }catch(eDr){}
          setTimeout(function(){
            injectBundle(true);
            scheduleReconnect('dk15-auth-resync');
          }, 2200);
        } else {
          injectBundle(true);
          scheduleReconnect('dk15-auth-failed');
        }
        render();
        return;
      }
      if(st === 'idle' && S.badGatt && !incomingDetail) incomingDetail = S.detail;
      if(st === 'idle' && !incomingDetail && S.authErr){
        incomingDetail = S.authErr;
        if(!e.message && S.authMsg) e.message = S.authMsg;
      }
      S.lastBleEvent = st + (incomingDetail ? (' · ' + incomingDetail) : '') + (e.message ? (' · ' + e.message) : '');
      /* b1342 · 连上才发现不是车（无通知 / 无广播随机数 / GATT link-err）：把这块“弱候选”设备拉黑 30 分钟。
         只拉黑从未 VIN 匹配、也从未认证成功过的地址，真车机地址永不被拉黑 */
      if((st === 'idle' || st === 'connected') && S.connAddr && incomingDetail
         && /no-notify|notify-failed|no-bqrand|link-err/i.test(incomingDetail)){
        var _caK = String(S.connAddr).toUpperCase();
        var _goodK = '';
        try{ var _lgK = JSON.parse(localStorage.getItem('xr_last_car') || 'null'); _goodK = (_lgK && _lgK.addr) ? String(_lgK.addr).toUpperCase() : ''; }catch(eBk){}
        if(_caK !== _goodK && !(S.strongAddrs && S.strongAddrs[_caK])) markBadAddr(_caK);
      }
      var wasAuthSt = (S.phase === 'authenticated');
      S.phase = st; S.detail = incomingDetail; S.message = e.message || '';
      /* b1401 · 认证链路断掉先记一次“疑似离开”，8 秒内回连并拿到健康 RSSI 就取消，否则自动闭锁 */
      if(st === 'idle' && wasAuthSt) markLinkLostDeparture();
      /* b1107 · P3 可观测：握手耗时、链路 MTU、车端回帧都留一份，诊断页直接看 */
      if(st === 'connecting'){ S.authStartAt = Date.now(); S.connAt = Date.now(); }
      if(e.mtu) S.mtu = e.mtu;
      if(e.hex || e.frame) S.lastFrame = String(e.hex || e.frame).slice(0, 120);
      if(incomingDetail && (incomingDetail.indexOf('auth-err') === 0 || incomingDetail === 'auth-timeout' || incomingDetail === 'link-lost')){
        noteCode(incomingDetail, e.message);
      }
      /* b1111 · 认证前的 GATT/连接失败也要留码，否则“最后错误”一直是空 */
      if(st === 'idle' && (S.connTry || 0) > 0 && incomingDetail && incomingDetail !== 'idle'
         && !/^(scanning|scan|ready|ok|connected)$/i.test(incomingDetail)
         && /(133|-301|gatt|notify|connect|timeout|lost|fail|error|\d{3,})/i.test(incomingDetail)){
        S.connErr = incomingDetail + (e.message ? (' / ' + e.message) : '');
        S.connErrAt = Date.now();
        noteCode(incomingDetail, e.message);
      }
      /* b1096 · 链路状态单独记一份，UI 状态机怎么重置都不影响它 */
      if(st === 'authenticated' || st === 'subscribed' || st === 'connected'
         || st === 'connecting' || st === 'authenticating') S.linkAlive = true;
      else if(st === 'idle') S.linkAlive = false;
      if(st === 'connected' && (incomingDetail === 'no-notify' || incomingDetail === 'notify-failed')){
        S.badGatt = true;
        S.autoSeek = false; S.scanIntent = false; S.addr = ''; S.phase = 'idle';
        try{ ble('stopScan'); }catch(g1){}
        setTimeout(function(){ try{ ble('disconnect'); }catch(g2){} }, 250);
        render();
        return;
      }
      if(st === 'scanning' || st === 'connecting' || st === 'authenticated'){
        S.badGatt = false;
        if(st === 'scanning') S.detail = '';
      }
      var LIVE = { connecting:1, connected:1, subscribed:1, authenticating:1, authenticated:1, scanning:1 };
      if(LIVE[st]){ S.lastEvtAt = Date.now(); }
      else { S.lastEvtAt = 0; S.lastRssiAt = 0; S.rssi = 0; S.addr = ''; S.devName = ''; }
      if(st === 'idle'){ S.autoTried = false; S.unlocked = false; S.weakAt = 0; S.autoAway = false; S.autoUnlockAt = 0; S.doorLocked = null; S.scanIntent = false;
        if(wasAuthSt){ resetReconnWindow(Date.now()); S.rcTries = 0; S.rcNextAt = 0; }
        S.candScore = 0; S.cfAt = 0; S.lastCarMode = 0;
        if(S.peOn){ S.peOn = false;
          peArm(false);
        }
        /* b1106 · 断链后把广播补回来：车端 PE 需要手机一直在广播，掉一次链不能把钥匙一起关掉 */
        if(S.adv){
          setTimeout(function(){
            if(S.mode === 'active' && S.phase !== 'authenticated' && !S.reconnSleep && !reconnWindowExpired()) advArm(false);
          }, 2500);
        }
        if(S.autoSeek){
          S.autoSeek = false; S.seekFail = (S.seekFail || 0) + 1;
          S.seekGap = Math.min(300000, 90000 * Math.pow(2, Math.min(S.seekFail - 1, 2)));
          S.addr = ''; S.autoTried = true;
          try{ ble('stopScan'); }catch(e3){}
        }
        /* b1107 · P2 断链自愈：不是只试一次，按 2/5/10/30/60 秒退避回连 */
        if(S.lastGoodAddr && S.bleEnabled && S.injected && !S.injectMsg && !S.badGatt){
          scheduleReconnect(S.detail || 'idle');
        }
      }
      if(st === 'scanning'){
        S.scanAt = Date.now();
        if(!S.scanIntent){ try{ ble('stopScan'); }catch(e2){} S.phase = 'idle'; render(); return; }
      }
      if(st === 'authenticated'){ S.reconnSleep = false; S.reconnFromAt = 0;
        if(!wasAuthSt){ S.autoAway = false; S.autoUnlockAt = 0; S.unlocked = false; S.doorLocked = null; }
        S.seekFail = 0; S.seekGap = 0; S.autoSeek = false; S.scanIntent = false;
        clearReconnectTimer(); S.rssiFailN = 0; S.weakAt = 0; S.rssi = 0;
        /* b1342 · 用实际连上并认证成功的地址（connAddr 优先）写回并持久化，页面/进程重建后可直接回连 */
        var _goodA = S.connAddr || S.addr || S.lastGoodAddr || '';
        if(_goodA){
          S.lastGoodAddr = String(_goodA).toUpperCase();
          try{ localStorage.setItem('xr_last_car', JSON.stringify({addr:String(_goodA).toUpperCase(), at:Date.now()})); }catch(eSv){}
        }
        S.directTries = 0; S.freshPage = false;
        S.reconnTried = 0;
        S.rcTries = 0; S.rcNextAt = 0; S.rcWhy = '';
        S.authCostMs = S.authStartAt ? (Date.now() - S.authStartAt) : 0;
        S.lastCode = '';
        /* b1117 · 原生 DK1.5 auth ok 时已自动调用 Y0 启动 0x7F99 广播；
           先下发 PE 使能（0x0501=1），1.5s 后再核验广播状态（避免与原生刚拉起的广告冲突重启）再打首次心跳 */
        if(!S.peOn){
          S.peOn = true;
          peArm(true);
        }
        setTimeout(function(){
          if(S.mode === 'active' && S.phase === 'authenticated'){
            advArm(false);
            cfArm('auth-backup', false);
          }
        }, 1500);
        setTimeout(function(){
          if(S.mode === 'active' && S.phase === 'authenticated'){
            linkBeat();
          }
        }, 3000);
      }
      if(st === 'authenticated' && S.message) toastMsg(S.message);
      if(st === 'authenticated' && !wasAuthSt && AUT.u && !S.unlocked){
        triggerAutoUnlock(true, 'auth');
      }
      if(st === 'subscribed' && S.detail && S.detail.indexOf('auth-err') === 0) toastMsg(S.message || '车端拒绝握手');
      render();
      return;
    }
    if(e.type === 'status'){
      /* b1123 · 车端状态帧：只要 carMode/accStatus/psStatus/peStatus/主驾门 任一变化，立刻补发一次 DK1.5 cycle_fire（3s 防抖），彻底覆盖熄火未开门/二次启动场景 */
      if(e.status && typeof e.status === 'object'){
        S.vs = e.status; S.vsAt = Date.now(); S.vsN = (S.vsN || 0) + 1;
        var dlNow = readDoorLocked(e.status);
        if(dlNow !== null){ S.doorLocked = dlNow; S.doorLockedAt = Date.now(); }
        var peS = e.status.blePeStatus || {};
        var dsS = e.status.drivingSafetyStatus || {};
        var sig = [peS.carMode, peS.accStatus, peS.peStatus, peS.psStatus, dsS.doorOpenStatusDriver].join(',');
        if(S.lastPeSig !== undefined && S.lastPeSig !== sig){
          setTimeout(function(){ cfArm('status-chg', true); }, 250);
        }
        S.lastPeSig = sig;
        render();
      }
      return;
    }
    if(e.type === 'scan'){
      /* 原生 seen/candidates 是本次扫描会话内的累计快照（约每 3s 一帧），
         逐帧相加会把广播数虚高；这里只取最新一帧 */
      S.seen = e.seen || 0; S.cand = e.candidates || 0;
      S.matched = e.matched || 0; S.reportAt = Date.now();
      render(); return;
    }
    if(e.type === 'device'){
      /* b1342 · 黑名单里的干扰设备（30 分钟内反复拒连/无通知的弱候选）直接忽略，不参与候选与显示 */
      if(isBadAddr(e.address)) return;
      /* b1107 · P2 VIN 尾匹配优先：原生给了 matchedVin 就信它，弱候选不许顶掉强候选 */
      var score = e.matchedVin ? 2 : (e.likely ? 1 : 0);
      if(score > 0 && e.address) S.strongAddrs[String(e.address).toUpperCase()] = 1;
      var er = e.rssi || 0;
      S.devAll = (S.devAll || 0) + 1;
      /* b1113 · 无论是否通过严格 VIN/DK15 放行，都保留信号最强的 Geely 候选。
         旧逻辑在 score=0 时直接丢弃地址，导致“粗匹配有值、设备事件/候选为0、GATT 不发起”。
         自动连接仍只在强匹配时触发；弱候选交给“强制连接”按钮，避免误连其它 Geely 设备。 */
      var better = !S.bestAddr || score > (S.bestScore || 0)
        || (score === (S.bestScore || 0) && er > (S.bestRssi || -999));
      if(better){
        S.bestScore = score;
        S.bestAddr = e.address || S.bestAddr;
        S.bestName = e.name || S.bestName;
        S.bestRssi = er;
      }
      if(score > 0){
        S.candScore = Math.max(S.candScore || 0, score);
        S.devEvt = (S.devEvt || 0) + 1;
        if(e.matchedVin) S.hitN = (S.hitN || 0) + 1;
      }
      /* 地址/名称/信号始终跟随当前最强候选（含未过 VIN 校验的弱候选），供主按钮与手动强制连接使用 */
      if(S.bestAddr){
        S.addr = S.bestAddr;
        S.devName = S.bestName;
        S.rssi = S.bestRssi;
        S.lastEvtAt = Date.now();
        if(S.bestRssi) S.lastRssiAt = Date.now();
      }
      if(score > 0 && S.phase === 'scanning' && !S.autoTried){
        S.autoTried = true;
        if(!S.reconnSleep && !reconnWindowExpired()) connect(S.addr);
        else {
          S.autoSeek = false; S.scanIntent = false;
          try{ ble('stopScan'); }catch(eSC){}
          S.phase = 'idle';
        }
      }
      render();
      return;
    }
    if(e.type === 'rssi'){
      if(e.rssi){ S.rssi = e.rssi; S.lastRssiAt = Date.now(); S.lastEvtAt = Date.now(); }
      evalLeaveTick(Date.now());
      render();
      return;
    }
  }

  /* ---------------- 交互 ---------------- */

  bMain.onclick = function(){
    if(window.__licGateBle && !window.__licGateBle()) return;
    if(S.mode === 'nologin'){
      var stNow = dkc('state');
      if((stNow && stNow.hasToken) || isAppLogged()){
        refreshCloud();
        if(!(stNow && stNow.hasToken)){
          try{ if(typeof refresh === 'function') refresh(); }catch(eRf0){}
          toastMsg('正在同步钥匙状态…');
        }
        return;
      }
      if(typeof openSetup === 'function'){ openSetup(); return; }
      var su = document.getElementById('setup');
      if(su){ su.style.display = 'flex'; return; }
      var lb = document.getElementById('loginBtn');
      if(lb){ lb.click(); return; }
      toastMsg('请先在登录页登录车主账号');
      return;
    }
    if(S.mode === 'syncfail'){
      try{ if(typeof refresh === 'function') refresh(); }catch(eRf1){}
      refreshCloud();
      if(S.mode === 'syncfail') toastMsg('正在重新同步钥匙通道，若仍未就绪请到「我的」页重新登录');
      return;
    }
    if(S.mode === 'nokey'){ startActivate(); return; }
    if(S.mode === 'cloud'){ startDownload(); return; }
    if(S.mode === 'busy') return;
    if(S.mode !== 'active') return;
    if(S.injectMsg){ startDownload(); return; }
    var p = S.phase;
    if(p === 'authenticated'){ cmd('unlock'); return; }
    /* b1403 · 主按钮空闲时点按 = 手动唤醒：重置 5 分钟重连窗口 */
    wakeReconnWindow('main');
    if(p === 'scanning'){ ble('stopScan'); S.phase = 'idle'; S.scanIntent = false; render(); return; }
    if(p === 'connecting' || p === 'subscribed' || p === 'authenticating') return;
    /* b1342 · 只有 VIN 匹配候选 / 已缓存的车机地址才允许一键直连；弱候选（易误连干扰设备）改走扫描 */
    if(S.addr && ((S.bestScore || 0) > 0 || String(S.addr).toUpperCase() === String(S.lastGoodAddr || '').toUpperCase())){ connect(S.addr); return; }
    startScan();
  };
  bLock.onclick = function(){ if(window.__licGateBle && !window.__licGateBle()) return; if(S.mode === 'active') cmd('lock'); };
  bFind.onclick = function(){ if(window.__licGateBle && !window.__licGateBle()) return; if(S.mode === 'active') cmd('find'); };

  /* ---------------- 无感解闭锁 + 手机钥匙设置面板 ---------------- */

  function lsg(k){ try{ return localStorage.getItem(k) || ''; }catch(e){ return ''; } }
  function lss(k, v){ try{ localStorage.setItem(k, v); }catch(e){} }
  var AUT = { u: lsg('dkAutoUnlock') === '1', l: lsg('dkAutoLock') === '1' };
  var diagShown = false;

  var dsheet  = document.getElementById('dkSheet'),
      dsc     = document.getElementById('dkClose'),
      dBadge  = document.getElementById('dkBadge'),
      dVin    = document.getElementById('dkVin'),
      dMsg    = document.getElementById('dkMsg'),
      dOut    = document.getElementById('dkOut'),
      dGo     = document.getElementById('dkGo'),
      swU     = document.getElementById('dkSwUnlock'),
      swL     = document.getElementById('dkSwLock'),
      swM     = document.getElementById('dkSwMaster'),
      rowDiag = document.getElementById('dkDiagRow'),
      rowSync = document.getElementById('dkSyncRow'),
      rowHelp = document.getElementById('dkHelpRow'),
      rowDel  = document.getElementById('dkDelRow'),
      moreBtn = document.getElementById('dkbMore'),
      dbox    = dsheet ? dsheet.querySelector('.dks') : null,
      dBack   = document.getElementById('dkBack');

  function out(html){
    if(!dOut) return;
    if(html){
      var wasSub = dbox && dbox.classList.contains('sub');
      dOut.innerHTML = html; dOut.classList.add('on');
      if(dbox){ dbox.classList.add('sub'); if(!wasSub){ try{ dbox.scrollTop = 0; }catch(e){} } }
    } else {
      dOut.innerHTML = ''; dOut.classList.remove('on');
      if(dbox) dbox.classList.remove('sub');
    }
  }
  function paintToggles(){
    if(swU) swU.setAttribute('aria-pressed', AUT.u ? 'true' : 'false');
    if(swL) swL.setAttribute('aria-pressed', AUT.l ? 'true' : 'false');
    if(swM) swM.setAttribute('aria-pressed', S.bleEnabled ? 'true' : 'false');
  }
  function sheetState(){
    var st = dkc('state') || {};
    var hasKey = !!st.ready || !!S.injected, logged = !!st.hasToken, appLogged = isAppLogged();
    var taskBusy = !!(S.dl || S.act || st.busy);
    if(dGo){ dGo.disabled = false; dGo.style.opacity = '1'; }
    if(logged && (S.mode === 'nologin' || S.mode === 'syncfail')){
      S.logged = true;
      setTimeout(function(){ if(!S.dl && !S.act && (S.mode === 'nologin' || S.mode === 'syncfail')) refreshCloud(); }, 0);
    }
    var authed = (S.phase === 'authenticated');
    if(dBadge){
      if(taskBusy){ dBadge.textContent = S.act ? '激活中' : '下载中'; dBadge.className = 'dks-badge on'; }
      else if(authed){ dBadge.textContent = '已连接车辆'; dBadge.className = 'dks-badge on'; }
      else if(hasKey){ dBadge.textContent = '已就绪'; dBadge.className = 'dks-badge on'; }
      else if(!logged && appLogged){ dBadge.textContent = '待同步'; dBadge.className = 'dks-badge warn'; }
      else if(!logged){ dBadge.textContent = '未登录'; dBadge.className = 'dks-badge'; }
      else if(S.actFailMsg){ dBadge.textContent = '同步未完成'; dBadge.className = 'dks-badge warn'; }
      else if(S.cloud.count > 0){ dBadge.textContent = '待激活'; dBadge.className = 'dks-badge warn'; }
      else { dBadge.textContent = '未绑定'; dBadge.className = 'dks-badge'; }
    }
    if(dVin) dVin.textContent = vinTail() ? ('VIN · ' + vinTail()) : 'VIN —';
    if(dMsg){
      if(taskBusy) dMsg.textContent = (st.msg || S.msg || '正在同步钥匙到本机') + '（车辆休眠时请靠近车辆）';
      else if(authed) dMsg.textContent = '已建立加密连接' + (S.rssi ? ('（' + S.rssi + ' dBm）') : '') + ' · 靠近解闭锁与踩刹车直启可用';
      else if(hasKey) dMsg.textContent = '本机钥匙已就绪（离线可用）· 靠近车辆自动连接';
      else if(!logged && appLogged) dMsg.textContent = '账号已登录，蓝牙钥匙通道尚未同步，点下方按钮重试。';
      else if(!logged) dMsg.textContent = '请先登录车主账号，再激活手机钥匙。';
      else if(S.actFailMsg) dMsg.textContent = '上次同步未完成：' + S.actFailMsg;
      else if(S.cloud.count > 0) dMsg.textContent = '检测到云端车主钥匙，点下方按钮同步到本机。';
      else dMsg.textContent = '云端还没有车主钥匙，可先创建一把蓝牙钥匙。';
    }
    if(dGo){
      dGo.hidden = hasKey && !taskBusy;
      dGo.className = 'dks-go';
      if(taskBusy){ dGo.textContent = '正在同步钥匙，请稍候…'; dGo.disabled = true; dGo.style.opacity = '0.6'; }
      else if(!logged && appLogged) dGo.textContent = '同步钥匙状态';
      else if(!logged) dGo.textContent = '去登录';
      else if(!hasKey && (S.cloud.count > 0 || S.mode === 'cloud')) dGo.textContent = S.actFailMsg ? '重试下载至本机' : '一键激活并下载至本机';
      else dGo.textContent = S.actFailMsg ? '重试激活钥匙' : '一键激活钥匙';
    }
    paintToggles();
  }
  function openSheet(){
    if(!dsheet) return;
    dsheet.classList.remove('off');
    var dbx = dsheet.querySelector('.dks');
    if(dbx){ try{ dbx.scrollTop = 0; }catch(e){} }
    sheetState(); out('');
    diagShown = false;
  }
  function closeSheet(){
    if(dsheet) dsheet.classList.add('off');
    diagShown = false;
    if(!S.injected) refreshCloud();
  }

  var DIAG_ICONS = {
    ok: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.6l4.3 4.3L19 7.2"/></svg>',
    warn: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="8.4"/><path d="M12 7.7v4.8"/><circle cx="12" cy="16.3" r=".9" fill="currentColor" stroke="none"/></svg>',
    bad: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="8.4"/><path d="M12 7.7v4.8"/><circle cx="12" cy="16.3" r=".9" fill="currentColor" stroke="none"/></svg>',
    info: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="8.4"/><path d="M12 11v5"/><circle cx="12" cy="7.8" r=".9" fill="currentColor" stroke="none"/></svg>'
  };
  function dTrue(v){ return v === true || v === 1 || v === 'true'; }
  function permName(p){
    return String(p || '').replace('android.permission.', '')
      .replace('BLUETOOTH_SCAN', '蓝牙扫描').replace('BLUETOOTH_CONNECT', '蓝牙连接')
      .replace('BLUETOOTH_ADVERTISE', '蓝牙广播(PEPS)')
      .replace('ACCESS_FINE_LOCATION', '精确位置').replace('ACCESS_COARSE_LOCATION', '粗略位置')
      .replace('ACCESS_BACKGROUND_LOCATION', '后台位置');
  }
  function diagRow(state, title, sub, right){
    var ic = DIAG_ICONS[state] || DIAG_ICONS.info;
    var rh = '';
    if(right){
      if(right.set) rh = '<button type="button" class="dk-act ' + (right.cls || '') + '" data-set="' + right.set + '">' + right.text + '</button>';
      else if(right.act) rh = '<button type="button" class="dk-act ' + (right.cls || '') + '" data-act="' + right.act + '">' + right.text + '</button>';
      else rh = '<span class="dk-st ' + state + '">' + right.text + '</span>';
    }
    return '<div class="dk-item ' + state + '"><span class="dk-ic">' + ic + '</span>'
      + '<div class="dk-body"><b>' + title + '</b>' + (sub ? '<s>' + sub + '</s>' : '') + '</div>'
      + rh + '</div>';
  }

  /* b1129 · 精简智能诊断：6 项核心车主状态一眼看清，底层工程详情与调试按钮收进可折叠高级区 */
  function runDiag(busy){
    diagShown = true;
    var st = dkc('state') || {};
    var dgRaw = bleJson('diagnose');
    var dg = {};
    if(dgRaw){
      if(dgRaw.data && typeof dgRaw.data === 'object') dg = dgRaw.data;
      else if(typeof dgRaw === 'object' && dgRaw.ok !== false) dg = dgRaw;
    }
    var bs = bleJson('status') || {}, bsd = bs.data || bs;
    var capRaw = bleJson('capabilities');
    var cap = {};
    if(capRaw){
      if(capRaw.data && typeof capRaw.data === 'object') cap = capRaw.data;
      else if(typeof capRaw === 'object' && capRaw.ok !== false) cap = capRaw;
    }
    S.ver = cap;
    var miss = Array.isArray(dg.missingPermissions) ? dg.missingPermissions : [];

    var badN = 0, warnN = 0;
    function addRow(state, title, sub, right){
      if(state === 'bad') badN++;
      else if(state === 'warn') warnN++;
      return diagRow(state, title, sub, right);
    }

    /* ---- 核心必选项（4 条） ---- */
    var g1 = '';
    var localDk = !!(bsd && bsd.isDk15);
    var hasKey = !!(st.key || dg.hasLocalKey || localDk), keyReady = !!st.ready || localDk;
    var dkv = cap.dkVersion || (localDk ? 'DK1.5' : '数字钥匙');
    if(keyReady){
      g1 += addRow('ok', '数字钥匙凭证', dkv + ' 已落地，车库离线可用', { text:'已就绪' });
    } else if(hasKey){
      g1 += addRow('warn', '数字钥匙凭证', '凭证未完成注入，点右侧重新同步', { text:'同步', act:'resync', cls:'warn' });
    } else {
      g1 += addRow('bad', '数字钥匙凭证', '尚未激活，需登录并下载钥匙', { text:'去激活', act:'activate', cls:'bad' });
    }

    var btSup = dg.btSupported === undefined ? true : dTrue(dg.btSupported);
    var btOn = dTrue(dg.btEnabled) || dTrue(bsd.btEnabled);
    var btPerm = dTrue(dg.btPermission);
    if(!btSup){
      g1 += addRow('bad', '蓝牙与附近设备权限', '本机不支持 BLE 蓝牙', { text:'不支持' });
    } else if(!btOn){
      g1 += addRow('bad', '蓝牙与附近设备权限', '系统蓝牙未开启', { text:'去开启', set:'bt', cls:'bad' });
    } else if(!btPerm){
      var missTxt = miss.length ? ('缺少：' + miss.map(permName).join('、')) : '未授予扫描/连接/广播权限';
      g1 += addRow('bad', '蓝牙与附近设备权限', missTxt, { text:'去授权', set:'perm', cls:'bad' });
    } else {
      g1 += addRow('ok', '蓝牙与附近设备权限', '蓝牙已开，扫描/连接/广播权限正常', { text:'正常' });
    }

    var locOn = dTrue(dg.locationEnabled) || dTrue(bsd.locationEnabled);
    var locPerm = dTrue(dg.locationPermission) || dTrue(bsd.locationPermission) || dTrue(bsd.hasPermission);
    var fineMissing = miss.some(function(pp){ return String(pp).indexOf('ACCESS_FINE_LOCATION') >= 0; });
    var coarseOnly = locPerm && fineMissing;
    if(!locOn){
      g1 += addRow('bad', '定位服务与精确位置', '系统定位未开，蓝牙无法扫描车辆', { text:'去开启', set:'location', cls:'bad' });
    } else if(!locPerm){
      g1 += addRow('bad', '定位服务与精确位置', '未授予定位权限，靠近判定不可用', { text:'去授权', set:'locationPerm', cls:'bad' });
    } else if(coarseOnly){
      g1 += addRow('warn', '定位服务与精确位置', '当前仅大致位置，建议升级为精确位置', { text:'升级精确', act:'fineLoc', cls:'warn' });
    } else {
      g1 += addRow('ok', '定位服务与精确位置', '精确位置已开启', { text:'正常' });
    }

    var authed = (S.phase === 'authenticated');
    if(authed){
      var sigStr = S.rssi ? (S.rssi + ' dBm · ') : '';
      var cfStr = (S.cfN || 0) > 0 ? ('自动直启已就绪（' + S.cfN + '次）') : '加密通道已连通';
      g1 += addRow(S.rssi && S.rssi < -86 ? 'warn' : 'ok', '车辆连接与直启', sigStr + cfStr, { text:'已连接' });
    } else if(S.phase === 'connecting' || S.phase === 'authenticating' || S.phase === 'connected' || S.phase === 'subscribed'){
      g1 += addRow('info', '车辆连接与直启', '正在与车端建立加密握手…', { text:'连接中' });
    } else if(S.phase === 'scanning'){
      g1 += addRow('info', '车辆连接与直启', '正在搜索附近车辆蓝牙信号…', { text:'搜索中' });
    } else {
      g1 += addRow('info', '车辆连接与直启', '未连接，靠近车辆后将自动连接', { text:'待靠近' });
    }

    /* ---- 后台无感建议（2 条） ---- */
    var g2 = '';
    if(dTrue(dg.locationAlways)){
      g2 += addRow('ok', '始终允许定位', '后台靠近解锁与离车闭锁可用', { text:'正常' });
    } else {
      g2 += addRow(dg.locationAlways === false ? 'warn' : 'info', '始终允许定位', '改为“始终允许”后，锁屏/后台可无感解闭锁', { text:'去设置', set:'locationAlways', cls: dg.locationAlways === false ? 'warn' : '' });
    }

    var batOk = dTrue(dg.batteryUnrestricted);
    var pwrSave = dTrue(dg.powerSaveMode);
    if(batOk && !pwrSave){
      g2 += addRow('ok', '电池白名单与后台保活', '无电池限制且未开省电模式', { text:'正常' });
    } else if(pwrSave){
      g2 += addRow('warn', '电池白名单与后台保活', '省电模式已开，可能限制后台蓝牙回连', { text:'去关闭', set:'battery', cls:'warn' });
    } else {
      g2 += addRow(dg.batteryUnrestricted === false ? 'warn' : 'info', '电池白名单与后台保活', '建议设为“无限制”并允许自启动，防止锁屏断连', { text:'去放行', set:'battery', cls: dg.batteryUnrestricted === false ? 'warn' : '' });
    }

    /* ---- 汇总条 ---- */
    var sumCls = badN > 0 ? 'bad' : (warnN > 0 ? 'warn' : 'ok');
    var sumTxt = badN > 0
      ? ('发现 ' + badN + ' 项必选异常，请按右侧按钮修复')
      : (warnN > 0
        ? ('基础连接正常，另有 ' + warnN + ' 项无感体验可优化')
        : (authed ? '状态极佳 · 靠近解闭锁与踩刹车直启均已就绪' : '权限与凭证均正常 · 靠近车辆即可自动连接'));

    /* ---- 默认折叠的高级工程详情 ---- */
    var pv = (cap.protocolVersion === undefined || cap.protocolVersion === null) ? '—' : ('v' + cap.protocolVersion);
    var sdkv = cap.sdkVersion || '—';
    var advTxt = (S.advReal === 'running' || (authed && S.adv)) ? ('运行中（' + (S.advN || 0) + '次）') : (S.advReal === 'failed' ? ('失败：' + (S.advMsg || '未知')) : '未启动');
    var peTxt = S.peAck ? '车端已确认' : (S.peAck === false ? ('失败 ' + (S.peMsg || '')) : (S.peMsg || '未下发'));
    var vs = S.vs || null;
    var peSub = (vs && vs.blePeStatus) ? ('carMode=' + vs.blePeStatus.carMode + ' · ps=' + vs.blePeStatus.psStatus + ' · pe=' + vs.blePeStatus.peStatus + '（' + (S.vsN || 0) + '帧）') : '暂无状态帧';
    var kv = function(k, v){ return '<div class="dk-kv"><span>' + k + '</span><b>' + v + '</b></div>'; };
    var advWasOpen = !!(dOut && dOut.querySelector && dOut.querySelector('.dk-adv[open]'));
    var advHtml = '<details class="dk-adv"' + (advWasOpen ? ' open' : '') + '><summary>高级工程详情与调试工具</summary><div class="dk-adv-body">'
      + kv('SDK / 协议', sdkv + ' · ' + pv + ' · ' + dkv)
      + kv('PE 广播 (0x7F99)', advTxt)
      + kv('PE 使能 (0x0501)', peTxt)
      + kv('自动点火授权', (S.cfN || 0) + ' 次' + (S.cfAck ? ' · 已回执' : ''))
      + kv('握手耗时 / 信号', (S.authCostMs ? ((S.authCostMs / 1000).toFixed(1) + 's') : '—') + ' / ' + (S.rssi ? (S.rssi + ' dBm') : '—'))
      + kv('扫描 / 连接尝试', '广播' + (S.seen || 0) + ' · 匹配' + (S.devEvt || 0) + ' · 尝试' + (S.connTry || 0))
      + kv('PEPS 状态帧', peSub)
      + kv('最近错误 / 自愈', (S.lastCode || '无') + ' · 重连 ' + (S.rcTries || 0) + ' 次')
      + '<div class="dk-tools">'
      + '<button type="button" data-act="copyBle">复制诊断信息</button>'
      + '<button type="button" data-act="adv">重建 PE 广播</button>'
      + (authed ? '<button type="button" data-act="cycleFire">手动点火授权</button>' : '')
      + ((!!S.bestAddr && !authed) ? '<button type="button" data-act="forceConn">强制连接最近车</button>' : '')
      + '</div></div></details>';

    var note = '';
    if(S.authErr || S.detail === 'auth-timeout'){
      note = '<div class="dk-note">最近握手未成功：' + (S.authMsg || S.authErr || '超时')
        + '。可贴近主驾门把手重试，或点「重新同步凭证」。</div>';
    }

    var needPerm = !(btOn && btPerm && locOn && locPerm);
    var ctaSet = (!btPerm || !locPerm) ? 'perm' : (!btOn ? 'bt' : 'location');
    var permCta = '';
    if(coarseOnly){
      permCta = '<button type="button" class="dks-go dk-scan" data-act="fineLoc">升级为精确位置</button>';
    } else if(needPerm){
      permCta = '<button type="button" class="dks-go dk-scan" data-set="' + ctaSet + '">'
        + ((!btPerm || !locPerm) ? '一键授权蓝牙与定位' : '去开启蓝牙与定位') + '</button>';
    }

    var scanBtn = '<button type="button" class="dks-go ' + (permCta ? 'ghost ' : '') + 'dk-scan" data-act="scan"'
      + (busy ? ' disabled style="opacity:.6"' : '') + '>'
      + (busy ? '正在扫描附近车辆…' : (authed ? '刷新诊断状态' : '重新扫描并连接')) + '</button>';

    out('<b>智能诊断</b>'
      + '<div class="dk-sum ' + sumCls + '">' + sumTxt + '</div>'
      + '<div class="dk-dg">'
      + '<div class="dk-grp">基础连接</div>' + g1
      + '<div class="dk-grp">后台无感</div>' + g2
      + '</div>' + note + permCta + scanBtn + advHtml);
  }

  /* b1109 · 一键复制蓝牙钥匙诊断（隐私字段全部脱敏，可直接粘贴发我） */
  function redactDiagText(s){
    var t = String(s == null ? '' : s);
    var vin = String((CFG && CFG.vin) || '');
    if(vin.length >= 6) t = t.split(vin).join(maskVin(vin));
    var secVals = [CFG && CFG.token, CFG && CFG.ngToken, CFG && CFG.ngw, CFG && CFG.userId, CFG && CFG.deviceId];
    for(var si0 = 0; si0 < secVals.length; si0++){
      var sv = String(secVals[si0] || '');
      if(sv.length >= 6) t = t.split(sv).join('<mask#' + sv.length + '>');
    }
    t = t.replace(/\b[A-HJ-NPR-Z0-9]{17}\b/g, function(m){ return maskVin(m); });
    t = t.replace(/\b[0-9a-fA-F]{24,}\b/g, function(m){ return '<hex#' + m.length + '>'; });
    t = t.replace(/(dkId|temId|uid|deviceId|bindDeviceId|userId|token|ngToken|vin|VIN)(["']?\s*[:=]\s*["']?)([A-Za-z0-9_\-\.]{4,})/g, function(m, k, sep, v){
      if(k === 'vin' || k === 'VIN') return k + sep + maskVin(v);
      return k + sep + v.slice(0, 2) + '***(' + v.length + ')';
    });
    return t;
  }
  function bleStepsLines(n){
    var sp = {};
    try{ sp = dkc('steps') || {}; }catch(eSl){ sp = {}; }
    var arr = String(sp.text || '').split(/\r?\n/).map(function(x){ return String(x || '').trim(); })
      .filter(function(x){ return !!x; });
    if(!arr.length && sp.msg) arr.push(String(sp.msg));
    return arr.slice(-(n || 12)).map(redactDiagText);
  }
  function diagMeta(){
    var meta = {};
    try{
      if(CFG && CFG.ngMeta) meta = (typeof CFG.ngMeta === 'string') ? (JSON.parse(CFG.ngMeta) || {}) : CFG.ngMeta;
    }catch(eDm){ meta = {}; }
    var out = {
      series: String((CFG && CFG.series) || meta.seriesCode || ''),
      tspPlatform: String((CFG && CFG.tspPlatform) || meta.tspPlatform || ''),
      tspHost: String((CFG && CFG.tspHost) || meta.tspHost || meta.tspDomain || '')
    };
    if((!out.tspPlatform || !out.tspHost || !out.series) && api() && typeof api().vehRaw === 'function'){
      try{
        var raw = api().vehRaw();
        var j = (typeof raw === 'string') ? JSON.parse(raw) : raw;
        var seen = 0;
        (function walk(o, d){
          if(!o || typeof o !== 'object' || d > 6 || seen > 2000 || (out.tspPlatform && out.tspHost && out.series)) return;
          seen++;
          for(var k in o){
            if(!Object.prototype.hasOwnProperty.call(o, k)) continue;
            var v = o[k];
            if(!out.tspPlatform && k === 'tspPlatform' && v != null && v !== '') out.tspPlatform = String(v);
            if(!out.tspHost && (k === 'tspHost' || k === 'tspDomain') && v != null && v !== '') out.tspHost = String(v);
            if(!out.series && k === 'seriesCode' && v != null && v !== '') out.series = String(v);
            if(v && typeof v === 'object') walk(v, d + 1);
          }
        })(j, 0);
      }catch(eDm2){}
    }
    return out;
  }
  function copyBleDiag(){
    var st = dkc('state') || {};
    var cap = S.ver || {};
    var cc = {};
    try{ cc = certChain(); }catch(e0){ cc = {}; }
    var dkId = String(st.dkId || (st.key && st.key.dkId) || '');
    var shortId = dkId ? (dkId.slice(0, 4) + '…' + dkId.slice(-4)) : '—';
    var L = [];
    var bInfo = {};
    try{ bInfo = dkc('bundle') || {}; }catch(eBi){ bInfo = {}; }
    var mId = String(bInfo.mobileId || bInfo.phoneId || '');
    L.push('R星车控 v' + APP_VER);
    L.push('VIN ' + maskVin(CFG.vin) + ' · dkId ' + shortId
      + ' · proto=' + (bInfo.protocol || st.protocol || '—')
      + (mId ? (' · mid=' + mId.slice(0, 6) + '…') : '')
      + (bInfo.savedAt ? (' · ' + bInfo.savedAt) : ''));
    L.push('SDK ' + (cap.sdkVersion || '—')
      + ' · 协议 v' + (cap.protocolVersion === undefined || cap.protocolVersion === null ? '—' : cap.protocolVersion)
      + ' · ' + (cap.dkVersion || (st.isDk15 ? 'DK15' : '—')));
    L.push('阶段 ' + S.phase + (S.detail ? ('/' + S.detail) : '') + ' · 已认证 ' + (S.phase === 'authenticated' ? '是' : '否'));
    L.push('扫描(本轮) 广播' + (S.seen || 0) + ' Geely粗匹配' + (S.matched || 0)
      + ' 设备事件' + (S.devAll || 0) + '(VIN/协议确认' + (S.devEvt || 0) + ') 候选' + (S.cand || 0)
      + ' 最佳分' + (S.bestScore || 0) + '/信号' + (S.bestRssi || 0)
      + ' · 手机广播' + (S.advN || 0) + ' 次'
      + (S.reportAt ? (' · 上报' + Math.round((Date.now() - S.reportAt) / 1000) + 's前') : ''));
    L.push('GATT连接 尝试' + (S.connTry || 0) + (S.connRssi ? (' · RSSI' + S.connRssi) : '')
      + (S.connErr ? (' · 失败 ' + S.connErr) : (S.connTry ? ' · 已发起' : ' · 未发起')));
    var dg2 = {};
    try{ var dg2r = bleJson('diagnose'); dg2 = (dg2r && dg2r.data && typeof dg2r.data === 'object') ? dg2r.data : (dg2r || {}); }catch(eDg){}
    var mPerms = Array.isArray(dg2.missingPermissions) ? dg2.missingPermissions.map(permName) : [];
    L.push('蓝牙权限 btPerm=' + (dg2.btPermission === undefined ? '?' : dg2.btPermission)
      + ' · 缺失=' + (mPerms.length ? mPerms.join(',') : '无'));
    L.push('手机广播实态 ' + (S.advReal || (S.adv ? 'running' : 'off'))
      + (S.advMsg ? ('（' + S.advMsg + '）') : '') + ' · 次数' + (S.advN || 0));
    L.push('PE 使能 ' + (S.peAck === null || S.peAck === undefined ? (S.peMsg || '未收到回执') : (S.peAck ? '车端已确认' : '车端拒绝/超时'))
      + (S.peMsg && S.peAck !== null && S.peAck !== undefined ? ('（' + S.peMsg + '）') : '')
      + (S.pe0501 ? (' · ' + S.pe0501) : ''));
    L.push('自动点火授权(cycle_fire) 已发' + (S.cfN || 0) + '次'
      + (S.cfWhy ? ('(' + S.cfWhy + ')') : '')
      + (S.cfAck ? (' · ' + S.cfAck) : ''));
    if(S.lastCmdRes) L.push('最近指令回执 ' + S.lastCmdRes);
    if(S.natLogs && S.natLogs.length) L.push('原生日志 ' + S.natLogs.slice(-6).join(' | '));
    L.push('握手耗时 ' + (S.authCostMs ? ((S.authCostMs / 1000).toFixed(1) + 's') : '—')
      + ' · RSSI ' + (S.rssi ? (S.rssi + 'dBm') : '—')
      + ' · MTU ' + (S.mtu || '默认'));
    L.push('自愈 重连' + (S.rcTries || 0) + ' 次' + (S.rcWhy ? (' · ' + S.rcWhy) : '')
      + ' · 最后错误 ' + (S.lastCode ? (codeText(S.lastCode) + '(' + S.lastCode + ')') : '无'));
    var bits = [];
    try{ bits = permBits(cc.perm); }catch(e1){ bits = []; }
    L.push('权限位 ' + (cc.perm || '空') + (bits.length ? (' · bit ' + bits.join('、')) : '')
      + ' · 证书链 ' + [cc.step1, cc.step2, cc.step3, cc.step4].map(function(x){ return x ? '1' : '0'; }).join(''));
    if(S.vs){
      var keep = ['peStatus','psStatus','carMode','warnStatus','pepsPowerMode','engineStatus','accStatus','dkValidStatus','doorLockStatusDriver','centralLockingStatus'];
      var kv = [];
      for(var i = 0; i < keep.length; i++){
        var kk = keep[i], vv = S.vs[kk];
        if((vv === undefined || vv === null) && S.vs.blePeStatus) vv = S.vs.blePeStatus[kk];
        if((vv === undefined || vv === null) && S.vs.basicVehicleStatus) vv = S.vs.basicVehicleStatus[kk];
        if((vv === undefined || vv === null) && S.vs.drivingSafetyStatus) vv = S.vs.drivingSafetyStatus[kk];
        if(vv !== undefined && vv !== null) kv.push(kk + '=' + vv);
      }
      L.push('车端状态帧 ' + (S.vsN || 0) + ' 帧' + (kv.length ? (' · ' + kv.join(' ')) : ''));
      if(S.vs.blePeStatus){
        try{ L.push('PEPS子帧 ' + JSON.stringify(S.vs.blePeStatus)); }catch(ePe){}
      }
      if(S.vs.basicVehicleStatus){
        try{ L.push('基础车况 ' + JSON.stringify(S.vs.basicVehicleStatus)); }catch(eBs){}
      }
    }
    var authSt = '';
    try{ authSt = (typeof LIC !== 'undefined' && LIC && LIC.state) || (CFG && CFG.authState) || '—'; }catch(eAs){ authSt = '—'; }
    var licOkNow = false;
    try{ licOkNow = (typeof licIsOk === 'function') ? !!licIsOk() : false; }catch(eLo){ licOkNow = false; }
    L.push('授权 authState=' + authSt + ' · licOk=' + (licOkNow ? '1' : '0')
      + ' · SIM_MODE=' + (typeof SIM_MODE !== 'undefined' && SIM_MODE ? '1' : '0'));
    var dm = diagMeta();
    var devIdNow = String((CFG && CFG.deviceId) || st.deviceId || '');
    L.push('元数据 series=' + (dm.series || '—') + ' · tspPlatform=' + (dm.tspPlatform || '—')
      + ' · tspHost=' + (dm.tspHost || '—') + ' · deviceIdLen=' + devIdNow.length);
    L.push('云端流程 phase=' + (st.phase || '—') + ' · msg=' + redactDiagText(st.msg || '—')
      + ' · hasToken=' + (st.hasToken ? '1' : '0') + ' · hasVin=' + (st.hasVin ? '1' : '0')
      + ' · cert=' + (st.cert ? '1' : '0') + ' · key=' + (st.key ? '1' : '0')
      + ' · ready=' + (st.ready ? '1' : '0') + ' · bind=' + (st.bind || '—')
      + ' · bindOk=' + (st.bindOk ? '1' : '0'));
    var sl = bleStepsLines(12);
    if(sl.length){
      L.push('dk_steps 末尾' + sl.length + '行：');
      for(var si = 0; si < sl.length; si++) L.push('  ' + sl[si]);
    } else {
      L.push('dk_steps：（无步骤日志或读取失败）');
    }
    var txt = L.join('\n');
    var ok = false;
    try{
      var ta = document.createElement('textarea');
      ta.value = txt;
      ta.style.position = 'fixed';
      ta.style.left = '-9999px';
      document.body.appendChild(ta);
      ta.select();
      ta.setSelectionRange(0, txt.length);
      ok = document.execCommand('copy');
      document.body.removeChild(ta);
    }catch(e3){ ok = false; }
    toastMsg(ok ? '诊断信息已复制' : '复制失败，请截图');
  }

  function deepScan(){
    if(S.phase === 'authenticated'){
      try{ bleJson('readRssi'); }catch(eR){}
      runDiag(false);
      toastMsg('已刷新连接与诊断状态');
      return;
    }
    runDiag(true);
    wakeReconnWindow('diag-scan');
    S.autoTried = false; S.seen = 0; S.cand = 0; S.autoSeek = false; S.scanIntent = true;
    S.candScore = 0; S.devAll = 0; S.bestScore = 0; S.bestAddr = ''; S.bestName = ''; S.bestRssi = 0;
    S.badGatt = false; S.detail = ''; S.message = ''; S.authErr = ''; S.authMsg = '';
    try{
      var rs = bleJson('startScan');
      if(rs && rs.ok !== false){ S.phase = 'scanning'; S.scanAt = Date.now(); }
    }catch(e){}
    render();
    setTimeout(function(){ if(diagShown) runDiag(false); }, 4500);
  }

  function resync(){
    if(window.__licGateBle && !window.__licGateBle()) return;
    wakeReconnWindow('resync');
    out('<b>重新同步</b><div class="dk-ln warn"><i></i><span>正在校验钥匙物料：优先云端，失败时自动使用本机 DK1.5…</span></div>');
    fbInjected = false; S.injected = false; S.injectedDkId = ''; S.injectedSig = ''; S.dk15AuthFails = 0;
    if(S.phase !== 'authenticated'){ try{ ble('stopScan'); ble('disconnect'); }catch(eRs){} S.phase = 'idle'; }
    if(hasDk()) dkc('download');
    refreshCloud();
    var n = 0;
    (function tick(){
      n++;
      var s2 = dkc('state') || {};
      if(s2.busy && n < 110){ setTimeout(tick, 800); return; }
      var b = dkc('bundle') || {};
      var extra = s2.phase ? ('［' + s2.phase + '］') : '';
      if(b.ok && b.dkId){
        var inj = bleJson('setDigitalKey', b);
        if(inj && inj.ok === false){
          S.injected = false;
          out('<b>重新同步</b><div class="dk-ln bad"><i></i><span>钥匙已拉取，但注入蓝牙模块失败：' + (inj.error || inj.message || '未知错误') + '</span></div>');
          sheetState(); render();
          return;
        }
        fbInjected = true; S.injected = true; S.injectedDkId = b.dkId || ''; S.injectedVin = b.vin || curAcctVin(); S.injectedSig = bundleSig(b);
        S.authErr = ''; S.authMsg = ''; S.detail = ''; S.message = ''; S.injectMsg = '';
        out('<b>重新同步</b><div class="dk-ln ok"><i></i><span>' + (s2.msg || '已重新拉取') + '，已向 BleKey 注入（' + b.dkId + ' · ' + (b.protocol || 'dk15') + '）</span></div>');
        sheetState(); render();
        return;
      }
      /* 云端没有激活包时检查本机已落地的 DK1.5 物料 */
      if(ensureLocalKey(true)){
        S.injected = true; S.injectedDkId = S.injectedDkId || '';
        S.authErr = ''; S.authMsg = ''; S.detail = ''; S.message = ''; S.injectMsg = '';
        S.cloudNote = '云端无记录 · 已用本机 DK1.5 物料';
        if(S.mode === 'nokey' || S.mode === 'cloud') S.mode = 'active';
        out('<b>重新同步</b><div class="dk-ln ok"><i></i><span>云端没有钥匙记录，已重新注入本机已有 DK1.5 物料，可直接靠近车辆握手。</span></div>');
      } else {
        /* 优先展示云端/证书真实错误 s2.msg，避免被 bundle 固定文案“本机没有钥匙物料”吞掉 */
        var realMsg = String(s2.msg || '').trim();
        var localMsg = String(b.msg || '').trim();
        var msgs = [];
        if(realMsg) msgs.push(realMsg);
        if(localMsg && localMsg !== realMsg) msgs.push('本机：' + localMsg);
        if(!msgs.length) msgs.push('本机物料缺失，请先登录并激活钥匙');
        var sTail = bleStepsLines(6);
        var stepTxt = '';
        for(var si2 = sTail.length - 1; si2 >= 0; si2--){
          if(/FAIL|失败|错误|无|没有|count=0|key-list|cert|HTTP|code=/i.test(sTail[si2])){ stepTxt = sTail[si2]; break; }
        }
        if(!stepTxt && sTail.length) stepTxt = sTail[sTail.length - 1];
        var cloudNo = /云端没有|云端无|没有可用|未开通|未查到|key-list/i.test(realMsg);
        var localMissing = /本机没有钥匙物料|本机物料缺失/.test(localMsg);
        var hintTxt = '';
        if(cloudNo || (!realMsg && localMissing)){
          hintTxt = '重新同步只会拉取云端已有钥匙，不会创建新钥匙；云端未查到钥匙记录，请先点「激活钥匙」创建/绑定；若已在吉利官方 App 开通仍失败，请到智能诊断→高级工程详情点「复制诊断信息」发开发者。';
        } else if(localMissing){
          hintTxt = '本机暂无钥匙物料；若已在中控/吉利官方 App 开通仍失败，请到智能诊断→高级工程详情点「复制诊断信息」发开发者。';
        }
        out('<b>重新同步</b>'
          + '<div class="dk-ln bad"><i></i><span>' + extra + esc(msgs.join('；')) + '</span></div>'
          + (hintTxt ? ('<div class="dk-ln warn"><i></i><span>' + esc(hintTxt) + '</span></div>') : '')
          + (stepTxt ? ('<div class="dk-ln warn"><i></i><span>最近步骤：' + esc(stepTxt) + '</span></div>') : ''));
      }
      sheetState(); render();
    })();
  }
  function showHelp(){
    out('<b>使用说明与常见问题</b>'
      + '<div class="dk-ln ok"><i></i><span>靠近车辆：保持蓝牙开启，点「靠近车辆」，或开启无感解闭锁。</span></div>'
      + '<div class="dk-ln warn"><i></i><span>无感解闭锁依赖后台运行：在系统设置里允许自启动、后台运行与定位。</span></div>'
      + '<div class="dk-ln warn"><i></i><span>握手失败：先把手机贴近车门把手再试；仍失败就点「重新同步钥匙凭证」。</span></div>'
      + '<div class="dk-ln warn"><i></i><span>换手机或重装：先在旧机删除钥匙，再在新机登录激活。</span></div>'
      + '<div class="dk-ln warn"><i></i><span>一把钥匙只授权一台手机，激活可能顶掉同账号旧设备的授权。</span></div>');
  }

  function delKey(){
    var go = function(){
      out('<b>删除钥匙</b><div class="dk-ln warn"><i></i><span>正在注销…</span></div>');
      var r = dkc('delete') || {};
      dkc('wipe');
      S.injected = false;
      S.local = { has:0, cert:1, key:1, dkId:'' };
      setTimeout(function(){
        refreshCloud(); sheetState();
        out('<b>删除钥匙</b><div class="dk-ln ' + (r.ok ? 'ok' : 'warn') + '"><i></i><span>'
          + (r.ok ? '本机钥匙已删除' : ('本机已清除；云端注销返回：' + (r.msg || '失败')))
          + '</span></div>');
      }, 400);
    };
    if(window.confirmSheet) window.confirmSheet('删除钥匙', '删除后本机加密密钥与物料会被清除，需要重新激活才能控车。', '删除', go);
    else if(window.confirm && !window.confirm('删除本机钥匙？')) return;
    else go();
  }

  if(moreBtn) moreBtn.onclick = openSheet;
  if(dsc) dsc.onclick = closeSheet;
  if(dBack) dBack.onclick = function(){ openSheet(); };
  if(dsheet) dsheet.onclick = function(e){ if(e.target === dsheet) closeSheet(); };
  if(swU) swU.onclick = function(){
    AUT.u = !AUT.u; lss('dkAutoUnlock', AUT.u ? '1' : '0'); paintToggles(); S.autoScanAt = 0;
    S.autoAway = false; S.autoUnlockAt = 0;
    if(AUT.u){ wakeReconnWindow('auto-unlock-on'); toastMsg('已开启靠近自动解锁'); }
  };
  if(swL) swL.onclick = function(){
    AUT.l = !AUT.l; lss('dkAutoLock', AUT.l ? '1' : '0'); paintToggles();
    S.weakAt = 0; S.leaveAt = 0; S.leaveLocked = false; S.rssiFailN = 0;
    toastMsg(AUT.l ? '已开启离开自动闭锁' : '已关闭离开自动闭锁');
  };

  /* b1087 蓝牙钥匙总开关：关闭即停扫/停连/停保活；开启前校验权限并引导 */
  function blePermState(){
    var dg = bleJson('diagnose');
    var d = (dg && dg.data && typeof dg.data === 'object') ? dg.data : (dg || {});
    return {
      btOn: d.btEnabled === undefined ? true : dTrue(d.btEnabled),
      btPerm: d.btPermission === undefined ? true : dTrue(d.btPermission),
      locOn: d.locationEnabled === undefined ? true : dTrue(d.locationEnabled),
      locPerm: (d.locationPermission === undefined && d.hasPermission === undefined)
        ? true : (dTrue(d.locationPermission) || dTrue(d.hasPermission)),
      locAlways: d.locationAlways === undefined ? null : dTrue(d.locationAlways)
    };
  }
  function openBleSetting(target){
    try{ ble('openSetting', { target: target }); }catch(e){}
  }
  function commitBleEnabled(on){
    S.bleEnabled = !!on;
    S.pendingEnable = false;
    try{ localStorage.removeItem('ble_pending_enable'); }catch(eC){}
    lss('ble_key_enabled', on ? '1' : '0');
    if(!on){
      clearReconnectTimer();
      S.reconnSleep = false; S.reconnFromAt = 0; S.rcTries = 0; S.rcNextAt = 0;
      if(S.peOn){ S.peOn = false;
        peArm(false);
      }
      try{ ble('disconnect'); }catch(e){}
      try{ ble('stopScan'); }catch(e){}
      try{ ble('stopAdvertise'); }catch(eA){}
      S.adv = false; S.advReal = 'stopped';
      S.phase = 'idle'; S.addr = ''; S.scanIntent = false; S.autoSeek = false;
      S.weakAt = 0; S.leaveAt = 0; S.leaveLocked = false; S.rssiFailN = 0;
      S.autoAway = false; S.autoUnlockAt = 0; S.doorLocked = null;
      S.lastEvtAt = 0; S.message = '蓝牙钥匙已关闭';
      toastMsg('蓝牙钥匙已关闭，后台保活已停止');
    }else{
      S.message = '';
      toastMsg('蓝牙钥匙已开启');
      wakeReconnWindow('enable');
      if(S.mode === 'active' && S.injected){
        S.phase = 'idle'; S.scanIntent = true; S.autoSeek = true; S.autoScanAt = 0;
        S.weakAt = 0; S.leaveAt = 0; S.leaveLocked = false; S.rssiFailN = 0;
        S.autoAway = false; S.autoUnlockAt = 0; S.doorLocked = null;
        if(S.lastGoodAddr){
          var addr = S.lastGoodAddr;
          setTimeout(function(){ if(S.bleEnabled && S.phase === 'idle' && !S.reconnSleep && !reconnWindowExpired()) connect(addr); }, 350);
        }else{
          var rs = bleJson('startScan');
          if(rs && rs.ok){ S.phase = 'scanning'; S.scanAt = Date.now(); }
        }
      }
    }
    syncKeepAlive();
    paintToggles(); render();
  }
  function enableBleKey(){
    if(window.__licGateBle && !window.__licGateBle()) return;
    var p = blePermState();
    var miss = [];
    if(!p.btOn) miss.push('手机蓝牙');
    if(!p.btPerm) miss.push('蓝牙扫描与连接权限');
    if(!p.locOn) miss.push('位置信息服务');
    if(!p.locPerm) miss.push('定位权限');
    if(miss.length){
      S.pendingEnable = true;
      try{ lss('ble_pending_enable','1'); }catch(eG){}
      /* 不直接跳系统设置：打开智能诊断，逐项点右侧按钮/底部主按钮去授权；授权返回自动续开 */
      try{ runDiag(false); }catch(eD){}
      toastMsg('请按诊断项开启蓝牙与定位权限，完成后自动开启');
      return;
    }
    commitBleEnabled(true);
  }
  if(swM) swM.onclick = function(){
    if(S.bleEnabled) commitBleEnabled(false);
    else enableBleKey();
  };

  if(rowDiag) rowDiag.onclick = function(){ runDiag(false); };
  if(rowSync) rowSync.onclick = function(){ if(window.__licGateBle && !window.__licGateBle()) return; resync(); };
  if(rowHelp) rowHelp.onclick = showHelp;
  if(rowDel) rowDel.onclick = delKey;
  if(dOut){
    dOut.addEventListener('click', function(e){
      var b = e.target && e.target.closest ? e.target.closest('[data-set],[data-act]') : null;
      if(!b) return;
      var set = b.getAttribute('data-set');
      if(set){
        /* 原生设置路由仅保证 battery / app 两个精确落点；
           权限、始终允许定位、自启动与后台活动都在“应用信息-权限”里配置，统一归到 app。 */
        var SET_TARGET = {
          battery: 'battery',
          app: 'app',
          perm: 'perm',
          locationPerm: 'perm',
          locationAlways: 'locationAlways',
          bt: 'bt',
          location: 'location',
          autostart: 'autostart'
        };
        var nativeSet = SET_TARGET[set] || set;
        try{ ble('openSetting', { target: nativeSet }); }catch(err){}
        return;
      }
      var act = b.getAttribute('data-act');
      if(act === 'activate'){ closeSheet(); if(dGo) dGo.click(); }
      else if(act === 'resync'){ resync(); }
      else if(act === 'scan'){ deepScan(); }
      else if(act === 'forceConn'){
        wakeReconnWindow('forceConn');
        if(S.bestAddr){ S.autoTried = true; connect(S.bestAddr); }
        else toastMsg('还没扫到设备，请先点“重新扫描”');
      }
      else if(act === 'copyBle'){ copyBleDiag(); }
      else if(act === 'cycleFire'){
        try{ if(api() && api().dk) api().dk('evt', JSON.stringify({act:'manual_cycle_fire', phase:S.phase, mode:S.mode})); }catch(eCfLog){}
        var cf = bleJson('command', { action: 'cycle_fire' });
        if(cf && cf.async === true){
          toastMsg('已下发 DK1.5 cycle_fire(0x08)，等待车端回执，请踩刹车按启动键');
        } else {
          var cfd = (cf && (cf.data && typeof cf.data === 'object' ? cf.data : cf)) || {};
          toastMsg((cfd.ok === false || (cf && cf.ok === false)) ? ('启动授权失败：' + (cfd.message || (cf && cf.error) || '车端拒绝')) : ('已下发 DK1.5 cycle_fire（' + (cfd.message || 'ok') + '），请立刻按启动键'));
        }
        setTimeout(function(){ runDiag(false); }, 800);
      }
      else if(act === 'bond'){
        var addrB = S.addr || S.lastGoodAddr || S.bestAddr || '';
        var rb = bleJson('createBond', addrB ? { address: addrB } : {});
        toastMsg((rb && rb.ok !== false && rb.data !== false) ? '已触发系统蓝牙配对，如弹出配对框请点确认' : '触发蓝牙配对失败（可能已配对或链路未就绪）');
        setTimeout(function(){ runDiag(false); }, 800);
      }
      else if(act === 'adv'){ advArm(true); setTimeout(function(){ runDiag(false); }, 300); }
      else if(act === 'rc'){
        wakeReconnWindow('manual-rc');
        if(S.phase === 'authenticated'){ toastMsg('链路已认证，无需重连'); }
        else if(scheduleReconnect('手动')){ toastMsg('已排入重连队列'); }
        else { toastMsg('没有可用的历史地址，先搜索车辆'); }
        setTimeout(function(){ runDiag(false); }, 300);
      }
      else if(act === 'fineLoc'){
        try{ if(typeof Android !== 'undefined' && Android && Android.myLoc) Android.myLoc(); }catch(eFine){}
        toastMsg('请在系统弹窗中选择“精确位置”；若未弹出，请点诊断项右侧“去设置”手动打开精确开关');
      }
    });
  }
  /* 从系统设置返回后自动刷新诊断结果 */
  document.addEventListener('visibilitychange', function(){
    if(!document.hidden && diagShown && dsheet && !dsheet.classList.contains('off')){
      setTimeout(function(){ if(diagShown) runDiag(false); }, 400);
    }
    if(!document.hidden && S.pendingEnable){
      var pp = blePermState();
      if(pp.btOn && pp.btPerm && pp.locOn && pp.locPerm){
        commitBleEnabled(true);
      }
    }
  });
  if(dGo) dGo.onclick = function(){
    if(window.__licGateBle && !window.__licGateBle()) return;
    var stNow = dkc('state') || {};
    var loggedNow = !!stNow.hasToken, appLoggedNow = isAppLogged();
    if(!loggedNow && !appLoggedNow){
      closeSheet();
      if(typeof openSetup === 'function') openSetup();
      else bMain.click();
      return;
    }
    if(!loggedNow && appLoggedNow){
      closeSheet();
      try{ if(typeof refresh === 'function') refresh(); }catch(eRf2){}
      refreshCloud();
      toastMsg('正在同步钥匙状态…');
      return;
    }
    if(S.mode === 'nologin' || S.mode === 'syncfail' || S.mode === 'boot'){
      closeSheet();
      refreshCloud();
      return;
    }
    closeSheet();
    if(S.dl || S.act) return;
    /* fix10：与按钮文案条件一致——云端有车主钥匙时一律走下载同步链路（download），不再因 S.mode 漂移误走 activate */
    if(S.cloud.count > 0 || S.mode === 'cloud') startDownload();
    else startActivate();
  };
  paintToggles();

  /* ---------------- 轮询 ---------------- */

  /* b1119 · 认证期间每 4 秒刷新一次实时 RSSI（对齐 MOLO 2.0.6）；DK2.0 每 16 秒发一次 wakeUpPolling */
  var _beatTick = 0;
  setInterval(function(){
    if(document.hidden) return;
    if(S.mode !== 'active' || S.phase !== 'authenticated') return;
    _beatTick++;
    if((S.ver && S.ver.dkVersion === 'DK15') || S.detail === 'dk15' || (_beatTick % 4 === 0) || S.autoAway || S.leaveLocked){
      linkBeat();
    }
  }, 4000);

  setInterval(function(){
    var busy = S.phase === 'scanning' || S.phase === 'connecting'
        || S.phase === 'subscribed' || S.phase === 'authenticating'
        || Date.now() < S.busyUntil;
    var gap = busy ? 700 : 2400;
    var now = Date.now();
    if(now - (S.lastPoll || 0) < gap) return;
    S.lastPoll = now;
    var ev = drain();
    for(var i=0;i<ev.length;i++) applyEvent(ev[i]);
    if(S.mode === 'active' && S.phase !== 'authenticated'){
      if(!S.reconnFromAt) S.reconnFromAt = now;
      if(!S.reconnSleep && now - S.reconnFromAt >= RECONN_WINDOW_MS) stopAutoReconnect(now);
    }
    var LIVE = { connecting:1, connected:1, subscribed:1, authenticating:1, authenticated:1 };
    var wdLimit = (S.phase === 'authenticated') ? 0 : 12000;
    if(S.mode === 'active' && wdLimit && LIVE[S.phase] && S.lastEvtAt && now - S.lastEvtAt > wdLimit){
      /* 存活看门狗：链路静默（断连未回传事件），回落未连接，避免 stale 状态一直挂着
         b1023 · 已认证后静默是掉线，不是握手失败；不再误报「握手超时」，并立刻排一次寻车 */
      var wasAuth = (S.phase === 'authenticated');
      var wasConn = (S.phase === 'connecting');
      var wasStuck = (S.phase === 'connecting' || S.phase === 'connected' || S.phase === 'subscribed' || S.phase === 'authenticating');
      if(wasAuth){ resetReconnWindow(Date.now()); S.rcTries = 0; S.rcNextAt = 0; }
      try{ ble('stopScan'); ble('disconnect'); }catch(w){}
      S.phase = 'idle'; S.linkAlive = false;
      if(wasAuth) markLinkLostDeparture();
      if(!S.authErr){
        if(wasAuth){
          S.detail = 'link-lost';
          S.message = '蓝牙链路已静默，正在自动回连';
          S.lastBleEvent = 'link-lost';
        } else if(wasConn){
          S.detail = 'link-lost';
          S.message = '回连未完成，改为重新搜索车辆';
          S.lastBleEvent = 'connect-timeout';
        } else {
          S.detail = 'auth-timeout';
          S.message = '握手超时：车端未在 12 秒内返回认证结果，已断开重试';
          S.lastBleEvent = 'timeout · auth-timeout';
          noteCode('auth-timeout', S.message);
        }
      }
      S.addr = ''; S.devName = ''; S.rssi = 0;
      S.lastEvtAt = 0; S.lastRssiAt = 0; S.autoTried = false; S.unlocked = false; S.weakAt = 0;
      S.autoAway = false; S.autoUnlockAt = 0; S.doorLocked = null;
      if(wasAuth || wasStuck){ S.autoScanAt = 0; S.seekGap = 0; }
      /* b1156 · connected/subscribed/authenticating 卡死也要拆掉僵死 GATT 并进退避重连，不再挂在 重连0 次 */
      if(wasAuth || wasStuck){
        S.reconnTried = 1;
        scheduleReconnect(wasAuth ? 'link-lost' : (wasConn ? 'connect-timeout' : 'auth-timeout'));
      }
      render();
    }
    if(S.phase === 'scanning' && S.scanAt && (now - S.scanAt > (S.autoSeek && !S.freshPage ? 9000 : 25000))){
      ble('stopScan'); S.phase = 'idle'; S.scanIntent = false; S.freshPage = false;
      if(S.autoSeek){
        S.autoSeek = false; S.seekFail = (S.seekFail || 0) + 1;
        S.seekGap = Math.min(300000, 90000 * Math.pow(2, Math.min(S.seekFail - 1, 2)));
      }
      render();
    }
    /* 靠近自动解锁：仅在页面可见且停在首页时短暂寻车，失败后 90s→3→5 分钟退避 */
    var hp = document.getElementById('pHome');
    var vis = document.visibilityState || 'visible';
    if(AUT.u && S.bleEnabled && S.mode === 'active' && S.injected && !S.injectMsg && !S.badGatt
       && S.phase === 'idle' && vis === 'visible' && !S.reconnSleep
       && (!S.reconnFromAt || now - S.reconnFromAt < RECONN_WINDOW_MS)
       && hp && hp.classList.contains('on')
       && now - (S.autoScanAt || 0) > (S.seekGap || 90000)){
      S.autoScanAt = now;
      S.scanIntent = true;
      var rs = bleJson('startScan');
      if(rs && rs.ok){ S.autoSeek = true; S.phase = 'scanning'; S.scanAt = now; render(); }
      else S.scanIntent = false;
    }
    evalLeaveTick(now);
  }, 350);

  /* 切后台/熄屏立即停扫，避免 WebView 定时器被冻结后原生 BLE 一直扫 */
  document.addEventListener('visibilitychange', function(){
    if(document.visibilityState === 'visible'){
      if(S.mode === 'nologin' || S.mode === 'syncfail'){
        var stVis = dkc('state');
        if((stVis && stVis.hasToken) || isAppLogged()) refreshCloud();
      }
      /* b1024 · 回到前台：视为手动唤醒，重置 5 分钟重连窗口；有可用地址就直接回连 */
      if(S.bleEnabled && S.mode === 'active' && S.phase === 'idle'){
        wakeReconnWindow('visible');
        if(S.lastGoodAddr){
          S.reconnTried = 0;
          setTimeout(function(){
            if(S.phase === 'idle' && !S.reconnSleep && !reconnWindowExpired()) connect(S.lastGoodAddr);
          }, 400);
        }
      }
      return;
    }
    S.autoScanAt = Date.now();
    if(S.phase === 'scanning'){
      try{ ble('stopScan'); }catch(e){}
      S.phase = 'idle'; S.autoSeek = false; S.scanIntent = false;
      S.seekFail = (S.seekFail || 0) + 1;
      S.seekGap = Math.min(300000, 90000 * Math.pow(2, Math.min(S.seekFail - 1, 2)));
      render();
    }
  });

  var home = document.getElementById('pHome');
  if(home){
    try{
      new MutationObserver(function(){
        if(!home.classList.contains('on')) return;
        var vinChanged = !!(typeof CFG !== 'undefined' && CFG && CFG.vin && S.vin && CFG.vin !== S.vin);
        if(vinChanged || !(S.mode === 'active' && S.injected)) refreshCloud();
      }).observe(home, { attributes:true, attributeFilter:['class'] });
    }catch(e){}
  }

  /* b1159 · 登录成功、关闭登录页、车辆 VIN 同步完成后立刻刷新蓝牙钥匙状态，
     防止首登时因冷启动 1.6s 检测早于登录完成而一直卡在「未登录 / 去登录」 */
  window.__xrRefreshBleAcct = function(force){
    try{
      if(!hasDk()) return;
      var cv = curAcctVin();
      var vinChanged = !!(cv && cv !== S.vin);
      if(!vinChanged && Date.now() - _lastCloudRefreshAt < 400) return;
      if(!force && !vinChanged && S.mode === 'active' && S.injected) return;
      if(!force && !vinChanged && S.mode === 'busy') return;
      if(force || vinChanged || S.mode === 'nologin' || S.mode === 'syncfail' || S.mode === 'boot' || (S.mode === 'nokey' && cv && !S.vin)){
        refreshCloud();
      }
      if(dsheet && !dsheet.classList.contains('off')) sheetState();
    }catch(e){}
  };

  /* b1124 · 退出登录/换号时供 clearAccountData() 调用，彻底重置蓝牙钥匙内存状态 */
  window.__xrResetBleAcct = function(){
    try{
      clearReconnectTimer();
      fbInjected = false;
      S.logged = false; S.mode = 'nologin'; S.phase = 'idle'; S.linkAlive = false;
      S.reconnSleep = false; S.reconnFromAt = 0; S.rcTries = 0; S.rcNextAt = 0;
      S.leaveAt = 0; S.leaveLocked = false; S.weakAt = 0; S.rssiFailN = 0;
      S.autoAway = false; S.autoUnlockAt = 0; S.doorLocked = null;
      S.injected = false; S.injectedDkId = ''; S.injectedVin = ''; S.injectMsg = '';
      S.vin = ''; S.addr = ''; S.lastGoodAddr = ''; S.bestAddr = ''; S.bestScore = 0; S.bestRssi = 0;
      S.directTries = 0; _badAddr = {};
      try{ localStorage.removeItem('xr_last_car'); localStorage.removeItem('xr_bad_addrs'); }catch(eRb){}
      S.local = { has:0, cert:0, key:0, dkId:'' };
      S.cloud = { count:0, dkId:'', bindDevice:'', dkStatus:'' };
      S.peOn = false; S.cfAt = 0; S.cfN = 0; S.lastPeSig = undefined; S.vs = null; S.vsN = 0;
      render();
    }catch(e){}
  };

  /* b1025 · 原生保活心跳：KeepAliveService 每 5s 从原生侧 evaluate 一次。
     锁屏/后台时 WebView 的 setInterval 会被完全冻结（实测 50s 触发 0 次），
     只能靠原生定时把重连逻辑「推」进渲染进程跑一次。 */
  window.__xrKeepTick = function(){
    try{
      if(!S.bleEnabled || S.mode !== 'active' || !S.injected || S.injectMsg) return 'disabled';
      if(S.reconnSleep) return 'sleep';
      var now = Date.now();
      /* b1403 · 断连满 5 分钟：停扫、停广播、断开未认证连接，后台不再扫描重连 */
      if(S.phase !== 'authenticated' && !S.linkAlive){
        if(!S.reconnFromAt) S.reconnFromAt = now;
        if(now - S.reconnFromAt >= RECONN_WINDOW_MS){ stopAutoReconnect(now); return 'sleep'; }
      }
      /* b1342 · 后台 WebView 的 setInterval 被冻结时，原生事件队列没人取 —— 保活每拍顺手 drain 一次，
         连接结果/车端状态帧/扫描设备事件都能在后台被 JS 及时处理（否则后台扫描永远等不到自动连接） */
      try{ var evK = drain(); for(var iK = 0; iK < evK.length; iK++) applyEvent(evK[iK]); }catch(eKn){}
      now = Date.now();
      evalLeaveTick(now);
      if(S.phase === 'authenticated' || S.linkAlive){
        S.reconnSleep = false; S.reconnFromAt = 0;
        S.keepTryAt = 0; S.keepGap = 6000;
        /* b1096 · 原生链路还在，就别拿被清空过的 phase 去重扫重连 */
        if(S.phase !== 'authenticated') S.phase = 'authenticated';
        /* b1122 · 锁屏/后台保活心跳：DK1.5 认证期间静默维持 readRssi + 12s cycle_fire 授权 */
        if(isDk15Link()){
          try{ bleJson('readRssi'); }catch(eKr){}
          cfArm('bg', false);
        } else {
          /* b1401 · DK2.0 后台保活也发 wakeUpPolling，锁屏后才有 RSSI 回包用于离开判定 */
          linkBeat();
        }
        return 'ok';
      }
      if(S.reconnSleep) return 'sleep';
      if(S.reconnFromAt && Date.now() - S.reconnFromAt >= RECONN_WINDOW_MS){ stopAutoReconnect(); return 'sleep'; }
      if(S.phase === 'scanning'){
        /* b1342 · 页面刚重建后的首轮扫描给满 25 秒（原来 12 秒被掐断，车机广播还没等到就停了） */
        var scanLim = S.freshPage ? 25000 : 12000;
        if(S.scanAt && now - S.scanAt > scanLim){
          try{ ble('stopScan'); }catch(e0){}
          S.phase = 'idle'; S.scanAt = 0; S.autoSeek = false; S.freshPage = false; render();
        }
        return 'scan';
      }
      if(S.phase === 'connecting' || S.phase === 'authenticating'
         || S.phase === 'connected' || S.phase === 'subscribed'){
        if(S.lastEvtAt && now - S.lastEvtAt > 22000){
          try{ ble('disconnect'); }catch(e1){}
          S.phase = 'idle'; S.addr = ''; S.detail = 'link-lost';
          S.message = '后台保活重连中'; S.lastBleEvent = 'keepalive-reset'; render();
        }
        return 'busy';
      }
      /* 连续失败指数退避到 2 分钟一次，别让保活把电耗干；一旦握手成功立刻回到 6 秒 */
      if(now - (S.keepTryAt || 0) < (S.keepGap || 6000)) return 'wait';
      S.keepTryAt = now;
      /* b1342 · 有持久化/缓存的车机地址：第一拍直接回连（保持 6 秒节奏，最多 2 次）；两次不成丢缓存改回扫描 */
      if(S.lastGoodAddr && (S.directTries || 0) < 2){
        S.keepGap = 6000;
        connect(S.lastGoodAddr); return 'reconnect';
      }
      if(S.lastGoodAddr) dropGoodAddr();
      S.keepGap = Math.min(120000, Math.round((S.keepGap || 6000) * 1.8));
      S.scanIntent = true; S.autoSeek = true;
      var rs = bleJson('startScan');
      if(rs && rs.ok){ S.phase = 'scanning'; S.scanAt = now; render(); return 'scan'; }
      return 'noscan';
    }catch(e){ return 'err'; }
  };

  /* b1023 · 蓝牙「远程授权启动」：车端 AUTHORIZED_START_OPEN / AUTHORIZED_START_CLOSE */
  window.__xrStartViaBle = function(want){
    try{
      if(S.mode !== 'active' || S.phase !== 'authenticated') return false;
      var act = want ? 'authorized_start' : 'authorized_start_close';
      var r = bleControl(act);
      var d = (r && (r.data || r)) || {};
      if(d.code === -301 || d.ok === false || (!d.ok && r && r.ok === false)) return false;
      S.busyUntil = Date.now() + 9000;
      try{ if(api() && api().dk) api().dk('evt', JSON.stringify({act:'command', action:act})); }catch(e0){}
      return true;
    }catch(e){ return false; }
  };

  /* b1404 · 添加快控「蓝牙钥匙」：点击开始连接，认证成功后圆钮图标切青色 */
  window.__xrBleKeyConnected = function(){
    try{ return !!(S.mode === 'active' && (S.phase === 'authenticated' || S.linkAlive)); }catch(e){ return false; }
  };
  window.__xrBleKeyQuickConnect = function(fromMenu){
    try{
      if(window.__licGateBle && !window.__licGateBle()) return 'gate';
      if(S.mode !== 'active'){
        try{ if(bMain) bMain.click(); }catch(eM){}
        return 'open';
      }
      if(S.injectMsg){
        try{ if(bMain) bMain.click(); }catch(eI){}
        return 'inject';
      }
      if(!S.bleEnabled){
        toastMsg('蓝牙钥匙已关闭，请先在钥匙设置中开启');
        return 'off';
      }
      if(S.phase === 'authenticated' || S.linkAlive){
        toastMsg('蓝牙钥匙已连接');
        return 'connected';
      }
      if(S.phase === 'scanning'){
        toastMsg('正在搜索并连接蓝牙钥匙…');
        return 'scanning';
      }
      if(S.phase === 'connecting' || S.phase === 'subscribed' || S.phase === 'authenticating'){
        toastMsg('蓝牙钥匙正在连接…');
        return 'busy';
      }
      if(!hasBle()){ toastMsg('蓝牙钥匙模块未加载'); return 'noble'; }
      if(S.injectMsg || !S.injected){
        try{ injectBundle(); }catch(eInj){}
        if(S.injectMsg || !S.injected){
          toastMsg(S.injectMsg || '钥匙物料尚未注入，请先同步钥匙');
          return 'inject';
        }
      }
      wakeReconnWindow('quick-key');
      if(S.addr && ((S.bestScore || 0) > 0 || String(S.addr).toUpperCase() === String(S.lastGoodAddr || '').toUpperCase())){
        toastMsg(fromMenu ? '已设为圆形按钮 · 开始连接蓝牙钥匙' : '开始连接蓝牙钥匙');
        connect(S.addr);
        return 'connecting';
      }
      if(S.lastGoodAddr){
        toastMsg(fromMenu ? '已设为圆形按钮 · 开始连接蓝牙钥匙' : '开始连接蓝牙钥匙');
        connect(S.lastGoodAddr);
        return 'connecting';
      }
      toastMsg(fromMenu ? '已设为圆形按钮 · 开始搜索并连接蓝牙钥匙' : '开始搜索并连接蓝牙钥匙');
      startScan();
      return 'scan';
    }catch(e){ return 'err'; }
  };

  render();
  setTimeout(function(){ refreshCloud(); }, 1600);
})();

/* ---------------- 车况静默轮询 ----------------
   只在「页面在前台 + 真实模式 + 没有指令在跑 + 令牌正常」时每 30s 拉一次车况，
   切后台/进模拟立即停。指令下发后的 7 次确认刷新会重置计时，不会叠请求。 */
var SILENT_POLL_MS = 30000;
var SILENT_POLL_LAST = Date.now();
var SILENT_POLL_TICK = 0;
function silentPoll(){
  try{
    if(document.hidden) return;
    if(SIM_MODE) return;
    if(BUSY) return;
    if(!CFG || !CFG.token || CFG.tokenState === 'bad') return;
    if(Date.now() - SILENT_POLL_LAST < SILENT_POLL_MS) return;
    refresh(true);
  }catch(e){}
}
SILENT_POLL_TICK = setInterval(silentPoll, 5000);
document.addEventListener('visibilitychange', function(){
  /* 回到前台先等 8s 再拉，避免刚切回来就顶掉首屏动画 */
  if(!document.hidden) SILENT_POLL_LAST = Math.max(SILENT_POLL_LAST, Date.now() - SILENT_POLL_MS + 8000);
});

/* 启动时按已保存的模拟模式开关套皮 */
try{ document.body.classList.toggle('sim-on', SIM_MODE); }catch(e){}
try{ applySimSkin(SIM_MODE); }catch(e){}
try{ if(window.Android && Android.dk) Android.dk('simskin', SIM_MODE ? '1' : '0'); }catch(e){}

/* b902/b1114 · 把四轮胎压推给车模 iframe（仅数据变化且前台可见时推送，避免每 3s 无意义广播） */
(function(){
  var TKEYS = ['tyreStatusDriver','tyreStatusPassenger','tyreStatusDriverRear','tyreStatusPassengerRear'];
  var lastKey = '';
  function payload(){
    var m = {};
    try{ m = ((stObj().additionalVehicleStatus || {}).maintenanceStatus) || {}; }catch(e){}
    var p = TKEYS.map(function(k){ var n = parseFloat(m[k]); return isNaN(n) ? null : n / 100; });
    var sim = (typeof getSimMode === 'function') ? !!getSimMode() : false;
    return { type: 'tyre-data', p: p, sim: sim };
  }
  function push(force){
    if(document.hidden && !force) return;
    var d = payload();
    var k = JSON.stringify(d);
    if(!force && k === lastKey) return;
    lastKey = k;
    if(typeof window.__xrSetNativeTyre === 'function'){ try{ window.__xrSetNativeTyre(d); }catch(e){} }
    ['car3dVid', 'car3dCtrl'].forEach(function(id){
      var f = document.getElementById(id);
      if(f && f.contentWindow){ try{ f.contentWindow.postMessage(d, '*'); }catch(e){} }
    });
  }
  setInterval(function(){ push(false); }, 3000);
  document.addEventListener('visibilitychange', function(){ if(!document.hidden) push(true); });
  window.addEventListener('message', function(e){
    var d = e && e.data;
    if(d && (d.type === 'car3d-ready' || d.type === 'car3d-visible')) push(true);
  });
  window.__xrPushTyre = function(){ push(true); };
  push(true);
})();

/* b958 · 桌面小组件：车型/续航/位置/状态同步，以及按钮指令回传 */
var __widgetPushTimer = 0;
function scheduleWidgetPush(){
  try{
    clearTimeout(__widgetPushTimer);
    __widgetPushTimer = setTimeout(pushWidgetState, 350);
  }catch(e){}
}
function widgetLocationText(){
  try{
    var el = document.getElementById('locV');
    var t = el ? String(el.textContent || '').trim() : '';
    if(t) return t;
    if(typeof locCoord === 'function'){
      var c = locCoord();
      if(c) return c.lat.toFixed(4) + ', ' + c.lon.toFixed(4);
    }
  }catch(e){}
  return '位置同步中';
}
function pushWidgetState(){
  try{
    if(!window.Android || typeof Android.dkble !== 'function') return;
    var d = {};
    try{ d = JSON.parse(localStorage.getItem('cacheStatus') || '{}'); }catch(e){}
    var safe = (d && d.safe) || {}, run = (d && d.run) || {};
    /* 组件使用的旧字段（safe/run）在车况对象顶层并不存在，真实结构在 vehicleStatus 里 */
    try{
      var vs = (d && d.vehicleStatus) || ((typeof LAST !== 'undefined' && LAST && LAST.vehicleStatus) || {});
      var vadd = vs.additionalVehicleStatus || {};
      safe = vadd.drivingSafetyStatus || safe;
      run = vadd.runningStatus || run;
      var vbasic = vs.basicVehicleStatus || {};
      var dus = vbasic.distanceToEmpty;
      if(dus !== undefined && dus !== null && dus !== '') run.__range = dus;
    }catch(e){}
    var st = {};
    try{ st = (typeof snap === 'function') ? snap() : {}; }catch(e){}
    var model = '星瑞';
    try{
      if(typeof homeCarName === 'function') model = String(homeCarName()).replace(/\s*·.*$/, '');
      else if(CFG && (CFG.vehModel || CFG.series)) model = CFG.vehModel || CFG.series;
    }catch(e){}
    var rangeRaw = (run.__range !== undefined && run.__range !== null && run.__range !== '')
      ? run.__range
      : (run.batteryRange || run.remainRange || run.mileage || run.totalMileage || '');
    var rangeNum = parseFloat(String(rangeRaw).replace(/[^0-9.]/g, ''));
    /* b974：数值与单位分开给组件（数值 32sp、km 12sp） */
    var range = isNaN(rangeNum) ? '--' : String(Math.round(rangeNum));
    var has = !!st.has;
    var locked = !!st.locked, engine = !!st.engine, trunkOpen = !!st.trunk, winOpen = has && !st.winShut, acOn = !!st.acOn;
    var fuelPct = -1;
    try{
      var flRaw = parseFloat(run.fuelLevel);
      if(!isNaN(flRaw)){
        var liters = flRaw <= 50.5 ? flRaw : (flRaw / 100 * 50);
        fuelPct = Math.max(0, Math.min(100, Math.round(liters / 50 * 100)));
      }
    }catch(e){}
    var cabinTemp = '';
    try{
      var vs2 = (d && d.vehicleStatus) || ((typeof LAST !== 'undefined' && LAST && LAST.vehicleStatus) || {});
      var ct = (((vs2.additionalVehicleStatus || {}).climateStatus || {}).interiorTemp);
      var ctn = parseFloat(ct);
      if(!isNaN(ctn) && ctn > -40 && ctn < 80) cabinTemp = String(Math.round(ctn));
      else {
        var hAc = $('hAcTemp');
        if(hAc){
          var ht = parseInt(String(hAc.textContent || '').replace(/[^0-9-]/g, ''), 10);
          if(!isNaN(ht)) cabinTemp = String(ht);
        }
      }
    }catch(e){}
    var paintHex = '#2f5c70', matte = false, themePref = 'auto';
    try{
      var sp = localStorage.getItem('car3dPaint');
      if(sp && /^#?[0-9a-fA-F]{6}$/.test(sp)) paintHex = sp.charAt(0) === '#' ? sp : ('#' + sp);
      matte = localStorage.getItem('car3dMatte') === '1';
      var vt = localStorage.getItem('xr_theme');
      if(vt === 'light' || vt === 'dark' || vt === 'auto') themePref = vt;
    }catch(e){}
    var payload = {
      has: has,
      model: model || '星瑞',
      range: range,
      rangeUnit: 'km',
      fuelPct: fuelPct,
      cabinTemp: cabinTemp,
      loc: widgetLocationText(),
      lock: locked,
      engine: engine,
      trunk: trunkOpen,
      win: winOpen,
      ac: acOn,
      paint: paintHex,
      matte: matte,
      theme: themePref,
      lockLabel: has ? (locked ? '解锁' : '锁车') : '锁车',
      winLabel: has ? (winOpen ? '关窗' : '车窗') : '车窗',
      trunkLabel: has ? (trunkOpen ? '关闭' : '后备箱') : '后备箱',
      acLabel: has ? (acOn ? '关空调' : '空调') : '空调'
    };
    Android.dkble('widgetState', JSON.stringify(payload));
  }catch(e){}
}
window.__rstarPushWidget = scheduleWidgetPush;
function handleWidgetCmd(cmd){
  try{
    cmd = String(cmd || '');
    if(!cmd) return;
    /* b976 + rstar v1.0：组件按钮静默下发（支持锁车/远程启动/空调/后备箱/寻车/刷新） */
    setTimeout(function(){
      try{
        if(cmd === 'lock' && typeof actLock === 'function') actLock(null);
        else if(cmd === 'start' && typeof actStart === 'function') actStart(null);
        else if(cmd === 'win' && typeof actWin === 'function') actWin(null);
        else if(cmd === 'trunk' && typeof actTrunk === 'function') actTrunk(null);
        else if(cmd === 'ac' && typeof actAc === 'function') actAc(null);
        else if(cmd === 'refresh' && typeof refresh === 'function') refresh(true);
        else if(cmd === 'find' && typeof window.cmd === 'function'){
          window.cmd('RHL', [{ key:'rhl', value:'horn-light-flash' }], 6, false);
        }
      }catch(e){}
      try{ if(window.Android && typeof Android.dkble === 'function') Android.dkble('widgetAck', cmd); }catch(e){}
      setTimeout(pushWidgetState, 1200);
    }, 200);
  }catch(e){}
}
function pollWidgetCmd(){
  try{
    if(document.hidden) return;
    if(!window.Android || typeof Android.widgetCmd !== 'function') return;
    var cmd = Android.widgetCmd();
    if(cmd) handleWidgetCmd(cmd);
  }catch(e){}
}
setInterval(pollWidgetCmd, 1200);
/* b976：组件静默下发需要知道 App 是否还活着，每 20s 打一次心跳 */
function widgetHeartbeat(){
  try{ if(document.hidden) return; if(window.Android && typeof Android.dkble === 'function') Android.dkble('widgetHb',''); }catch(e){}
}
setInterval(widgetHeartbeat, 20000);
widgetHeartbeat();
document.addEventListener('visibilitychange', function(){
  if(!document.hidden) pollWidgetCmd();
});
window.addEventListener('focus', pollWidgetCmd);
try{
  var __locEl = document.getElementById('locV');
  if(__locEl && window.MutationObserver){
    new MutationObserver(scheduleWidgetPush).observe(__locEl, { childList:true, characterData:true, subtree:true });
  }
}catch(e){}
setTimeout(pushWidgetState, 1200);



/* ================= b1114 · 已清理废弃天气粒子死代码 ================= */
(function(){
  function cleanOldWxLayer(){
    try{
      var oldLayer = document.getElementById('xrWxLayer');
      if(oldLayer && oldLayer.parentNode) oldLayer.parentNode.removeChild(oldLayer);
    }catch(e){}
  }
  if(document.readyState === 'complete') cleanOldWxLayer();
  else window.addEventListener('load', cleanOldWxLayer);
})();


/* ================= P3 授权：启动初始化 ================= */
(function(){
  try{ licBindDlg(); licRefresh(); }catch(e){}
  try{ setInterval(function(){ try{ licReadCfg(); licPaintBanner(); }catch(e2){} }, 60000); }catch(e3){}
})();
