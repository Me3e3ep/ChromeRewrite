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
    UnloadUnrestorable = 1 << 14,
};
static const NSTimeInterval UnloadAudioGrace = 60;
static NSTimeInterval UnloadNow(void) { return NSProcessInfo.processInfo.systemUptime; }

static WKContentWorld *UnloadWorld(void) { return [WKContentWorld worldWithName:@"ChromeRewrite.Unload"]; }

// Installed at document start in every frame, in the ledger's own world.
static NSString *const UnloadLedgerSource =
    @"(() => {"
     "const sticky = new Set();"
     "const mark = kind => {"
     "  if (sticky.has(kind)) return;"
     "  sticky.add(kind);"
     "  try { window.webkit.messageHandlers.unloadSignal.postMessage(kind); } catch (e) {}"
     "};"
     // Edits in any frame, as Chromium's kUserEdits and kFormInteractions.
     "for (const type of ['beforeinput','input','change','paste','drop','cut','submit','compositionstart'])"
     "  addEventListener(type, e => { if (e.isTrusted) mark('input'); }, true);"
     // Keys other than reading navigation and shortcuts: games, editors, players.
     "const reading = new Set(['ArrowUp','ArrowDown','ArrowLeft','ArrowRight','PageUp','PageDown','Home','End',' ',"
     "  'Tab','Escape','Shift','Control','Alt','Meta','CapsLock','Fn']);"
     "addEventListener('keydown', e => {"
     "  if (e.isTrusted && !e.metaKey && !e.ctrlKey && !reading.has(e.key)) mark('keys');"
     "}, true);"
     "let acted = false;"
     "for (const type of ['pointerdown','mousedown','touchstart','wheel','keydown'])"
     "  addEventListener(type, e => {"
     "    if (!e.isTrusted) return;"
     "    acted = true;"
     "    if (top !== self && type !== 'wheel' && type !== 'keydown') mark('frame-click');"
     "  }, {capture: true, passive: true});"
     // Set by the page-world registration hook below. A page can only add it.
     "addEventListener('chromerewrite-unload-veto', () => mark('beforeunload'), true);"
     // Raw WebKit playback is trusted for Web Audio and media outside the DOM.
     "addEventListener('chromerewrite-unload-rawmedia', () => mark('raw-media'), true);"
     // Whether this frame really plays media now. WebKit also reports elements
     // that never played or are paused as playing.
     "const frame = Math.random().toString(36).slice(2);"
     "let playing = false;"
     "const send = body => { try { window.webkit.messageHandlers.unloadSignal.postMessage(body); } catch (e) {} };"
     "const nowPlaying = () => {"
     "  const roots = [document];"
     "  for (let i = 0; i < roots.length; i++)"
     "    for (const e of roots[i].querySelectorAll('*')) {"
     "      if (e.shadowRoot) roots.push(e.shadowRoot);"
     "      if ((e.localName === 'video' || e.localName === 'audio') && !e.paused && !e.ended) return true;"
     "    }"
     "  return false;"
     "};"
     "const report = () => { const now = nowPlaying(); if (now !== playing) { playing = now; send({frame, playing}); } };"
     "addEventListener('pagehide', () => { if (playing) { playing = false; send({frame, playing}); } }, true);"
     "let media = -Infinity;"
     "for (const type of ['play','playing','pause','ended','emptied','volumechange','seeking'])"
     "  addEventListener(type, e => { if (e.isTrusted) { media = performance.now(); mark('media'); report(); } }, true);"
     "if (top !== self) return;"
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
     "const editable = e => !!e && e !== document.body && e !== document.documentElement && (e.isContentEditable ||"
     "  e.matches('textarea,select,iframe,frame,object,embed') ||"
     "  (e.localName === 'input' && !/^(hidden|button|submit|reset|image|checkbox|radio|range|color)$/.test(e.type)));"
     "const active = () => { let a = document.activeElement; while (a?.shadowRoot?.activeElement) a = a.shadowRoot.activeElement; return a; };"
     "const fixed = () => [...sticky].filter(k => k !== 'media');"
     // Reading position may be restored only before the reopened page is used.
     "globalThis.unloadRestorable = () => !acted && !fixed().length;"
     "globalThis.untouchedReport = expected => {"
     "  let bits = 0;"
     "  for (const k of sticky) bits |= {input: 4, keys: 8, 'frame-click': 16, beforeunload: 1024}[k] ?? 0;"
     "  if (performance.now() - media <= 60000) bits |= 128;"
     "  if (location.href !== expected || location.protocol !== 'https:' || document.readyState !== 'complete' ||"
     "      !document.body || document.designMode !== 'off' || !getSelection()?.isCollapsed) bits |= 16384;"
     "  if (editable(active())) bits |= 32;"
     "  if (document.fullscreenElement || document.webkitFullscreenElement) bits |= 2048;"
     "  if (document.pictureInPictureElement) bits |= 4096;"
     "  if (window.opener) bits |= 8192;"
     "  const roots = [document];"
     "  for (let i = 0; i < roots.length && !bits; i++) {"
     "    for (const e of roots[i].querySelectorAll('*')) {"
     "      if (e.shadowRoot) roots.push(e.shadowRoot);"
     "      if (e.matches('input,textarea,select') && edited(e)) bits |= 64;"
     "      if (e.matches('video,audio') && (!e.paused || e.webkitDisplayingFullscreen)) bits |= 128;"
     "      if (e.localName === 'video' && e.webkitPresentationMode === 'picture-in-picture') bits |= 4096;"
     "      if (e !== document.scrollingElement && e !== document.body && e.scrollTop) bits |= 16384;"
     "    }"
     "  }"
     "  if (document.querySelector('body[onbeforeunload],body[onunload],frameset[onbeforeunload],frameset[onunload]')) bits |= 1024;"
     "  return [location.href, scrollX, scrollY, bits];"
     "};"
     "})();";

