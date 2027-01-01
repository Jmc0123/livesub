// Makes a video fill the page instead of the screen. Real full screen opens above the app, which would hide the captions.
// Runs before the site's own code, so the site's full screen button uses it too.
(() => {
  if (window.liveSubFill) return;
  let filled = null;
  let parents = [];
  let path = [];
  let place = [0, 0];
  let ours = false; // Enlarged with the button of the app, not with the one of the site.

  // An attribute, because sites rewrite the classes of their elements while the video plays.
  const style = document.createElement("style");
  style.textContent = `
    [data-livesub="fill"] { position: fixed !important; inset: 0 !important; width: 100vw !important; height: 100vh !important;
      max-width: none !important; max-height: none !important; margin: 0 !important; z-index: 2147483647 !important;
      background: #000 !important; }
    video[data-livesub="fill"], [data-livesub="fill"] video { width: 100% !important; height: 100% !important; left: 0 !important;
      top: 0 !important; object-fit: contain !important; }
    [data-livesub="path"] { width: 100% !important; height: 100% !important; max-height: none !important; padding: 0 !important;
      aspect-ratio: auto !important; }
    [data-livesub="parent"] { transform: none !important; filter: none !important; backdrop-filter: none !important;
      perspective: none !important; contain: none !important; container-type: normal !important;
      will-change: auto !important; z-index: 2147483647 !important; overflow: visible !important; }
    html[data-livesub] { overflow: hidden !important; }`;

  const report = () => {
    window.webkit?.messageHandlers?.fill?.postMessage(filled !== null);
    for (const name of ["fullscreenchange", "webkitfullscreenchange"]) document.dispatchEvent(new Event(name, { bubbles: true }));
    window.dispatchEvent(new Event("resize"));
  };

  const leave = () => {
    if (!filled) return;
    filled.removeAttribute("data-livesub");
    for (const parent of parents) parent.removeAttribute("data-livesub");
    for (const element of path) element.removeAttribute("data-livesub");
    filled = null;
    ours = false;
    parents = [];
    path = [];
    report();
    // The page was shorter meanwhile, which moved it. The site needs a moment to lay itself out again.
    const [x, y] = place;
    requestAnimationFrame(() => requestAnimationFrame(() => { if (!filled) window.scrollTo(x, y); }));
  };

  const fill = (element, alone = false) => {
    if (element === filled) return;
    leave();
    place = [window.scrollX, window.scrollY];
    filled = element;
    // YouTube enlarges the whole page and arranges it by itself. It already has the size it needs,
    // and the styles below would squeeze the video to nothing.
    if (element === document.documentElement || element === document.body) return report();
    (document.head || document.documentElement).append(style);
    element.dataset.livesub = "fill";
    // A transform on any parent would make "fixed" relative to that parent instead of the page.
    for (let parent = element.parentElement; parent; parent = parent.parentElement) {
      parent.dataset.livesub = "parent";
      parents.push(parent);
    }
    // Boxes around the video keep its old shape, so they have to grow with it. Not when chat is shown beside it.
    const video = largestVideo();
    if (alone && video && video !== element && element.contains(video)) {
      for (let box = video.parentElement; box && box !== element; box = box.parentElement) {
        box.dataset.livesub = "path";
        path.push(box);
      }
    }
    report();
  };

  const area = (element) => element.clientWidth * element.clientHeight;
  const largestVideo = () => [...document.querySelectorAll("video")].sort((a, b) => area(b) - area(a))[0];

  // The largest video, together with the controls the site draws over it.
  const player = () => {
    let best = largestVideo();
    if (!best || !area(best)) return null;
    const limit = area(best) * 1.2;
    while (best.parentElement && best.parentElement !== document.body && area(best.parentElement) <= limit) best = best.parentElement;
    return best;
  };

  window.liveSubFill = () => {
    if (filled) return leave();
    const found = player();
    if (!found) return;
    fill(found, true);
    ours = true;
  };

  const enter = function () {
    // The site may not know that its video is enlarged already. Its button then has to make it smaller.
    if (filled && ours) leave(); else fill(this);
    return Promise.resolve();
  };
  const exit = () => { leave(); return Promise.resolve(); };
  for (const name of ["requestFullscreen", "webkitRequestFullscreen", "webkitRequestFullScreen"]) Element.prototype[name] = enter;
  for (const name of ["webkitEnterFullscreen", "webkitEnterFullScreen"]) {
    HTMLVideoElement.prototype[name] = function () { fill(player() || this, true); };
  }
  for (const name of ["webkitExitFullscreen", "webkitExitFullScreen"]) HTMLVideoElement.prototype[name] = leave;
  for (const name of ["exitFullscreen", "webkitExitFullscreen", "webkitCancelFullScreen"]) Document.prototype[name] = exit;
  for (const name of ["fullscreenElement", "webkitFullscreenElement", "webkitCurrentFullScreenElement"]) {
    Object.defineProperty(Document.prototype, name, { configurable: true, get: () => filled });
  }
  for (const name of ["fullscreenEnabled", "webkitFullscreenEnabled"]) {
    Object.defineProperty(Document.prototype, name, { configurable: true, get: () => true });
  }
  // Sites such as Twitch change pages without loading, and may remove the filled player.
  setInterval(() => { if (filled && !filled.isConnected) leave(); }, 500);
})();
