// Signal ledger for untouched script pages (crates/memory `Signals`).
// Hooks in Browser.m:
//   installMediaHint → UnloadInstall      didCommitNavigation → UnloadReset
//   MediaHintHandler → UnloadMediaSeen    web_probe → UnloadProbe
//   web_scroll → UnloadRestoreScroll
// The ledger runs in its own content world in every frame. Page scripts can
// neither see its functions and message handler nor clear what it recorded:
// sticky marks live in the ledger's closure and in the host, and only a new
// main-frame document resets them. Any missing answer keeps the page.

// Bit values match crates/memory/src/lib.rs `signal`.
enum {
    UnloadAnswered = 1 << 0, UnloadPassive = 1 << 1, UnloadInput = 1 << 2, UnloadKeys = 1 << 3,
    UnloadFrameClick = 1 << 4, UnloadFocus = 1 << 5, UnloadEdited = 1 << 6, UnloadMedia = 1 << 7,
    UnloadCapture = 1 << 8, UnloadTransfer = 1 << 9, UnloadBeforeUnload = 1 << 10,
    UnloadFullscreen = 1 << 11, UnloadPictureInPicture = 1 << 12, UnloadRelated = 1 << 13,
    UnloadUnrestorable = 1 << 14, UnloadClick = 1 << 15,
};
static const NSTimeInterval UnloadAudioGrace = 60;
static NSTimeInterval UnloadNow(void) { return NSProcessInfo.processInfo.systemUptime; }

static WKContentWorld *UnloadWorld(void) { return [WKContentWorld worldWithName:@"ChromeRewrite.Unload"]; }