// Page world, every frame, document start. Notes beforeunload and unload
// handlers: addEventListener on the window and the onbeforeunload and onunload
// setters, including the body forms. Also notes media the ledger cannot see:
// Web Audio, play() outside the document or in a shadow root, and closed
// shadow roots. It can only add a mark, which the
// ledger keeps; removing the handler later does not clear it. Wrapped
// natives keep their names and print as native code.
static NSString *const UnloadRegistrationSource =
    @"(() => {"
     "const target = window, fire = EventTarget.prototype.dispatchEvent, Ev = Event, apply = Reflect.apply;"
     "const veto = () => { try { fire.call(target, new Ev('chromerewrite-unload-veto')); } catch (e) {} };"
     "const natives = new WeakMap();"
     "const wrap = (f, apply) => { const p = new Proxy(f, {apply}); natives.set(p, f); return p; };"
     "const text = Function.prototype.toString;"
     "Function.prototype.toString = wrap(text, (f, self, args) => apply(f, natives.get(self) ?? self, args));"
     "const proto = EventTarget.prototype;"
     "proto.addEventListener = wrap(proto.addEventListener, (add, self, args) => {"
     "const type = String(args[0]);"
     "if ((self === target || self == null) && (type === 'beforeunload' || type === 'unload') && args[1]) veto();"
     "return apply(add, self, args);"
     "});"
     "const hook = (owner, name) => {"
     "for (let o = owner; o; o = Object.getPrototypeOf(o)) {"
     "const d = Object.getOwnPropertyDescriptor(o, name);"
     "if (!d) continue;"
     "if (d.set && d.configurable)"
     "Object.defineProperty(o, name, {...d, set: wrap(d.set, (set, self, args) => { if (args[0]) veto(); return apply(set, self, args); })});"
     "return;"
     "}"
     "};"
     "const raw = () => { try { fire.call(target, new Ev('chromerewrite-unload-rawmedia')); } catch (e) {} };"
     "for (const name of ['AudioContext', 'webkitAudioContext']) {"
     "const C = window[name];"
     "if (typeof C !== 'function') continue;"
     "const P = new Proxy(C, {construct(f, args, next) { raw(); return Reflect.construct(f, args, next); }});"
     "natives.set(P, C);"
     "if (C.prototype && C.prototype.constructor === C) C.prototype.constructor = P;"
     "window[name] = P;"
     "}"
     "const media = window.HTMLMediaElement && HTMLMediaElement.prototype;"
     "if (media) media.play = wrap(media.play, (play, self, args) => {"
     "if (self && (!self.isConnected || self.getRootNode() !== document)) raw();"
     "return apply(play, self, args);"
     "});"
     // The ledger cannot look inside a closed shadow root.
     "const shadow = Element.prototype;"
     "if (shadow.attachShadow) shadow.attachShadow = wrap(shadow.attachShadow, (attach, self, args) => {"
     "if (args[0] && args[0].mode === 'closed') raw();"
     "return apply(attach, self, args);"
     "});"
     "for (const name of ['onbeforeunload', 'onunload']) {"
     "hook(window, name);"
     "if (window.HTMLBodyElement) hook(HTMLBodyElement.prototype, name);"
     "if (window.HTMLFrameSetElement) hook(HTMLFrameSetElement.prototype, name);"
     "}"
     "})();";

