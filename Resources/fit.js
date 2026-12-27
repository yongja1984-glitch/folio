// 화면 맞춤: PC용으로 고정 폭(1280, 1920 등)으로 만든 HTML을 화면 폭에 맞춰 줄여 보여 줍니다.
// __MODE__ 자리에는 앱이 auto 또는 desktop을 넣습니다.
(function () {
  var mode = '__MODE__';

  function setWidth(width) {
    var meta = document.querySelector('meta[name="viewport"]');
    if (!meta) {
      meta = document.createElement('meta');
      meta.name = 'viewport';
      (document.head || document.documentElement).appendChild(meta);
    }
    var value = 'width=' + width;
    if (meta.getAttribute('content') !== value) meta.setAttribute('content', value);
  }

  function contentWidth() {
    var body = document.body ? document.body.scrollWidth : 0;
    return Math.max(document.documentElement.scrollWidth, body);
  }

  function fit() {
    var width = contentWidth();
    var view = document.documentElement.clientWidth || window.innerWidth;
    // 표 하나가 조금 넘치는 정도로는 줄이지 않고, 확실히 PC 폭일 때만 맞춥니다.
    if (width >= 1000 && width > view * 1.15) setWidth(width);
  }

  if (mode === 'desktop') setWidth(1280);
  requestAnimationFrame(fit);
  window.addEventListener('load', function () { setTimeout(fit, 60); });
})();