// Installed at document start in every frame, in the ledger's own world.
static NSString *const UnloadLedgerSource =
    @"(() => {"
     "\"use strict\";"
     "const sticky = new Set();"
     "const post = body => { try { window.webkit.messageHandlers.unloadSignal.postMessage(body); } catch (e) {} };"
     "const mark = kind => { if (!sticky.has(kind)) { sticky.add(kind); post(kind); } };"
    // Edits in any frame, as Chromium's kUserEdits and kFormInteractions.
     "for (const type of ['beforeinput','input','change','paste','drop','cut','submit','compositionstart'])"
     "  addEventListener(type, e => { if (e.isTrusted) mark('input'); }, true);"
    // Keys other than reading navigation and shortcuts: games, editors, players.
     "const reading = new Set(['ArrowUp','ArrowDown','ArrowLeft','ArrowRight','PageUp','PageDown','Home','End',' ',"
     "  'Tab','Escape','Shift','Control','Alt','Meta','CapsLock','Fn']);"
    // A reading key the page cancels, such as an arrow in a game, is the page's own.
     "addEventListener('keydown', e => {"
     "  if (!e.isTrusted || e.metaKey || e.ctrlKey) return;"
     "  if (!reading.has(e.key)) mark('keys');"
     "  else setTimeout(() => { if (e.defaultPrevented) mark('keys'); });"
     "}, true);"
    // A click can start a timer or change a counter that only memory holds. It
    // does not count when the browser followed a web link, to another document
    // or to a fragment of this one. A javascript: link runs page code instead,
    // and a new address set by the page itself (pushState) may hide new state.
     "const whole = u => u.split('#')[0];"
     "addEventListener('click', e => {"
     "  if (!e.isTrusted) return;"
     "  const from = location.href;"
     "  const link = (e.composedPath()[0] ?? e.target)?.closest?.('a[href],area[href]');"
     "  setTimeout(() => {"
     "    const followed = link && !e.defaultPrevented && /^https?:$/.test(link.protocol);"
     "    if (whole(location.href) !== whole(from) || !followed) mark('click');"
     "  }, 1000);"
     "}, true);"
     "let acted = false;"
     "for (const type of ['pointerdown','mousedown','touchstart','wheel','keydown'])"
     "  addEventListener(type, e => {"
     "    if (!e.isTrusted) return;"
     "    acted = true;"
     "    if (type === 'wheel' || type === 'keydown') return;"
     "    if (top !== self) mark('frame-click');"
    // Drawing, games and editors on a canvas keep their state only in memory.
     "    if ((e.composedPath()[0] ?? e.target)?.localName === 'canvas') mark('canvas');"
     "  }, {capture: true, passive: true});"
    // Set by the page-world hook below. A page can only add these.
     "addEventListener('chromerewrite-unload-veto', () => mark('beforeunload'), true);"
     "addEventListener('chromerewrite-unload-frame', () => mark('frame'), true);"
     "addEventListener('chromerewrite-unload-rawmedia', () => mark('raw-media'), true);"
    // Whether this frame really plays media now. WebKit also reports elements
    // that never played or are paused as playing. Media events reach the window
    // only from the document itself; the hook forwards those of shadow roots.
     "const frame = Math.random().toString(36).slice(2);"
     "const known = new Set();"
     "let playing = false, media = -Infinity;"
     "const scan = () => {"
     "  const roots = [document];"
     "  for (let i = 0; i < roots.length; i++)"
     "    for (const e of roots[i].querySelectorAll('*')) {"
     "      if (e.shadowRoot) roots.push(e.shadowRoot);"
     "      if (e instanceof HTMLMediaElement) known.add(e);"
     "    }"
     "};"
     "const report = () => {"
     "  let now = false;"
     "  for (const e of known) {"
     "    if (!e.isConnected) known.delete(e);"
     "    else if (!e.paused && !e.ended) now = true;"
     "  }"
     "  if (now !== playing) { playing = now; post({frame, playing}); }"
     "};"
     "const changed = () => { media = performance.now(); mark('media'); report(); };"
     "for (const type of ['play','playing','pause','ended','emptied','volumechange','seeking'])"
     "  addEventListener(type, e => {"
     "    if (!e.isTrusted) return;"
     "    if (e.target instanceof HTMLMediaElement) known.add(e.target);"
     "    changed();"
     "  }, true);"
     "addEventListener('chromerewrite-unload-shadowmedia', () => { scan(); changed(); }, true);"
    // A subframe tells the host it exists, so the probe can ask it too.
     "const hello = () => { if (top !== self) post({frame, hello: true}); };"
     "hello();"
     "addEventListener('pagehide', e => {"
     "  if (!e.isTrusted) return;"
     "  playing = false;"
     "  post({frame, playing, gone: top !== self});"
     "}, true);"
    // Restored from the back/forward cache: the host started a new ledger for
    // the page, so send everything again.
     "addEventListener('pageshow', e => {"
     "  if (e.isTrusted && e.persisted) setTimeout(() => { hello(); for (const k of sticky) post(k); report(); });"
     "}, true);"
     "const text = /^(text|search|email|url|tel|password|number|date|datetime-local|month|week|time)$/;"
     "const edited = e => {"
     "  if (e.localName === 'textarea') return e.value !== e.defaultValue;"
     "  if (e.localName === 'select') {"
     "    if (e.multiple || [...e.options].some(o => o.defaultSelected))"
     "      return [...e.options].some(o => o.selected !== o.defaultSelected);"
     "    return e.selectedIndex !== [...e.options].findIndex(o => !o.disabled);"
     "  }"
     "  if (e.type === 'checkbox' || e.type === 'radio') return e.checked !== e.defaultChecked;"
     "  if (e.type === 'file') return e.files.length > 0;"
     "  return text.test(e.type) && e.value !== e.defaultValue;"
     "};"
     "const handlers = () => !!document.querySelector('body[onbeforeunload],body[onunload],frameset[onbeforeunload],frameset[onunload]');"
    // Paused partway: the playback point would be lost.
     "const started = e => e.currentTime > 0 && !e.ended;"
     "const holding = () => {"
     "  const roots = [document];"
     "  for (let i = 0; i < roots.length; i++)"
     "    for (const e of roots[i].querySelectorAll('*')) {"
     "      if (e.shadowRoot) roots.push(e.shadowRoot);"
     "      if (e instanceof HTMLMediaElement && (!e.paused || started(e))) return true;"
     "    }"
     "  for (const e of known) if (started(e)) return true;"
     "  return false;"
     "};"
    // A reload starts sessionStorage empty, which signs some sites out. The
    // host carries the top frame's storage over, which a same-origin frame shares.
     "const stored = () => {"
     "  try { if (origin !== 'null' && origin === top.origin) return false; } catch (e) {}"
     "  try { return sessionStorage.length > 0; } catch (e) { return false; }"
     "};"
     "const fields = () => {"
     "  const roots = [document];"
     "  for (let i = 0; i < roots.length; i++)"
     "    for (const e of roots[i].querySelectorAll('*')) {"
     "      if (e.shadowRoot) roots.push(e.shadowRoot);"
     "      if (e.matches('input,textarea,select') && edited(e)) return true;"
     "    }"
     "  return false;"
     "};"
    // A frame's own scroll position is not part of the saved reading point.
     "const scrolled = () => {"
     "  if (scrollX || scrollY) return true;"
     "  const roots = [document];"
     "  for (let i = 0; i < roots.length; i++)"
     "    for (const e of roots[i].querySelectorAll('*')) {"
     "      if (e.shadowRoot) roots.push(e.shadowRoot);"
     "      if (e.scrollTop || e.scrollLeft) return true;"
     "    }"
     "  return false;"
     "};"
    // The probe asks each subframe for what only its document shows.
     "if (top !== self) {"
     "  globalThis.unloadFrameReport = () => (fields() ? 64 : 0) | (handlers() ? 1024 : 0) | (holding() ? 128 : 0) |"
     "    (stored() || scrolled() ? 16384 : 0);"
     "  return;"
     "}"
     "const editable = e => !!e && e !== document.body && e !== document.documentElement && (e.isContentEditable ||"
     "  e.matches('textarea,select,iframe,frame,object,embed') ||"
     "  (e.localName === 'input' && !/^(hidden|button|submit|reset|image|checkbox|radio|range|color)$/.test(e.type)));"
     "const active = () => { let a = document.activeElement; while (a?.shadowRoot?.activeElement) a = a.shadowRoot.activeElement; return a; };"
     "const fixed = () => [...sticky].filter(k => k !== 'media');"
    // Reading position may be restored only before the reopened page is used.
     "globalThis.unloadRestorable = () => !acted && !fixed().length;"
     "globalThis.untouchedReport = (expected, webkitPlaying) => {"
     "  let bits = 0;"
     "  for (const k of sticky)"
     "    bits |= {input: 4, canvas: 4, keys: 8, 'frame-click': 16, edited: 64, beforeunload: 1024, frame: 16384, click: 32768}[k] ?? 0;"
     "  if (performance.now() - media <= 60000) bits |= 128;"
     "  if (location.href !== expected || location.protocol !== 'https:' || document.readyState !== 'complete' ||"
     "      !document.body || document.designMode !== 'off' || !getSelection()?.isCollapsed) bits |= 16384;"
    // A PDF or image scrolls inside WebKit, so scrollY says nothing about it.
     "  if (!['text/html', 'text/plain'].includes(document.contentType)) bits |= 16384;"
    // Tab data: the host puts the top frame's sessionStorage back into the
    // reloaded tab before its scripts run. More than 256 KB keeps the page.
     "  let saved = null;"
     "  try {"
     "    let size = 0;"
     "    for (let i = 0; i < sessionStorage.length; i++) {"
     "      const k = sessionStorage.key(i), v = sessionStorage.getItem(k);"
     "      size += 2 * (k.length + v.length);"
     "      (saved ??= []).push(k, v);"
     "    }"
     "    if (size > 262144) { bits |= 16384; saved = null; }"
     "  } catch (e) { bits |= 16384; saved = null; }"
     "  if (editable(active())) bits |= 32;"
     "  if (document.fullscreenElement || document.webkitFullscreenElement) bits |= 2048;"
     "  if (document.pictureInPictureElement) bits |= 4096;"
     "  if (window.opener) bits |= 8192;"
     "  const frameTags = 'iframe,frame,frameset,object,embed';"
     "  let sourced = false;"
     "  const roots = [document];"
     "  for (let i = 0; i < roots.length && !bits; i++) {"
     "    for (const e of roots[i].querySelectorAll('*')) {"
     "      if (e.shadowRoot) roots.push(e.shadowRoot);"
     "      if (e.matches(frameTags)) bits |= 16384;"
     "      if (e.matches('input,textarea,select') && edited(e)) bits |= 64;"
     "      if (e instanceof HTMLMediaElement) {"
     "        if (e.currentSrc || e.src || e.querySelector('source')) sourced = true;"
     "        if (!e.paused || started(e) || e.webkitDisplayingFullscreen) bits |= 128;"
     "      }"
     "      if (e.localName === 'video' && e.webkitPresentationMode === 'picture-in-picture') bits |= 4096;"
     "      if (e !== document.scrollingElement && e !== document.body && e.scrollTop) bits |= 16384;"
     "    }"
     "  }"
    // WebKit hears media this walk cannot see: in a subframe, in a closed shadow
    // root or outside the document. Keep the page unless an element here explains
    // WebKit's answer and no subframe could hide another. WebKit's media session
    // says playing only while something plays, also in a declarative closed root.
     "  const session = navigator.mediaSession?.playbackState === 'playing';"
     "  if (webkitPlaying && (window.length || !sourced || session)) bits |= 128;"
     "  for (const e of known) if (started(e)) bits |= 128;"
     "  if (handlers()) bits |= 1024;"
    // Any subframe keeps the page: its document, storage and activity cannot
    // all be checked, also when it is cross-origin, sandboxed or still empty.
    // The walk above finds frames in shadow roots.
     "  if (window.length || document.querySelector(frameTags)) bits |= 16384;"
    // A state object on the current entry comes back only with WebKit's saved
    // history, which the host then keeps even for a single entry. A state that
    // cannot be read counts as one.
     "  let stateful = true;"
     "  try { stateful = history.state !== null; } catch (e) {}"
    // Only a page nothing else keeps sends its storage, as pairs of strings,
    // with the origin the host puts it back into.
     "  return [location.href, scrollX, scrollY, bits, bits & ~1024 ? null : saved, location.origin, stateful];"
     "};"
     "})();";