// Per page: sticky marks reported by any frame, when media last changed, the
// last untouched probe and whether one is in flight. Keys are weak, so closed
// pages drop out.
@interface UnloadState : NSObject
@property uint32_t marks;
@property NSTimeInterval mediaAt, probedAt;
@property BOOL probing, rawMedia;
// Frames whose ledger reports media really playing.
@property(nonatomic, strong) NSMutableSet<NSString *> *playingFrames;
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
        if ([body[@"frame"] isKindOfClass:NSString.class] && [body[@"playing"] isKindOfClass:NSNumber.class]) {
            if ([body[@"playing"] boolValue]) [state.playingFrames addObject:body[@"frame"]];
            else [state.playingFrames removeObject:body[@"frame"]];
            sampleMedia(page, nil);
            return;
        }
        if ([message.body isEqual:@"raw-media"]) { state.rawMedia = YES; sampleMedia(page, nil); return; }
        NSDictionary *bits = @{@"input": @(UnloadInput), @"keys": @(UnloadKeys), @"frame-click": @(UnloadFrameClick),
                               @"beforeunload": @(UnloadBeforeUnload), @"media": @0};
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
// document that arrives later only adds a mark, which keeps the page.
static void UnloadReset(BrowserPage *page) {
    UnloadState *state = [unloadStates objectForKey:page];
    state.marks = 0;
    state.rawMedia = NO;
    [state.playingFrames removeAllObjects];
}

// WebKit reports any media element with a source as playing, even one that
// never played or is paused. Believe it only when a frame's ledger sees real
// playback, or for Web Audio and media outside the document, which the
// ledger cannot inspect.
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
static void UnloadProbe(BrowserPage *page, WKWebView *web, BOOL (^valid)(void),
                        void (^done)(uint32_t bits, double x, double y)) {
    UnloadState *state = UnloadStateFor(page);
    state.probing = YES;
    state.probedAt = UnloadNow();
    [web callAsyncJavaScript:@"return globalThis.untouchedReport?.(expected) ?? null"
        arguments:@{@"expected": page.address ?: @""} inFrame:nil inContentWorld:UnloadWorld()
        completionHandler:^(id value, NSError *error) {
            state.probing = NO;
            if (error || !valid() || ![value isKindOfClass:NSArray.class] || [value count] != 4 ||
                ![value[0] isEqual:page.address] || ![value[1] isKindOfClass:NSNumber.class] ||
                ![value[2] isKindOfClass:NSNumber.class] || ![value[3] isKindOfClass:NSNumber.class]) return;
            double reported = [value[3] doubleValue];
            if (reported < 0 || reported > UINT32_MAX || reported != floor(reported)) return;
            uint32_t bits = (uint32_t)reported | state.marks | UnloadAnswered;
            if (UnloadNow() - state.mediaAt <= UnloadAudioGrace) bits |= UnloadMedia;
            if (@available(macOS 13.0, *))
                if (web.fullscreenState != WKFullscreenStateNotInFullscreen) bits |= UnloadFullscreen;
            if (@available(macOS 12.0, *))
                if (web.cameraCaptureState != WKMediaCaptureStateNone ||
                    web.microphoneCaptureState != WKMediaCaptureStateNone) bits |= UnloadCapture;
            if (TransferActivity(page.load)) bits |= UnloadTransfer;
            if (LinkRelated(page)) bits |= UnloadRelated;
            done(bits, [value[1] doubleValue], [value[2] doubleValue]);
        }];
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
