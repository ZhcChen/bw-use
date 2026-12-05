import Foundation

/// 在页面（及 iframe、Worker）任何脚本之前执行的指纹脚本。
///
/// 只覆盖 CDP 原生接口管不到的属性：屏幕、像素比、内存、触控点、DNT、网络信息、WebGL 厂商与渲染器、
/// Canvas / 音频噪声、媒体设备、字体检测。UA 与 Client Hints、语言、时区、CPU 核心由 CDP 的 Emulation 接口处理。
///
/// - 噪声由种子与数据位置决定：同一浏览器重复读取结果一致，不同浏览器不同；
/// - 改写过的函数在 `Function.prototype.toString` 下仍显示为原生代码。
enum FingerprintScript {
    static func make(_ fingerprint: Fingerprint) -> String {
        let config: [String: Any] = [
            "screenWidth": fingerprint.screenWidth,
            "screenHeight": fingerprint.screenHeight,
            "devicePixelRatio": fingerprint.devicePixelRatio,
            "hardwareConcurrency": fingerprint.hardwareConcurrency,
            "deviceMemory": fingerprint.deviceMemory,
            "maxTouchPoints": fingerprint.maxTouchPoints,
            "doNotTrack": fingerprint.doNotTrack.map { $0 as Any } ?? NSNull(),
            "platform": fingerprint.platform,
            "webglVendor": fingerprint.webglVendor,
            "webglRenderer": fingerprint.webglRenderer,
            "canvasSeed": fingerprint.canvasNoiseSeed.map { $0 as Any } ?? NSNull(),
            "audioSeed": fingerprint.audioNoiseSeed.map { $0 as Any } ?? NSNull(),
            "connectionType": fingerprint.connectionType,
            "connectionDownlink": fingerprint.connectionDownlink,
            "connectionRtt": fingerprint.connectionRtt,
            "media": [
                "audioinput": fingerprint.mediaDevices.audioinput,
                "videoinput": fingerprint.mediaDevices.videoinput,
                "audiooutput": fingerprint.mediaDevices.audiooutput,
            ],
            "fonts": fingerprint.fonts,
        ]
        let json = (try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "(() => {\nconst fp = \(json);\n\(body)\n})();"
    }

    private static let body = #"""
    'use strict';
    const G = globalThis;
    if (G.__bwFp) return;
    try { Object.defineProperty(G, '__bwFp', { value: true, enumerable: false }); } catch (e) {}

    // 改写过的函数在 toString 下显示为原生代码
    const nativeNames = new WeakMap();
    const fnToString = Function.prototype.toString;
    const toStringProxy = function toString() {
      const name = nativeNames.get(this);
      if (name !== undefined) return 'function ' + name + '() { [native code] }';
      return fnToString.call(this);
    };
    nativeNames.set(toStringProxy, 'toString');
    Object.defineProperty(Function.prototype, 'toString', { value: toStringProxy, writable: true, configurable: true });
    const mark = (fn, name) => { nativeNames.set(fn, name); return fn; };

    const defineGetter = (proto, prop, value) => {
      if (!proto) return;
      const desc = Object.getOwnPropertyDescriptor(proto, prop);
      if (desc && !desc.configurable) return;
      const getter = mark(function () { return value; }, 'get ' + prop);
      Object.defineProperty(proto, prop, { get: getter, set: undefined, enumerable: desc ? desc.enumerable : true, configurable: true });
    };
    const wrap = (proto, prop, make) => {
      if (!proto || typeof proto[prop] !== 'function') return;
      const original = proto[prop];
      const replaced = make(original);
      mark(replaced, prop);
      Object.defineProperty(replaced, 'length', { value: original.length });
      Object.defineProperty(proto, prop, { value: replaced, writable: true, enumerable: false, configurable: true });
    };

    // 由种子与位置决定的伪随机（mulberry32 + 混合）
    const hash = (seed, i) => {
      let t = (seed ^ Math.imul(i + 0x9e3779b9, 0x85ebca6b)) >>> 0;
      t = Math.imul(t ^ (t >>> 15), t | 1);
      t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };

    // ---- Navigator（页面与 Worker） ----
    const navProto = G.Navigator ? Navigator.prototype : (G.WorkerNavigator ? WorkerNavigator.prototype : null);
    defineGetter(navProto, 'platform', fp.platform);
    defineGetter(navProto, 'hardwareConcurrency', fp.hardwareConcurrency);
    defineGetter(navProto, 'deviceMemory', fp.deviceMemory);
    if (G.Navigator) {
      defineGetter(Navigator.prototype, 'maxTouchPoints', fp.maxTouchPoints);
      defineGetter(Navigator.prototype, 'doNotTrack', fp.doNotTrack);
    }

    // ---- 网络信息 ----
    if (G.NetworkInformation) {
      defineGetter(NetworkInformation.prototype, 'effectiveType', fp.connectionType === 'wifi' || fp.connectionType === 'ethernet' ? '4g' : fp.connectionType);
      defineGetter(NetworkInformation.prototype, 'downlink', fp.connectionDownlink);
      defineGetter(NetworkInformation.prototype, 'rtt', fp.connectionRtt);
    }

    // ---- WebGL（页面、Worker 里的 OffscreenCanvas 都走同一原型） ----
    const patchGL = (proto) => wrap(proto, 'getParameter', (orig) => function getParameter(p) {
      if (p === 0x9245) return fp.webglVendor;   // UNMASKED_VENDOR_WEBGL
      if (p === 0x9246) return fp.webglRenderer; // UNMASKED_RENDERER_WEBGL
      return orig.apply(this, arguments);
    });
    if (G.WebGLRenderingContext) patchGL(WebGLRenderingContext.prototype);
    if (G.WebGL2RenderingContext) patchGL(WebGL2RenderingContext.prototype);

    // ---- Canvas 噪声：对读出的像素按位置加 ±1 扰动，不改画布本身 ----
    if (fp.canvasSeed !== null) {
      const noisy = (data) => {
        for (let i = 0; i < data.length; i += 4) {
          if (data[i + 3] === 0) continue;
          const r = hash(fp.canvasSeed, i);
          if (r < 0.1) data[i] = data[i] ^ 1;
          else if (r < 0.2) data[i + 1] = data[i + 1] ^ 1;
        }
        return data;
      };
      const ctx2d = G.CanvasRenderingContext2D && CanvasRenderingContext2D.prototype;
      const offCtx = G.OffscreenCanvasRenderingContext2D && OffscreenCanvasRenderingContext2D.prototype;
      const origGetImageData = ctx2d ? ctx2d.getImageData : (offCtx ? offCtx.getImageData : null);
      [ctx2d, offCtx].forEach((proto) => wrap(proto, 'getImageData', (orig) => function getImageData() {
        const image = orig.apply(this, arguments);
        noisy(image.data);
        return image;
      }));
      // toDataURL / toBlob：在一份拷贝上加噪声后导出，原画布不变
      const exportNoisy = (canvas, exporter) => {
        try {
          const w = canvas.width, h = canvas.height;
          if (!w || !h || !origGetImageData) return exporter(canvas);
          const src = canvas.getContext('2d', { willReadFrequently: true });
          if (!src) return exporter(canvas);
          const copy = document.createElement('canvas');
          copy.width = w; copy.height = h;
          const dst = copy.getContext('2d');
          const image = origGetImageData.call(src, 0, 0, w, h);
          noisy(image.data);
          dst.putImageData(image, 0, 0);
          return exporter(copy);
        } catch (e) { return exporter(canvas); }
      };
      if (G.HTMLCanvasElement) {
        const proto = HTMLCanvasElement.prototype;
        const origToDataURL = proto.toDataURL, origToBlob = proto.toBlob;
        wrap(proto, 'toDataURL', () => function toDataURL() {
          const args = arguments;
          return exportNoisy(this, (c) => origToDataURL.apply(c, args));
        });
        wrap(proto, 'toBlob', () => function toBlob() {
          const args = arguments;
          return exportNoisy(this, (c) => origToBlob.apply(c, args));
        });
      }
    }

    // ---- 音频噪声：读取时按位置加极小扰动 ----
    if (fp.audioSeed !== null && G.AudioBuffer) {
      const touched = new WeakSet();
      wrap(AudioBuffer.prototype, 'getChannelData', (orig) => function getChannelData(channel) {
        const data = orig.apply(this, arguments);
        if (!touched.has(data)) {
          touched.add(data);
          for (let i = 0; i < data.length; i += 97) data[i] += (hash(fp.audioSeed, i + channel) - 0.5) * 1e-7;
        }
        return data;
      });
      if (G.AnalyserNode) {
        wrap(AnalyserNode.prototype, 'getFloatFrequencyData', (orig) => function getFloatFrequencyData(array) {
          orig.apply(this, arguments);
          for (let i = 0; i < array.length; i += 1) array[i] += (hash(fp.audioSeed, i) - 0.5) * 1e-4;
        });
      }
    }

    // 以下只在页面里存在
    if (!G.document) return;

    // ---- 屏幕与像素比 ----
    if (G.Screen) {
      defineGetter(Screen.prototype, 'width', fp.screenWidth);
      defineGetter(Screen.prototype, 'height', fp.screenHeight);
      defineGetter(Screen.prototype, 'availWidth', fp.screenWidth);
      defineGetter(Screen.prototype, 'availHeight', fp.screenHeight - (fp.platform === 'MacIntel' ? 25 : 40));
      defineGetter(Screen.prototype, 'colorDepth', 24);
      defineGetter(Screen.prototype, 'pixelDepth', 24);
    }
    defineGetter(G, 'devicePixelRatio', fp.devicePixelRatio);

    // ---- 媒体设备数量 ----
    if (G.MediaDevices) {
      wrap(MediaDevices.prototype, 'enumerateDevices', (orig) => function enumerateDevices() {
        return orig.apply(this, arguments).then((real) => {
          const out = [];
          const make = (kind, n) => {
            const same = real.filter((d) => d.kind === kind);
            for (let i = 0; i < n; i++) out.push(same[i] || same[0] || { deviceId: '', groupId: '', kind, label: '', toJSON() { return { deviceId: '', groupId: '', kind, label: '' }; } });
          };
          make('audioinput', fp.media.audioinput);
          make('videoinput', fp.media.videoinput);
          make('audiooutput', fp.media.audiooutput);
          return out;
        });
      });
    }

    // ---- 字体检测：不在指纹字体列表里的字体报告为不可用 ----
    if (G.FontFaceSet && fp.fonts.length) {
      const allowed = new Set(fp.fonts.map((f) => f.toLowerCase()));
      const generic = new Set(['serif', 'sans-serif', 'monospace', 'cursive', 'fantasy', 'system-ui']);
      wrap(FontFaceSet.prototype, 'check', (orig) => function check(font) {
        const families = String(font).replace(/^.*?\d+(px|pt|em|rem|%)\s*(\/\s*\S+\s*)?/, '').split(',')
          .map((s) => s.trim().replace(/^['"]|['"]$/g, '').toLowerCase()).filter(Boolean);
        if (families.length && families.every((f) => !generic.has(f) && !allowed.has(f))) return false;
        return orig.apply(this, arguments);
      });
    }
    """#
}