// Page world, every frame, document start. Notes beforeunload and unload
// handlers (addEventListener on the window, the onbeforeunload and onunload
// setters, including the body forms) and media the ledger cannot see: Web
// Audio, play() outside the document or in a shadow root, closed shadow
// roots, and media events inside any shadow root it attaches. It can only add
// a mark, which the ledger keeps; removing the handler later does not clear
// it. Wrapped natives keep their names and print as native code, also through
// another frame's Function.prototype.toString.
static NSString *const UnloadRegistrationSource =
    @"(() => {"
     "\"use strict\";"
     "const target = window, fire = EventTarget.prototype.dispatchEvent, listen = EventTarget.prototype.addEventListener;"
     "const Ev = Event, apply = Reflect.apply, construct = Reflect.construct;"
     "const define = Object.defineProperty, describe = Object.getOwnPropertyDescriptor, protoOf = Object.getPrototypeOf;"
     "const signal = name => () => { try { apply(fire, target, [new Ev(name)]); } catch (e) {} };"
     "const veto = signal('chromerewrite-unload-veto'), raw = signal('chromerewrite-unload-rawmedia');"
     "const shadowMedia = signal('chromerewrite-unload-shadowmedia'), framed = signal('chromerewrite-unload-frame');"
     "const natives = new WeakMap();"
     "const wrap = (f, trap) => { const p = new Proxy(f, {apply: trap}); natives.set(p, f); return p; };"
     "const own = Function.prototype, text = own.toString;"
     "let asking = false;"
     "own.toString = wrap(text, (f, self, args) => {"
     "  const native = natives.get(self);"
     "  if (native) return apply(f, native, args);"
    // A wrapper from another frame of this page: that frame's own mask knows it.
    // A throwing proxy trap or a revoked proxy gets the native answer.
     "  let other = null;"
     "  try {"
     "    let realm = typeof self === 'function' ? protoOf(self) : null;"
     "    while (typeof realm === 'function' && typeof protoOf(realm) === 'function') realm = protoOf(realm);"
     "    if (typeof realm === 'function' && realm !== own) other = describe(realm, 'toString')?.value;"
     "  } catch (e) {}"
     "  if (asking || typeof other !== 'function') return apply(f, self, args);"
     "  asking = true;"
     "  try { return apply(other, self, args); } finally { asking = false; }"
     "});"
     "const events = EventTarget.prototype;"
     "events.addEventListener = wrap(events.addEventListener, (add, self, args) => {"
     "  const type = String(args[0]);"
     "  if ((self === target || self == null) && (type === 'beforeunload' || type === 'unload') && args[1]) veto();"
     "  return apply(add, self, args);"
     "});"
     "const hook = (owner, name) => {"
     "  for (let o = owner; o; o = protoOf(o)) {"
     "    const d = describe(o, name);"
     "    if (!d) continue;"
     "    if (d.set && d.configurable)"
     "      define(o, name, {...d, set: wrap(d.set, (set, self, args) => { if (args[0]) veto(); return apply(set, self, args); })});"
     "    return;"
     "  }"
     "};"
     "for (const name of ['onbeforeunload', 'onunload']) {"
     "  hook(window, name);"
     "  if (window.HTMLBodyElement) hook(HTMLBodyElement.prototype, name);"
     "  if (window.HTMLFrameSetElement) hook(HTMLFrameSetElement.prototype, name);"
     "}"
     "for (const name of ['AudioContext', 'webkitAudioContext']) {"
     "  const C = window[name];"
     "  if (typeof C !== 'function') continue;"
     "  const P = new Proxy(C, {construct(f, args, next) { raw(); return construct(f, args, next); }});"
     "  natives.set(P, C);"
     "  if (C.prototype && C.prototype.constructor === C) C.prototype.constructor = P;"
     "  window[name] = P;"
     "}"
     "const media = window.HTMLMediaElement && HTMLMediaElement.prototype;"
     "if (media) media.play = wrap(media.play, (play, self, args) => {"
     "  if (self && (!self.isConnected || self.getRootNode() !== document)) raw();"
     "  return apply(play, self, args);"
     "});"
    // Media events stop at a shadow root. Forward them, and trust WebKit for a
    // closed root, which the ledger cannot look inside.
     "const element = Element.prototype;"
     "const matches = element.matches, find = element.querySelector, isShadow = r => r instanceof ShadowRoot;"
     "const rootOf = Node.prototype.getRootNode, Observer = window.MutationObserver;"
     "const observe = Observer && Observer.prototype.observe;"
     "const frameTags = 'iframe,frame,frameset,object,embed';"
    // The ledger cannot look inside a closed root, nor into a root nested in
    // one: a frame added there marks the page as one with frames.
     "const holdsFrame = n => { try { return n.nodeType === 1 && (apply(matches, n, [frameTags]) || apply(find, n, [frameTags]) !== null); } catch (e) { return true; } };"
     "const watch = root => {"
     "  try {"
     "    apply(observe, construct(Observer, [records => {"
     "      for (const r of records) for (const n of r.addedNodes) if (holdsFrame(n)) { framed(); return; }"
     "    }]), [root, {childList: true, subtree: true}]);"
     "  } catch (e) { framed(); }"
     "};"
     "if (element.attachShadow) element.attachShadow = wrap(element.attachShadow, (attach, self, args) => {"
     "  const root = apply(attach, self, args);"
     "  for (const type of ['play','playing','pause','ended','emptied','volumechange','seeking'])"
     "    apply(listen, root, [type, e => { if (e.isTrusted) shadowMedia(); }, true]);"
     "  const closed = args[0] && args[0].mode === 'closed';"
     "  if (closed) raw();"
     "  let nested = false;"
     "  try { nested = isShadow(apply(rootOf, self, [])); } catch (e) { nested = true; }"
     "  if (closed || nested) watch(root);"
     "  return root;"
     "});"
     "})();";

