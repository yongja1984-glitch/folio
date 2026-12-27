// 여는 HTML 안에 넣는 보조 코드.
// HTML은 서가와 분리된 공간(sandbox)에서 열리므로 다른 파일이나 서가의 내용을 볼 수 없습니다.
// 그 대신 localStorage 같은 기능이 막히기 때문에, 파일별로 따로 저장해 주는 대체 기능을 넣습니다.
function frameHelper(boot) {
  var send = function (type, value) { parent.postMessage({ folio: boot.token, type: type, value: value }, '*'); };

  function storage(initial, onChange) {
    var data = Object.assign(Object.create(null), initial);
    var api = {
      getItem: function (k) { k = String(k); return k in data ? data[k] : null; },
      setItem: function (k, v) { data[String(k)] = String(v); onChange(data); },
      removeItem: function (k) { delete data[String(k)]; onChange(data); },
      clear: function () { data = Object.create(null); onChange(data); },
      key: function (i) { var k = Object.keys(data)[i]; return k === undefined ? null : k; }
    };
    return new Proxy(api, {
      get: function (t, k) {
        if (k === 'length') return Object.keys(data).length;
        if (k in t) return t[k];
        return typeof k === 'string' && k in data ? data[k] : undefined;
      },
      set: function (t, k, v) { api.setItem(k, v); return true; },
      deleteProperty: function (t, k) { api.removeItem(k); return true; },
      has: function (t, k) { return k in t || k in data; },
      ownKeys: function () { return Object.keys(data); },
      getOwnPropertyDescriptor: function (t, k) {
        return k in data ? { value: data[k], writable: true, enumerable: true, configurable: true } : undefined;
      }
    });
  }
  function define(name, value) {
    try { Object.defineProperty(window, name, { value: value, configurable: true }); } catch (e) {}
  }
  define('localStorage', storage(boot.store, function (d) { send('store', Object.assign({}, d)); }));
  define('sessionStorage', storage({}, function () {}));

  // 주소를 바꾸는 기능은 분리된 공간에서 오류가 나므로, 오류로 화면이 멈추지 않게 합니다.
  ['pushState', 'replaceState'].forEach(function (name) {
    var original = history[name];
    history[name] = function () { try { return original.apply(history, arguments); } catch (e) {} };
  });

  document.addEventListener('click', function (event) {
    var link = event.target.closest && event.target.closest('a[href]');
    if (!link || event.defaultPrevented || link.hasAttribute('download')) return;
    var href = link.getAttribute('href').trim();
    if (href.charAt(0) === '#') {
      event.preventDefault();
      var id = href.slice(1);
      try { id = decodeURIComponent(id); } catch (e) {}
      var target = id && (document.getElementById(id) || document.getElementsByName(id)[0]);
      if (target) target.scrollIntoView(); else if (!id || id === 'top') window.scrollTo(0, 0);
      if (id) { try { location.hash = href; } catch (e) {} }
    } else if (/^https?:/i.test(href)) {
      event.preventDefault();
      window.open(href, '_blank', 'noopener');
    } else if (!/^[a-z][a-z0-9+.-]*:/i.test(href)) {
      event.preventDefault();
      send('link', href);
    }
  });

  function measure() {
    var root = document.documentElement, body = document.body;
    send('size', { content: Math.max(root.scrollWidth, body ? body.scrollWidth : 0), view: root.clientWidth });
  }
  function range() {
    var root = document.scrollingElement || document.documentElement;
    return root.scrollHeight - window.innerHeight;
  }
  var ready = false, waiting = false;
  function report() {
    waiting = false;
    var max = range();
    send('scroll', max > 60 ? Math.min(1, Math.max(0, window.scrollY / max)) : null);
  }
  window.addEventListener('scroll', function () {
    if (!ready || waiting) return;
    waiting = true;
    setTimeout(report, 150);
  }, { passive: true });

  window.addEventListener('message', function (event) {
    if (event.source !== parent || !event.data || event.data.folio !== boot.token) return;
    if (event.data.type === 'resume') {
      var at = event.data.value;
      if (at > 0.01 && at < 0.995 && window.scrollY < 40 && range() > 60) window.scrollTo(0, at * range());
      ready = true;
      report();
    }
  });
  window.addEventListener('load', function () {
    setTimeout(measure, 60);
    setTimeout(measure, 700);
    setTimeout(function () { send('ready', document.title); }, 760);
  });
}

function withHelper(html, boot) {
  var safe = JSON.stringify(boot).replace(/</g, '\\u003c').replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
  var code = '<script>(' + frameHelper.toString() + ')(' + safe + ');document.currentScript.remove()<\/script>';
  // <head> 바로 뒤, 없으면 <html>이나 문서 선언 뒤에 넣습니다.
  var spot = /<head(?:\s[^>]*)?>/i.exec(html) || /<html(?:\s[^>]*)?>/i.exec(html) || /<!doctype[^>]*>/i.exec(html);
  var at = spot ? spot.index + spot[0].length : 0;
  return html.slice(0, at) + code + html.slice(at);
}
