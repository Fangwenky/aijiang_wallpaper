/* M0 舞台占位渲染：全部图形由程序绘制（原创简单形象「M0 占位 AI 娘」），
 * 不加载任何第三方素材。使用 Canvas2D 绘制到透明窗口，并按 alpha 做命中测试。
 *
 * 性能优化（v2）：普通桌面模式只创建一个覆盖角色包围盒的小 canvas，而不是整屏 canvas，
 * 大幅降低透明窗口的重绘面积与 GPU 纹理内存；自绘壁纸模式仍需整屏 canvas。 */
(() => {
  'use strict';
  const api = window.m0;
  const canvas = document.getElementById('stage');
  const ctx = canvas.getContext('2d', { alpha: true });
  const params = new URLSearchParams(location.search);
  const mode = params.get('mode') || 'desktop';
  const layoutMode = params.get('layout') || 'default';

  let cfg = { mode, fps: 30, idleSec: 60, hittest: true };
  let state = { targetFps: 30, disabled: false, locked: false, idle: false, battery: false };
  let dpr = window.devicePixelRatio || 1;
  let W = window.innerWidth;
  let H = window.innerHeight;

  // 命中测试离屏画布（只覆盖角色包围盒，CSS 像素坐标）
  const hitCanvas = document.createElement('canvas');
  const hitCtx = hitCanvas.getContext('2d', { willReadFrequently: true });
  let hitReady = false;

  const CHAR_BASE_H = 460;
  function layout() {
    const s = Math.min(1.15, Math.max(0.55, Math.min(W, H) / 900));
    const charH = CHAR_BASE_H * s;
    let cx = Math.round(W * 0.74);
    let groundY = Math.round(H - Math.min(120, H * 0.12));
    if (layoutMode === 'topright') {
      // 测试用：把角色放到桌面右上角图标区域下方，验证「桌面图标在角色之上」
      cx = Math.round(W * 0.88);
      groundY = 560;
    }
    // 包围盒（含挥动的手臂、跳跃、动效圈）
    const padX = 40 * s;
    const boxW = Math.round(360 * s + padX * 2);
    const boxH = Math.round(560 * s);
    let boxX = Math.round(cx - boxW / 2);
    let boxY = Math.round(groundY - 500 * s);
    boxX = Math.max(0, Math.min(W - boxW, boxX));
    boxY = Math.max(0, Math.min(H - boxH, boxY));
    return { s, charH, cx, groundY, boxX, boxY, boxW, boxH };
  }

  let box = layout();

  function resize() {
    dpr = window.devicePixelRatio || 1;
    W = window.innerWidth;
    H = window.innerHeight;
    box = layout();
    if (mode === 'wallpaper') {
      canvas.style.left = '0px';
      canvas.style.top = '0px';
      canvas.style.width = W + 'px';
      canvas.style.height = H + 'px';
      canvas.width = Math.max(1, Math.round(W * dpr));
      canvas.height = Math.max(1, Math.round(H * dpr));
    } else {
      // 小 canvas：只覆盖角色包围盒
      canvas.style.left = box.boxX + 'px';
      canvas.style.top = box.boxY + 'px';
      canvas.style.width = box.boxW + 'px';
      canvas.style.height = box.boxH + 'px';
      canvas.width = Math.max(1, Math.round(box.boxW * dpr));
      canvas.height = Math.max(1, Math.round(box.boxH * dpr));
    }
    hitCanvas.width = Math.max(1, Math.round(box.boxW));
    hitCanvas.height = Math.max(1, Math.round(box.boxH));
    hitReady = false;
  }
  window.addEventListener('resize', resize);

  let clickPulseAt = -10;
  let clickCount = 0;

  // 所有形状以角色脚底中心 (0, 0) 为原点（y 向上为负），单位基于 460 高基准 × s。
  function drawCharacter(c, t, s, opts) {
    const hop = opts.hop || 0;
    const breathe = Math.sin(t * 1.6) * 3;
    const bob = Math.sin(t * 1.1) * 5 + hop;
    const blinkPhase = (t % 3.6) / 3.6;
    const blink = blinkPhase > 0.94 ? Math.max(0.08, 1 - Math.sin(((blinkPhase - 0.94) / 0.06) * Math.PI) * 0.95) : 1;
    const armSwing = Math.sin(t * 2.4) * 0.5;

    c.save();
    c.translate(0, bob);

    const solid = opts.silhouette;
    const col = (normal, silhouette) => (solid ? silhouette : normal);

    if (!solid) {
      c.fillStyle = 'rgba(20, 24, 60, 0.18)';
      c.beginPath();
      c.ellipse(0, 14 * s, 92 * s, 16 * s, 0, 0, Math.PI * 2);
      c.fill();
    }

    // 后发
    c.fillStyle = col('#3f3f8f', '#000');
    c.beginPath();
    c.ellipse(0, -330 * s, 104 * s, 118 * s, 0, 0, Math.PI * 2);
    c.fill();
    c.beginPath();
    c.moveTo(-92 * s, -270 * s);
    c.quadraticCurveTo(-128 * s, -160 * s, -84 * s, -86 * s);
    c.lineTo(-36 * s, -110 * s);
    c.lineTo(-40 * s, -250 * s);
    c.closePath();
    c.fill();
    c.beginPath();
    c.moveTo(92 * s, -270 * s);
    c.quadraticCurveTo(128 * s, -160 * s, 84 * s, -86 * s);
    c.lineTo(36 * s, -110 * s);
    c.lineTo(40 * s, -250 * s);
    c.closePath();
    c.fill();

    // 身体（连衣裙）
    c.fillStyle = col('#5b6cf0', '#000');
    c.beginPath();
    c.moveTo(-48 * s, -238 * s + breathe * 0.2);
    c.quadraticCurveTo(-104 * s, -150 * s, -112 * s, -26 * s);
    c.quadraticCurveTo(0, 6 * s, 112 * s, -26 * s);
    c.quadraticCurveTo(104 * s, -150 * s, 48 * s, -238 * s + breathe * 0.2);
    c.closePath();
    c.fill();

    if (!solid) {
      c.fillStyle = '#ffffff';
      c.beginPath();
      c.moveTo(-34 * s, -236 * s);
      c.lineTo(0, -196 * s);
      c.lineTo(34 * s, -236 * s);
      c.closePath();
      c.fill();
      c.fillStyle = '#ffd166';
      c.beginPath();
      c.ellipse(-20 * s, -212 * s, 16 * s, 10 * s, -0.4, 0, Math.PI * 2);
      c.fill();
      c.beginPath();
      c.ellipse(20 * s, -212 * s, 16 * s, 10 * s, 0.4, 0, Math.PI * 2);
      c.fill();
      c.beginPath();
      c.arc(0, -212 * s, 7 * s, 0, Math.PI * 2);
      c.fill();
    }

    // 手臂（右手挥动）
    c.strokeStyle = col('#ffd9c2', '#000');
    c.lineWidth = 30 * s;
    c.lineCap = 'round';
    c.beginPath();
    c.moveTo(-70 * s, -196 * s);
    c.lineTo(-118 * s, -120 * s - armSwing * 18 * s);
    c.stroke();
    c.beginPath();
    c.moveTo(70 * s, -196 * s);
    c.lineTo(128 * s, -252 * s - armSwing * 46 * s);
    c.stroke();

    // 脖子
    c.fillStyle = col('#ffd9c2', '#000');
    c.fillRect(-20 * s, -262 * s, 40 * s, 34 * s);

    // 脸
    c.fillStyle = col('#ffe4d1', '#000');
    c.beginPath();
    c.ellipse(0, -334 * s, 84 * s, 76 * s, 0, 0, Math.PI * 2);
    c.fill();

    // 刘海
    c.fillStyle = col('#4b4bb0', '#000');
    c.beginPath();
    c.arc(0, -346 * s, 88 * s, Math.PI * 1.02, Math.PI * 1.98);
    c.quadraticCurveTo(52 * s, -372 * s, 22 * s, -322 * s);
    c.quadraticCurveTo(2 * s, -356 * s, -22 * s, -322 * s);
    c.quadraticCurveTo(-52 * s, -372 * s, -88 * s, -346 * s);
    c.closePath();
    c.fill();

    if (!solid) {
      c.fillStyle = '#2b2b66';
      for (const ex of [-34, 34]) {
        c.save();
        c.translate(ex * s, -330 * s);
        c.scale(1, blink);
        c.beginPath();
        c.ellipse(0, 0, 15 * s, 21 * s, 0, 0, Math.PI * 2);
        c.fill();
        c.fillStyle = '#ffffff';
        c.beginPath();
        c.arc(-5 * s, -7 * s, 5 * s, 0, Math.PI * 2);
        c.fill();
        c.fillStyle = '#2b2b66';
        c.restore();
      }
      c.fillStyle = 'rgba(255, 130, 150, 0.45)';
      c.beginPath();
      c.ellipse(-58 * s, -306 * s, 15 * s, 8 * s, 0, 0, Math.PI * 2);
      c.fill();
      c.beginPath();
      c.ellipse(58 * s, -306 * s, 15 * s, 8 * s, 0, 0, Math.PI * 2);
      c.fill();
      c.strokeStyle = '#c0526a';
      c.lineWidth = 5 * s;
      c.lineCap = 'round';
      c.beginPath();
      c.arc(0, -304 * s, 14 * s, 0.15 * Math.PI, 0.85 * Math.PI);
      c.stroke();
    }

    // 头顶天线
    c.strokeStyle = col('#5b6cf0', '#000');
    c.lineWidth = 7 * s;
    c.beginPath();
    c.moveTo(0, -412 * s);
    c.quadraticCurveTo(6 * s, -446 * s, 22 * s, -452 * s);
    c.stroke();
    if (!solid) {
      c.fillStyle = '#7ef0d0';
      c.beginPath();
      c.arc(26 * s, -454 * s, 12 * s, 0, Math.PI * 2);
      c.fill();
      c.strokeStyle = '#2aa58a';
      c.lineWidth = 3 * s;
      c.beginPath();
      c.arc(26 * s, -454 * s, 12 * s, 0, Math.PI * 2);
      c.stroke();
    }

    // 头饰
    c.strokeStyle = col('#7ef0d0', '#000');
    c.lineWidth = 10 * s;
    c.beginPath();
    c.arc(0, -344 * s, 94 * s, Math.PI * 1.12, Math.PI * 1.88);
    c.stroke();

    c.restore();
  }

  function draw(t) {
    const { s, cx, groundY, boxX, boxY, boxW, boxH } = box;
    ctx.save();
    if (mode === 'wallpaper') {
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, W, H);
      const g = ctx.createLinearGradient(0, 0, 0, H);
      g.addColorStop(0, '#0f1b4d');
      g.addColorStop(0.55, '#3a3f9e');
      g.addColorStop(1, '#f0a6a0');
      ctx.fillStyle = g;
      ctx.fillRect(0, 0, W, H);
      ctx.fillStyle = 'rgba(255,255,255,0.75)';
      for (let i = 0; i < 70; i++) {
        const x = (i * 197.3) % W;
        const y = (i * 91.7 + 17) % (H * 0.6);
        const r = (i % 3) + 0.6;
        ctx.beginPath();
        ctx.arc(x, y, r, 0, Math.PI * 2);
        ctx.fill();
      }
      ctx.fillStyle = 'rgba(12, 14, 42, 0.85)';
      ctx.beginPath();
      ctx.ellipse(W * 0.5, H + H * 0.22, W * 0.85, H * 0.36, 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    } else {
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, canvas.width, canvas.height);
      // 以整屏 CSS 坐标作画，但只光栅化角色包围盒区域
      ctx.setTransform(dpr, 0, 0, dpr, -boxX * dpr, -boxY * dpr);
    }

    const hop = clickPulseAt > 0 ? Math.max(0, 26 * Math.sin(Math.min(1, (t - clickPulseAt) / 0.45) * Math.PI)) : 0;
    ctx.save();
    ctx.translate(cx, groundY);
    drawCharacter(ctx, t, s, { hop });
    ctx.restore();

    if (clickPulseAt > 0 && t - clickPulseAt < 0.6) {
      const p = (t - clickPulseAt) / 0.6;
      ctx.strokeStyle = 'rgba(126, 240, 208, ' + (1 - p).toFixed(3) + ')';
      ctx.lineWidth = 4;
      ctx.beginPath();
      ctx.arc(cx, groundY - 170 * s, 40 + 150 * p, 0, Math.PI * 2);
      ctx.stroke();
    }
    ctx.restore();
  }

  function redrawHitCanvas(t) {
    const { s, cx, groundY, boxX, boxY, boxW, boxH } = box;
    hitCtx.setTransform(1, 0, 0, 1, 0, 0);
    hitCtx.clearRect(0, 0, hitCanvas.width, hitCanvas.height);
    hitCtx.save();
    hitCtx.translate(cx - boxX, groundY - boxY);
    drawCharacter(hitCtx, t, s, { silhouette: true });
    hitCtx.restore();
    hitReady = true;
  }

  function hitTest(lx, ly) {
    if (!hitReady) return false;
    const x = Math.floor(lx - box.boxX);
    const y = Math.floor(ly - box.boxY);
    if (x < 0 || y < 0 || x >= hitCanvas.width || y >= hitCanvas.height) return false;
    const data = hitCtx.getImageData(x, y, 1, 1).data;
    return data[3] > 24;
  }

  // ---- 帧循环 ----
  // 30fps：rAF 驱动并按间隔节流；空闲 1fps：改用 setTimeout（避免 rAF 每帧空转唤醒 CPU）
  const start = performance.now();
  let rafId = 0;
  let timerId = 0;
  let lastDraw = 0;
  let framesTotal = 0;

  function drawOnce() {
    draw((performance.now() - start) / 1000);
    framesTotal++;
  }
  function rafLoop(now) {
    rafId = 0;
    const target = state.targetFps;
    if (target <= 0) return;
    if (target <= 2) {
      startLoop();
      return;
    }
    const interval = 1000 / target;
    // 留 4ms 抖动容差：WKWebView 的 rAF 约 30Hz、Electron 约 60Hz，两者都能稳定落在目标帧率
    if (now - lastDraw >= interval - 4) {
      lastDraw = now;
      drawOnce();
    }
    rafId = requestAnimationFrame(rafLoop);
  }
  function lowLoop() {
    timerId = 0;
    const target = state.targetFps;
    if (target <= 0) return;
    if (target > 2) {
      startLoop();
      return;
    }
    drawOnce();
    timerId = setTimeout(lowLoop, 1000 / target);
  }
  function stopLoop() {
    if (rafId) {
      cancelAnimationFrame(rafId);
      rafId = 0;
    }
    if (timerId) {
      clearTimeout(timerId);
      timerId = 0;
    }
  }
  function startLoop() {
    stopLoop();
    const target = state.targetFps;
    if (target <= 0) return;
    if (target <= 2) lowLoop();
    else rafId = requestAnimationFrame(rafLoop);
  }

  let lastTotal = 0;
  setInterval(() => {
    const fps = framesTotal - lastTotal;
    lastTotal = framesTotal;
    api.reportFps(fps, framesTotal, document.hidden);
  }, 1000);

  // ---- 光标轮询 + alpha 命中测试（20Hz） ----
  let lastHit = false;
  let hitTicks = 0;
  let pollCounter = 0;
  setInterval(async () => {
    pollCounter++;
    if (!cfg.hittest || state.targetFps <= 0) {
      if (lastHit) {
        lastHit = false;
        api.setHit(false);
      }
      return;
    }
    // 低帧率（空闲 1fps）时降低光标轮询频率，减少无谓唤醒
    if (state.targetFps <= 1 && pollCounter % 5 !== 0) return;
    hitTicks++;
    if (hitTicks % 10 === 1) redrawHitCanvas((performance.now() - start) / 1000);
    try {
      const cursor = await api.cursor();
      const lx = cursor.x - window.screenX;
      const ly = cursor.y - window.screenY;
      const hit = hitTest(lx, ly);
      if (hit !== lastHit) {
        lastHit = hit;
        api.setHit(hit);
        api.log('hit->' + hit + ' at ' + Math.round(lx) + ',' + Math.round(ly));
      }
    } catch (err) {
      /* 主进程退出时忽略 */
    }
  }, 50);

  window.addEventListener('mousedown', (e) => {
    clickCount++;
    clickPulseAt = (performance.now() - start) / 1000;
    api.reportClick(Math.round(e.clientX), Math.round(e.clientY));
  });

  api.onState((s) => {
    state = s;
    startLoop();
  });

  api.getConfig().then((c) => {
    cfg = c;
    document.body.classList.toggle('wallpaper', c.mode === 'wallpaper');
    resize();
    api.log('renderer-ready mode=' + c.mode + ' ' + W + 'x' + H + ' dpr=' + dpr + ' box=' + box.boxW + 'x' + box.boxH
      + ' | security: typeof require=' + typeof require + ' typeof process=' + typeof process + ' typeof module=' + typeof module + ' bridge=' + typeof window.m0);
    startLoop();
  });

  document.addEventListener('visibilitychange', () => {
    api.log('visibilitychange hidden=' + document.hidden);
  });
})();