// Per page: sticky marks reported by any frame, when media last changed, the
// last untouched probe and whether one is in flight. Keys are weak, so closed
// pages drop out.
@interface UnloadState : NSObject
@property uint32_t marks;
@property NSTimeInterval mediaAt, probedAt;
@property BOOL probing, rawMedia;
// The last probe found a state object on the current history entry.
@property BOOL stateful;
// Frames whose ledger reports media really playing.
@property(nonatomic, strong) NSMutableSet<NSString *> *playingFrames;
// Live subframes by ledger ID, for the probe.
@property(nonatomic, strong) NSMutableDictionary<NSString *, WKFrameInfo *> *frames;
@end
@implementation UnloadState
@end
static NSMapTable<BrowserPage *, UnloadState *> *unloadStates;
static UnloadState *UnloadStateFor(BrowserPage *page) {
    if (!unloadStates) unloadStates = [NSMapTable weakToStrongObjectsMapTable];
    UnloadState *state = [unloadStates objectForKey:page];
    if (!state) {
        state = [UnloadState new];
        state.mediaAt = state.probedAt = -INFINITY;
        state.playingFrames = [NSMutableSet set];
        state.frames = [NSMutableDictionary dictionary];
        [unloadStates setObject:state forKey:page];
    }
    return state;
}

