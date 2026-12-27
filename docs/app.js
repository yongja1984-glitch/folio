'use strict';
const $ = (id) => document.getElementById(id);
const el = (tag, props = {}, ...children) => {
  const node = Object.assign(document.createElement(tag), props);
  node.append(...children.filter((c) => c != null));
  return node;
};

// ---------- 저장 (이 기기 안에만) ----------
const database = new Promise((resolve, reject) => {
  const request = indexedDB.open('folio', 1);
  request.onupgradeneeded = () => {
    request.result.createObjectStore('meta', { keyPath: 'id' });
    request.result.createObjectStore('body');
    request.result.createObjectStore('store');
  };
  request.onsuccess = () => resolve(request.result);
  request.onerror = () => reject(request.error);
});
async function transact(names, mode, work) {
  const db = await database;
  return new Promise((resolve, reject) => {
    const tx = db.transaction(names, mode);
    let request;
    tx.oncomplete = () => resolve(request && request.result);
    tx.onerror = tx.onabort = () => reject(tx.error);
    request = work(...names.map((n) => tx.objectStore(n)));
  });
}

let books = [];
const save = (book) => transact(['meta'], 'readwrite', (meta) => meta.put(book));

// ---------- 가져오기 ----------
function decode(buffer) {
  const head = new TextDecoder('latin1').decode(buffer.slice(0, 4096));
  const bytes = new Uint8Array(buffer, 0, Math.min(3, buffer.byteLength));
  const utf16 = bytes[0] === 0xff && bytes[1] === 0xfe ? 'utf-16le' : bytes[0] === 0xfe && bytes[1] === 0xff ? 'utf-16be' : null;
  if (utf16) return new TextDecoder(utf16).decode(buffer);
  try { return new TextDecoder('utf-8', { fatal: true }).decode(buffer); } catch {}
  const declared = /charset\s*=\s*["']?([\w-]+)/i.exec(head);
  try { return new TextDecoder(declared && !/utf-?8/i.test(declared[1]) ? declared[1] : 'euc-kr').decode(buffer); } catch {}
  return new TextDecoder().decode(buffer);
}

function titleOf(html, name) {
  const found = /<title[^>]*>([\s\S]*?)<\/title>/i.exec(html);
  const text = found ? new DOMParser().parseFromString(found[1], 'text/html').body.textContent.replace(/\s+/g, ' ').trim() : '';
  return text || name.replace(/\.[^.]+$/, '');
}

// 파일에서 많이 쓴 색으로 표지를 만듭니다.
function palette(html) {
  const counts = new Map();
  for (const [, hex] of html.slice(0, 400000).matchAll(/[:\s,("']#([0-9a-f]{6}|[0-9a-f]{3})\b/gi)) {
    const full = (hex.length === 3 ? hex.replace(/./g, '$&$&') : hex).toLowerCase();
    counts.set(full, (counts.get(full) || 0) + 1);
  }
  const colors = [];
  for (const [hex, count] of counts) {
    const [r, g, b] = [0, 2, 4].map((i) => parseInt(hex.slice(i, i + 2), 16));
    const max = Math.max(r, g, b), min = Math.min(r, g, b), light = (max + min) / 510;
    if (max - min > 45 && light > 0.1 && light < 0.86) colors.push({ r, g, b, light, count });
  }
  colors.sort((a, b) => b.count - a.count);
  const picked = [];
  for (const c of colors) {
    if (picked.every((p) => Math.abs(p.r - c.r) + Math.abs(p.g - c.g) + Math.abs(p.b - c.b) > 90)) picked.push(c);
    if (picked.length === 4) break;
  }
  const css = (c, k = 1) => `rgb(${[c.r, c.g, c.b].map((v) => Math.round(v * k)).join(' ')})`;
  if (!picked.length) return null;
  // 흰 글자가 잘 보이도록 바탕색은 충분히 어둡게 맞춥니다.
  const base = picked[0];
  const luminance = [base.r, base.g, base.b]
    .map((v) => (v / 255) ** 2.2)
    .reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0);
  return { base: css(base, luminance > 0.1 ? (0.1 / luminance) ** (1 / 2.2) : 1), dots: picked.slice(1).map((c) => css(c)) };
}
const FALLBACK = ['#33455d', '#6b3a33', '#2d4f47', '#745a33', '#4b3e5c', '#45474c'];

function hasLocalFiles(html) {
  const pattern = /<(?:img|script|link|source|video|audio|iframe)\b[^>]*?\s(?:src|href)\s*=\s*["']([^"'#?]{1,300})/gi;
  return [...html.matchAll(pattern)].some(([, url]) => !/^\s*(?:[a-z][a-z0-9+.-]*:|\/\/)/i.test(url));
}

async function importFiles(files) {
  const added = [];
  let updated = 0, failed = 0, partial = false;
  for (const file of files) {
    if (!/\.x?html?$/i.test(file.name) && file.type !== 'text/html') { failed++; continue; }
    try {
      const html = decode(await file.arrayBuffer());
      const title = titleOf(html, file.name);
      // 이름과 제목이 모두 같으면 새 버전으로 보고 내용만 바꿉니다.
      const old = books.find((b) => b.name === file.name && b.title === title);
      const book = {
        ...(old || { id: crypto.randomUUID ? crypto.randomUUID() : Date.now() + '-' + Math.random(), favorite: false, fit: 'auto', openedAt: 0, progress: null }),
        name: file.name, title, size: file.size, addedAt: Date.now(), palette: palette(html),
      };
      await transact(['meta', 'body'], 'readwrite', (meta, body) => { meta.put(book); body.put(html, book.id); });
      if (old) { updated++; books[books.indexOf(old)] = book; } else books.push(book);
      added.push(book);
      partial = partial || hasLocalFiles(html);
    } catch (error) {
      console.error(error);
      failed++;
      if (error && error.name === 'QuotaExceededError') { toast('저장 공간이 부족해 더 넣지 못했습니다.'); break; }
    }
  }
  render();
  if (navigator.storage && navigator.storage.persist) navigator.storage.persist().catch(() => {});
  if (failed) toast(`${failed}개는 넣지 못했습니다. HTML 파일인지 확인해 주세요.`);
  else if (partial) toast('이미지나 CSS가 별도 파일이라 일부가 안 보일 수 있습니다.');
  else if (updated) toast(`${updated}개를 새 내용으로 바꿨습니다.`);
  if (added.length === 1 && files.length === 1) open(added[0].id);
}

// ---------- 서가 ----------
function when(time) {
  if (!time) return '새 파일';
  const date = new Date(time), today = new Date();
  const days = Math.round((new Date(today).setHours(0, 0, 0, 0) - new Date(date).setHours(0, 0, 0, 0)) / 864e5);
  if (days <= 0) return '오늘';
  if (days === 1) return '어제';
  const text = `${date.getMonth() + 1}월 ${date.getDate()}일`;
  return date.getFullYear() === today.getFullYear() ? text : `${date.getFullYear()}년 ${text}`;
}
const percent = (value) => (value == null ? '' : Math.round(value * 100) + '%');

function cover(book) {
  const node = el('span', { className: 'cover' }, el('b', { textContent: book.title }));
  const seed = [...book.name].reduce((sum, c) => (sum * 31 + c.codePointAt(0)) >>> 0, 0);
  node.style.setProperty('--c', book.palette ? book.palette.base : FALLBACK[seed % FALLBACK.length]);
  const dots = el('i');
  for (const color of (book.palette && book.palette.dots) || []) {
    const dot = el('u');
    dot.style.setProperty('--d', color);
    dots.append(dot);
  }
  node.append(dots);
  node.setAttribute('aria-hidden', 'true');
  return node;
}

function bookCell(book) {
  const opener = el('button', { onclick: () => open(book.id) }, cover(book), el('span', { className: 'name', textContent: book.title }));
  const state = el('span', { textContent: book.openedAt ? percent(book.progress) || when(book.openedAt) : '새 파일' });
  if (book.favorite) state.append(el('span', { className: 'star', textContent: '★', title: '즐겨찾기' }));
  const more = el('button', { onclick: () => bookMenu(book) });
  more.innerHTML = '<svg viewBox="0 0 20 20" class="dots" aria-hidden="true"><path d="M4.500 10h.01M10 10h.01M15.500 10h.01"/></svg>';
  more.setAttribute('aria-label', book.title + ' 메뉴');
  return el('div', { className: 'book' }, opener, el('div', { className: 'foot' }, state, more));
}

function shelf(title, list) {
  return list.length ? [el('h2', { textContent: title }), el('div', { className: 'grid' }, ...list.map(bookCell))] : [];
}

function render() {
  const content = $('content');
  const words = $('query').value.toLowerCase().split(/\s+/).filter(Boolean);
  $('search').hidden = books.length < 7 && !words.length;
  const latest = (b) => Math.max(b.openedAt || 0, b.addedAt);
  const sorted = [...books].sort((a, b) => latest(b) - latest(a));

  if (!books.length) {
    content.replaceChildren(el('div', { className: 'empty' },
      el('h2', { textContent: '첫 HTML을 넣어 보세요' }),
      el('p', { textContent: '고른 파일은 이 기기 안에만 저장되고 인터넷에 올라가지 않습니다.' }),
      el('button', { className: 'primary', textContent: 'HTML 파일 고르기', onclick: pick })));
    return;
  }
  if (words.length) {
    const found = sorted.filter((b) => words.every((w) => (b.title + ' ' + b.name).toLowerCase().normalize('NFC').includes(w.normalize('NFC'))));
    content.replaceChildren(found.length
      ? el('div', { className: 'grid' }, ...found.map(bookCell))
      : el('p', { className: 'none', textContent: '찾는 파일이 없습니다.' }));
    return;
  }
  const parts = [];
  const recent = sorted.filter((b) => b.openedAt).sort((a, b) => b.openedAt - a.openedAt)[0];
  if (recent) {
    parts.push(el('button', { className: 'continue', onclick: () => open(recent.id) }, cover(recent),
      el('span', {}, el('small', { textContent: '이어 보기' }), el('strong', { textContent: recent.title }),
        el('span', { className: 'meta', textContent: [percent(recent.progress), when(recent.openedAt)].filter(Boolean).join(' · ') }))));
  }
  const favorites = sorted.filter((b) => b.favorite);
  parts.push(...shelf('즐겨찾기', favorites), ...shelf(favorites.length ? '모든 파일' : '보관함', sorted));
  content.replaceChildren(...parts);
}

// ---------- 메뉴 ----------
function sheet(title, items, note) {
  const box = $('sheet');
  if (box.open) box.close();
  box.replaceChildren(el('h3', { textContent: title }));
  if (note) box.append(el('p', { textContent: note }));
  for (const [label, action, kind, mark] of items) {
    box.append(el('button', { className: kind || '', onclick: () => { box.close(); action(); } }, el('span', { textContent: label }), mark ? el('span', { textContent: '✓' }) : null));
  }
  box.append(el('button', { className: 'cancel', textContent: '취소', onclick: () => box.close() }));
  box.showModal();
}
$('sheet').onclick = (event) => { if (event.target === $('sheet')) $('sheet').close(); };

const shareItem = (book) => [ '파일 내보내기', () => shareBook(book) ];
const favoriteItem = (book) => [book.favorite ? '즐겨찾기 해제' : '즐겨찾기', async () => {
  book.favorite = !book.favorite;
  await save(book);
  render();
}];

function bookMenu(book) {
  sheet(book.title, [favoriteItem(book), shareItem(book), ['삭제', () => confirmDelete(book), 'danger']], book.name);
}
function confirmDelete(book) {
  sheet('서가에서 삭제할까요?', [['삭제', async () => {
    await transact(['meta', 'body', 'store'], 'readwrite', (meta, body, store) => { meta.delete(book.id); body.delete(book.id); store.delete(book.id); });
    books = books.filter((b) => b !== book);
    render();
  }, 'danger']], `‘${book.name}’ 사본과 그 안에서 저장한 내용이 지워집니다. 원본 파일은 그대로 남습니다.`);
}
async function shareBook(book) {
  const html = await transact(['body'], 'readonly', (body) => body.get(book.id));
  // 글자 표시가 다른 파일도 깨지지 않도록 UTF-8 표시를 붙입니다.
  const file = new File(['\ufeff', html.replace(/^\ufeff/, '')], book.name, { type: 'text/html' });
  if (navigator.canShare && navigator.canShare({ files: [file] })) {
    try { await navigator.share({ files: [file] }); return; } catch (error) { if (error.name === 'AbortError') return; }
  }
  const link = el('a', { href: URL.createObjectURL(file), download: book.name });
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 60000);
}

// ---------- 뷰어 ----------
let entry = null; // 지금 연 화면의 방문 기록 표시
let page = null; // { book, frame, token, width }
const FIT = { auto: '자동 맞춤', original: '원본 그대로', desktop: 'PC 화면' };

async function open(id) {
  const book = books.find((b) => b.id === id);
  if (!book) return;
  try {
    const [html, store] = await Promise.all([
      transact(['body'], 'readonly', (body) => body.get(id)),
      transact(['store'], 'readonly', (s) => s.get(id)),
    ]);
    if (html == null) throw new Error('missing');
    show(book, html, store || {});
  } catch (error) {
    console.error(error);
    toast('파일을 열지 못했습니다. 다시 넣어 주세요.');
  }
}

function show(book, html, store) {
  const first = !page;
  if (page) page.frame.remove();
  const token = Math.random().toString(36).slice(2) + Date.now();
  const frame = el('iframe', { title: book.title });
  // allow-same-origin을 주지 않아야 여는 HTML이 서가의 다른 파일에 접근하지 못합니다.
  frame.setAttribute('sandbox', 'allow-scripts allow-forms allow-modals allow-popups allow-popups-to-escape-sandbox allow-downloads allow-pointer-lock');
  frame.setAttribute('allow', 'fullscreen; autoplay; clipboard-write');
  // 화면 폭 설정이 없는 옛 문서는 사파리처럼 980px 폭으로 엽니다.
  const responsive = /<meta[^>]+name\s*=\s*["']?viewport/i.test(html);
  const width = book.fit === 'desktop' ? 1280 : book.fit === 'auto' && !responsive ? 980 : 0;
  page = { book, frame, token, width, html, progress: book.progress, moved: false };
  $('heading').firstElementChild.textContent = book.title;
  $('heading').lastElementChild.textContent = '';
  $('viewer').hidden = false;
  document.body.classList.add('reading');
  setZoom(true);
  if (first) {
    setFull(matchMedia('(orientation: landscape) and (max-height: 500px)').matches);
    entry = token;
    history.pushState({ reading: entry }, '');
  }
  frame.srcdoc = withHelper(html, { token, store });
  $('stage').append(frame);
  layout();
  book.openedAt = Date.now();
  save(book).catch(console.error);
}

function layout() {
  if (!page) return;
  const { clientWidth: w, clientHeight: h } = $('stage');
  const width = Math.max(page.width, w), scale = w / width;
  Object.assign(page.frame.style, { width: width + 'px', height: h / scale + 'px', transform: scale === 1 ? '' : `scale(${scale})` });
}

window.addEventListener('message', (event) => {
  if (!page || event.source !== page.frame.contentWindow || !event.data || event.data.folio !== page.token) return;
  const { type, value } = event.data;
  const { book } = page;
  if (type === 'size') {
    // PC용으로 넓게 만든 자료만 화면 폭에 맞춰 줄입니다.
    if (book.fit !== 'original' && value.content >= 1000 && value.content <= 8000 && value.content > value.view * 1.15) {
      page.width = Math.ceil(value.content);
      layout();
    }
  } else if (type === 'ready') {
    page.frame.contentWindow.postMessage({ folio: page.token, type: 'resume', value: page.progress || 0 }, '*');
  } else if (type === 'scroll') {
    book.progress = typeof value === 'number' ? value : null;
    $('heading').lastElementChild.textContent = percent(book.progress);
    clearTimeout(page.timer);
    page.timer = setTimeout(() => save(book).catch(console.error), 400);
  } else if (type === 'store') {
    const id = book.id;
    transact(['store'], 'readwrite', (s) => s.put(value, id)).catch(console.error);
  } else if (type === 'link') {
    let name = String(value).split(/[?#]/)[0].split('/').pop();
    try { name = decodeURIComponent(name); } catch {}
    const target = books.find((b) => b.name.normalize('NFC') === name.normalize('NFC'));
    if (target) open(target.id); else toast(`연결된 파일 ‘${name}’이 서가에 없습니다.`);
  }
});

function hideViewer() {
  if (!page) return;
  clearTimeout(page.timer);
  save(page.book).catch(console.error);
  page.frame.remove();
  page = null;
  $('viewer').hidden = true;
  document.body.classList.remove('reading');
  setZoom(false);
  render();
}
$('close').onclick = () => {
  hideViewer();
  if (history.state && history.state.reading) history.back();
};
// 여는 HTML이 스스로 기록을 남겨도, 지금 연 화면의 기록을 벗어나면 닫습니다.
window.addEventListener('popstate', () => { if (!(history.state && history.state.reading === entry)) hideViewer(); });

// 서가에서는 화면을 고정하고, 읽을 때만 두 손가락 확대를 허용합니다.
function setZoom(on) {
  $('viewport').content = 'width=device-width, initial-scale=1, viewport-fit=cover' + (on ? '' : ', maximum-scale=1');
}
function setFull(on) {
  $('viewer').classList.toggle('full', on);
  $('restore').hidden = !on;
  layout();
}
$('full').onclick = () => setFull(true);
$('restore').onclick = () => setFull(false);
matchMedia('(orientation: landscape) and (max-height: 500px)').addEventListener('change', (event) => { if (page) setFull(event.matches); });
new ResizeObserver(layout).observe($('stage'));

$('more').onclick = () => {
  const { book } = page;
  sheet(book.title, [
    favoriteItem(book),
    ['화면 맞춤', () => sheet('화면 맞춤', Object.entries(FIT).map(([key, label]) => [label, async () => {
      book.fit = key;
      await save(book);
      open(book.id);
    }, '', book.fit === key]))],
    ['새로고침', () => open(book.id)],
    shareItem(book),
  ]);
};

// ---------- 시작 ----------
let toastTimer;
function toast(text) {
  $('toast').textContent = text;
  $('toast').classList.add('on');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => $('toast').classList.remove('on'), 4000);
}
function pick() { $('picker').click(); }
$('add').onclick = pick;
$('picker').onchange = async () => {
  const files = [...$('picker').files];
  $('picker').value = '';
  if (files.length) await importFiles(files);
};
$('query').oninput = render;
document.addEventListener('dragover', (event) => event.preventDefault());
document.addEventListener('drop', (event) => {
  event.preventDefault();
  if (event.dataTransfer.files.length) importFiles([...event.dataTransfer.files]);
});

const isApple = /iPhone|iPad/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
const installed = navigator.standalone || matchMedia('(display-mode: standalone)').matches;
if (isApple && !installed) {
  // 홈 화면 앱과 사파리는 저장 공간이 따로라서, 먼저 추가한 뒤 파일을 넣어야 합니다.
  $('hint').textContent = '먼저 사파리의 공유 버튼에서 ‘홈 화면에 추가’를 누르고, 홈 화면의 Folio를 열어 파일을 넣으세요. 여기서 넣은 파일은 홈 화면 앱에 보이지 않습니다.';
  $('hint').hidden = false;
}
if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(console.error);

transact(['meta'], 'readonly', (meta) => meta.getAll())
  .then((list) => { books = list || []; render(); })
  .catch((error) => {
    console.error(error);
    $('content').replaceChildren(el('p', { className: 'none', textContent: '저장 공간을 열 수 없습니다. 개인정보 보호 모드라면 끄고 다시 열어 주세요.' }));
  });