static void sampleMedia(BrowserPage *page, dispatch_group_t checks);
@interface UnloadSignalHandler : NSObject <WKScriptMessageHandler>
@end
@implementation UnloadSignalHandler
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    for (BrowserPage *page in pages.allValues) {
        if (page.view != message.webView) continue;
        UnloadState *state = UnloadStateFor(page);
        NSDictionary *body = [message.body isKindOfClass:NSDictionary.class] ? message.body : nil;
        NSString *frame = [body[@"frame"] isKindOfClass:NSString.class] ? body[@"frame"] : nil;
        if (frame && [body[@"hello"] isEqual:@YES] && !message.frameInfo.mainFrame) {
            state.frames[frame] = message.frameInfo;
            return;
        }
        if (frame && [body[@"playing"] isKindOfClass:NSNumber.class]) {
            if ([body[@"playing"] boolValue]) [state.playingFrames addObject:frame];
            else [state.playingFrames removeObject:frame];
            if ([body[@"gone"] isEqual:@YES]) [state.frames removeObjectForKey:frame];
            sampleMedia(page, nil);
            return;
        }
        if ([message.body isEqual:@"raw-media"]) { state.rawMedia = YES; sampleMedia(page, nil); return; }
        NSDictionary *bits = @{@"input": @(UnloadInput), @"canvas": @(UnloadInput), @"keys": @(UnloadKeys),
                               @"frame-click": @(UnloadFrameClick), @"edited": @(UnloadEdited), @"click": @(UnloadClick),
                               @"beforeunload": @(UnloadBeforeUnload), @"frame": @(UnloadUnrestorable), @"media": @0};
        NSNumber *bit = [message.body isKindOfClass:NSString.class] ? bits[message.body] : nil;
        // Media marks only refresh the grace period. Anything unexpected keeps the page.
        state.marks |= bit ? bit.unsignedIntValue : UnloadUnrestorable;
        if ([message.body isEqual:@"media"]) state.mediaAt = UnloadNow();
        return;
    }
}
@end

// Once per controller, from installMediaHint, which already guards that.
static void UnloadInstall(WKUserContentController *controller) {
    [controller addScriptMessageHandler:[UnloadSignalHandler new] contentWorld:UnloadWorld() name:@"unloadSignal"];
    [controller addUserScript:[[WKUserScript alloc] initWithSource:UnloadLedgerSource
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO inContentWorld:UnloadWorld()]];
    // After the ledger, so its listener exists before any page script runs.
    [controller addUserScript:[[WKUserScript alloc] initWithSource:UnloadRegistrationSource
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO inContentWorld:WKContentWorld.pageWorld]];
}

// A new main-frame document starts with a clean ledger. A message from the old
// document that arrives later only adds a mark, which keeps the page. A page
// restored from the back/forward cache sends its marks again.
static void UnloadReset(BrowserPage *page) {
    UnloadState *state = [unloadStates objectForKey:page];
    state.marks = 0;
    state.rawMedia = NO;
    state.stateful = NO;
    [state.playingFrames removeAllObjects];
    [state.frames removeAllObjects];
}

// Each live subframe's own report: edited fields and handler attributes.
// A frame removed meanwhile answers nothing; any other error is no answer.
static void UnloadAskFrames(WKWebView *web, NSArray<WKFrameInfo *> *frames, uint32_t bits, void (^done)(BOOL answered, uint32_t bits)) {
    if (!frames.count) { done(YES, bits); return; }
    NSArray *rest = [frames subarrayWithRange:NSMakeRange(1, frames.count - 1)];
    [web callAsyncJavaScript:@"return globalThis.unloadFrameReport?.() ?? null" arguments:nil
        inFrame:frames.firstObject inContentWorld:UnloadWorld() completionHandler:^(id value, NSError *error) {
            if (error && [error.domain isEqual:WKErrorDomain] && error.code == WKErrorJavaScriptInvalidFrameTarget) {
                UnloadAskFrames(web, rest, bits, done);
                return;
            }
            double reported = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : -1;
            if (error || reported < 0 || reported > UINT32_MAX || reported != floor(reported)) { done(NO, 0); return; }
            UnloadAskFrames(web, rest, bits | (uint32_t)reported, done);
        }];
}

// WebKit reports any media element with a source as playing, even one that
// never played or is paused. Believe it only when a frame's ledger sees real
// playback, or for Web Audio and media outside the document, which the
// ledger cannot inspect. This drives the speaker. Autoplay inside a shadow
// root the page did not attach through script (declarative shadow DOM) shows
// no speaker. UnloadProbe keeps such a page through WebKit's media session
// state, which a page can overwrite only to hide its own sound.
API_AVAILABLE(macos(12.0))
static BOOL UnloadAudible(BrowserPage *page, WKMediaPlaybackState webkit) {
    if (webkit != WKMediaPlaybackStatePlaying) return NO;
    // Every web view runs the ledger, so no report means no real playback.
    UnloadState *state = UnloadStateFor(page);
    return state.rawMedia || state.playingFrames.count;
}

static void UnloadMediaSeen(BrowserPage *page) {
    UnloadStateFor(page).mediaAt = UnloadNow();
}

// At most one untouched probe per page per minute: each walks the whole DOM.
static BOOL UnloadMayProbe(BrowserPage *page) {
    UnloadState *state = UnloadStateFor(page);
    return !state.probing && UnloadNow() - state.probedAt >= 60;
}

// `valid` rechecks the page after each asynchronous step. `done` runs only
// with a complete answer: bits include UnloadAnswered and every host signal.
// `entries` is the top frame's sessionStorage as key, value, key, value, or
// nil, sent only by a page no other veto keeps; `origin` its location.origin.
// WebKit's raw playback answer goes to the report, which keeps the page
// unless the top frame explains it and has no subframes.
// Smoke hook: runs just before the second look, as a page might change.
static void (^smokeProbeRecheck)(BrowserPage *page, WKWebView *web);
// One answer from the top frame's ledger, in its expected shape, or nil.
API_AVAILABLE(macos(12.0))
static void UnloadReport(BrowserPage *page, WKWebView *web, BOOL (^valid)(void), void (^got)(NSArray *value)) {
    [web requestMediaPlaybackStateWithCompletionHandler:^(WKMediaPlaybackState playback) {
        if (!valid()) { got(nil); return; }
        [web callAsyncJavaScript:@"return globalThis.untouchedReport?.(expected, playing) ?? null"
            arguments:@{@"expected": page.address ?: @"", @"playing": @(playback == WKMediaPlaybackStatePlaying)}
            inFrame:nil inContentWorld:UnloadWorld()
            completionHandler:^(id value, NSError *error) {
                if (error || !valid() || ![value isKindOfClass:NSArray.class] || [value count] != 7 ||
                    ![value[0] isEqual:page.address] || ![value[1] isKindOfClass:NSNumber.class] ||
                    ![value[2] isKindOfClass:NSNumber.class] || ![value[3] isKindOfClass:NSNumber.class] ||
                    ![value[6] isKindOfClass:NSNumber.class]) { got(nil); return; }
                double reported = [value[3] doubleValue];
                if (reported < 0 || reported > UINT32_MAX || reported != floor(reported)) { got(nil); return; }
                NSArray *entries = [value[4] isKindOfClass:NSArray.class] ? value[4] : nil;
                if ((!entries && value[4] != NSNull.null) || entries.count % 2) { got(nil); return; }
                for (id item in entries) if (![item isKindOfClass:NSString.class]) { got(nil); return; }
                NSString *origin = [value[5] isKindOfClass:NSString.class] ? value[5] : nil;
                if (entries && (!origin.length || [origin isEqual:@"null"])) { got(nil); return; }
                got(value);
            }];
    }];
}

// What only the host sees, at this moment.
static uint32_t UnloadHostBits(BrowserPage *page, WKWebView *web, UnloadState *state) {
    uint32_t bits = 0;
    if (UnloadNow() - state.mediaAt <= UnloadAudioGrace) bits |= UnloadMedia;
    if (@available(macOS 13.0, *))
        if (web.fullscreenState != WKFullscreenStateNotInFullscreen) bits |= UnloadFullscreen;
    // Entering, in or leaving page full screen, as canProbe also checks.
    if (FullscreenProtects(page)) bits |= UnloadFullscreen;
    // A pinched page would reload at 100 %, losing its sideways position.
    if (PagePinched(page)) bits |= UnloadUnrestorable;
    if (web.cameraCaptureState != WKMediaCaptureStateNone ||
        web.microphoneCaptureState != WKMediaCaptureStateNone) bits |= UnloadCapture;
    if (TransferActivity(page.load)) bits |= UnloadTransfer;
    if (LinkRelated(page)) bits |= UnloadRelated;
    // A subframe ledger has spoken: the page has frames.
    if (state.frames.count) bits |= UnloadUnrestorable;
    return bits;
}

// An answer that would release the page is checked once more just before it
// is given: the same document, the same report, no new mark, no frame and
// nothing new on the host's side. Anything else gives no answer.
API_AVAILABLE(macos(12.0))
static void UnloadProbe(BrowserPage *page, WKWebView *web, BOOL (^valid)(void),
                        void (^done)(uint32_t bits, double x, double y, NSArray<NSString *> *entries, NSString *origin)) {
    UnloadState *state = UnloadStateFor(page);
    state.probing = YES;
    state.probedAt = UnloadNow();
    uint32_t marks = state.marks;
    UnloadReport(page, web, valid, ^(NSArray *value) {
        if (!value) { state.probing = NO; return; }
        uint32_t top = [value[3] unsignedIntValue] | state.marks | UnloadAnswered;
        UnloadAskFrames(web, state.frames.allValues, top, ^(BOOL answered, uint32_t bits) {
            if (!answered || !valid()) { state.probing = NO; return; }
            bits |= UnloadHostBits(page, web, state);
            NSArray *entries = [value[4] isKindOfClass:NSArray.class] && [value[4] count] ? value[4] : nil;
            NSString *origin = [value[5] isKindOfClass:NSString.class] ? value[5] : nil;
            void (^answer)(uint32_t) = ^(uint32_t final) {
                state.probing = NO;
                state.stateful = [value[6] boolValue];
                done(final, [value[1] doubleValue], [value[2] doubleValue], entries, origin);
            };
            if (bits != UnloadAnswered) { answer(bits); return; }
            if (smoke && smokeProbeRecheck) smokeProbeRecheck(page, web);
            UnloadReport(page, web, valid, ^(NSArray *again) {
                if (!again || ![again isEqual:value] || state.marks != marks || !valid() ||
                    ([again[3] unsignedIntValue] | state.marks | UnloadAnswered | UnloadHostBits(page, web, state)) != UnloadAnswered) {
                    state.probing = NO;
                    return;
                }
                answer(UnloadAnswered);
            });
        });
    });
}

// Return a reloaded untouched page to its reading point. Late layout gets two
// more tries; any user action on the new page stops them.
static void UnloadRestoreScroll(BrowserPage *page, WKWebView *web, double x, double y) {
    [web callAsyncJavaScript:
        @"if (location.href !== expected || !globalThis.unloadRestorable?.()) return;"
         "const go = () => { if (globalThis.unloadRestorable() && Math.abs(scrollY - y) > 2) window.scrollTo(x, y); };"
         "go(); setTimeout(go, 300); setTimeout(go, 1000);"
        arguments:@{@"expected": page.address ?: @"", @"x": @(x), @"y": @(y)}
        inFrame:nil inContentWorld:UnloadWorld() completionHandler:nil];
}

// Smoke pages, defined in UnloadSmoke.h.
static NSString *UnloadSmokeHTML(NSString *address);
