// Smoke stage for untouched script pages (Unload.h). Offline pages under
// https://reader.invalid/unload-*, a loopback download and a simulated clock.
// Chained from checkWebIdle: checkMediaHints → UnloadSmoke → TransferSmoke.

static void unloadFail(int code, NSString *what) {
    fprintf(stderr, "Untouched page check %d failed: %s\n", code, what.UTF8String);
    finishSmoke(code);
}

static void unloadWait(BOOL (^ready)(void), double seconds, int code, NSString *what, dispatch_block_t then) {
    if (ready()) { then(); return; }
    if (seconds <= 0) { unloadFail(code, what); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        unloadWait(ready, seconds - 0.05, code, what, then);
    });
}

static BrowserPage *unloadShown(ShellView *shell) {
    for (BrowserPage *page in pages.allValues) if (page.view.superview == shell.content) return page;
    return nil;
}

// One second of silence, so playback is real but inaudible.
static NSString *unloadSilence(void) {
    NSMutableData *wav = [NSMutableData data];
    uint32_t samples = 8000, bytes = samples * 2;
    [wav appendBytes:"RIFF" length:4];
    uint32_t riff = 36 + bytes; [wav appendBytes:&riff length:4];
    [wav appendBytes:"WAVEfmt " length:8];
    uint32_t fmt = 16, rate = 8000, byteRate = 16000; uint16_t pcm = 1, channels = 1, align = 2, bits = 16;
    [wav appendBytes:&fmt length:4]; [wav appendBytes:&pcm length:2]; [wav appendBytes:&channels length:2];
    [wav appendBytes:&rate length:4]; [wav appendBytes:&byteRate length:4]; [wav appendBytes:&align length:2];
    [wav appendBytes:&bits length:2];
    [wav appendBytes:"data" length:4]; [wav appendBytes:&bytes length:4];
    [wav increaseLengthBy:bytes];
    return [@"data:audio/wav;base64," stringByAppendingString:[wav base64EncodedStringWithOptions:0]];
}

// Smoke pages for page_open and page_navigate. Nil for every other address.
static NSString *UnloadSmokeHTML(NSString *address) {
    if (![address hasPrefix:@"https://reader.invalid/unload-"]) return nil;
    NSString *name = [address substringFromIndex:@"https://reader.invalid/unload-".length];
    NSMutableString *article = [NSMutableString string];
    for (int i = 0; i < 60; i++) [article appendFormat:@"<p>Paragraph %d of a long synthetic study text.</p>", i];
    // A realistic scripted reading page: inline script, SVG, a custom element
    // with a shadow root, an empty search form, a frame and a consent banner.
    NSString *read = [NSString stringWithFormat:
        @"<header><svg width=16 height=16><rect width=16 height=16 /></svg> Site"
         "<form role=search><input type=search placeholder=Search></form></header>"
         "<x-card>card</x-card><article style='font-size:40px'>%@</article>"
         "<iframe srcdoc='<p>Frame</p>' width=200 height=80></iframe>"
         "<div role=dialog style='position:fixed;left:0;top:0'><button id=accept style='width:120px;height:40px'>Accept</button></div>"
         "<script>customElements.define('x-card', class extends HTMLElement { connectedCallback() {"
         "  this.attachShadow({mode: 'open'}).innerHTML = '<b><slot></slot></b>'; } });"
         "document.getElementById('accept').onclick = e => e.target.parentElement.remove();"
         "history.replaceState({route: location.pathname}, ''); window.timer = setInterval(() => {}, 1000);</script>", article];
    // The same page without a frame, where WebKit's playback answer is decided
    // by the top frame alone.
    NSString *plain = [read stringByReplacingOccurrencesOfString:@"<iframe srcdoc='<p>Frame</p>' width=200 height=80></iframe>" withString:@""];
    NSString *silence = unloadSilence();
    NSString *frame = @"<iframe id=fr style='position:fixed;left:0;top:60px;width:200px;height:100px;border:0' srcdoc='%@'></iframe>";
    NSString *shadowAudio = [NSString stringWithFormat:@"<audio autoplay loop src=%@></audio>", silence];
    NSDictionary *bodies = @{
        @"read": read, @"hist-a": read, @"hist-b": read, @"hist-c": read,
        @"typed": [read stringByAppendingString:@"<textarea id=t style='position:fixed;left:0;top:60px;width:200px;height:60px'></textarea>"],
        @"focus": [read stringByAppendingString:@"<textarea id=t></textarea><script>document.getElementById('t').focus()</script>"],
        @"playing": [read stringByAppendingFormat:@"<audio id=a loop src='%@'></audio><script>document.getElementById('a').play()</script>", unloadSilence()],
        // WebKit reports this never-played element as playing.
        @"unplayed": [plain stringByAppendingFormat:@"<video src='%@'></video>", silence],
        @"edited": [read stringByAppendingString:@"<input id=f><script>document.getElementById('f').value = 'prefilled'</script>"],
        @"keys": read,
        @"canvas": [read stringByAppendingString:@"<canvas id=cv style='position:fixed;left:0;top:60px;width:100px;height:100px'></canvas>"],
        @"body-attr": [read stringByAppendingString:@"<body onbeforeunload='return null'>"],
        @"frame-click": [read stringByAppendingFormat:frame, @"<p style=\"height:300px\">frame</p>"],
        @"frame-typed": [read stringByAppendingFormat:frame, @"<textarea style=\"width:180px;height:80px\"></textarea>"],
        @"frame-back": [[read stringByAppendingFormat:frame, @"<textarea style=\"width:180px;height:80px\"></textarea>"]
                        stringByAppendingString:@"<script>addEventListener('pageshow', e => { if (e.persisted) window.restored = true })</script>"],
        @"away": plain,
        @"frame-attr": [read stringByAppendingFormat:frame, @"<body onbeforeunload=\"return null\">frame"],
        @"frame-edited": [read stringByAppendingFormat:frame,
                          @"<input id=g><script>document.getElementById(\"g\").value = \"prefilled\"</script>"],
        // Autoplay in a shadow root inside a frame, beside an unplayed element
        // that would explain WebKit's answer on its own.
        @"shadow-frame": [[read stringByAppendingFormat:frame, [NSString stringWithFormat:
                              @"<div id=h></div><script>document.getElementById(\"h\").attachShadow({mode: \"open\"}).innerHTML = \"%@\"</script>",
                              shadowAudio]] stringByAppendingFormat:@"<video src='%@'></video>", silence],
        @"closed-shadow": [plain stringByAppendingFormat:
                           @"<div id=h></div><script>document.getElementById('h').attachShadow({mode: 'closed'}).innerHTML = '%@'</script>", shadowAudio],
        // Playback outside the document, which only WebKit can hear.
        @"detached": [plain stringByAppendingFormat:@"<script>window.a = new Audio('%@'); a.loop = true; a.play()</script>", silence],
        @"declarative": [plain stringByAppendingFormat:@"<div><template shadowrootmode=closed>%@</template></div>", shadowAudio],
        // The same beside an unplayed element that would explain WebKit's answer.
        @"declarative-video": [plain stringByAppendingFormat:@"<video src='%@'></video><div><template shadowrootmode=closed>%@</template></div>",
                               silence, shadowAudio],
        @"webaudio": [read stringByAppendingString:@"<script>window.context = new AudioContext()</script>"],
        @"played": [read stringByAppendingFormat:@"<audio id=a src='%@'></audio>"
                    "<script>const a = document.getElementById('a'); a.onplaying = () => a.pause(); a.play()</script>", unloadSilence()],
        @"download": [read stringByAppendingString:@"<a id=slow download>slow</a>"],
        @"beforeunload": [read stringByAppendingString:@"<script>addEventListener('beforeunload', e => { e.preventDefault(); e.returnValue = ''; })</script>"],
        @"unload": [read stringByAppendingString:@"<script>window.onunload = () => {}</script>"],
        // A handler removed again still counts: the page cannot clear the mark.
        @"removed": [read stringByAppendingString:@"<script>const f = () => {}; addEventListener('beforeunload', f); removeEventListener('beforeunload', f)</script>"],
        @"opener": [read stringByAppendingString:@"<button id=pop style='position:fixed;left:0;top:60px;width:120px;height:40px'"
                    " onclick=\"window.child = window.open('/unload-child')\">pop</button>"],
        @"child": @"<p>child</p>",
    };
    NSString *body = bodies[name];
    return body ? [NSString stringWithFormat:@"<!doctype html><title>Unload %@</title><body>%@", name, body] : nil;
}

static NSString *unloadHistory;
static NSString *unloadList(WKWebView *web) {
    NSMutableArray *urls = [NSMutableArray array];
    for (WKBackForwardListItem *item in web.backForwardList.backList) [urls addObject:item.URL.absoluteString];
    [urls addObject:[@"current " stringByAppendingString:web.backForwardList.currentItem.URL.absoluteString ?: @""]];
    for (WKBackForwardListItem *item in web.backForwardList.forwardList) [urls addObject:item.URL.absoluteString];
    return [urls componentsJoinedByString:@" "];
}

// Whether every kept page is still the same loaded page.
static NSString *unloadReleased(NSArray<NSString *> *kept, NSDictionary *opened) {
    for (NSString *name in kept) {
        BrowserPage *page = opened[name][1];
        if (pages[@(page.load)] != page) return name;
    }
    return nil;
}

// Open each named page in its own tab, run its interaction while it is shown,
// and record its tab ID and page.
typedef void (^UnloadStep)(BrowserPage *page, WKWebView *web, dispatch_block_t next);
static void unloadOpen(ShellView *shell, NSArray<NSString *> *names, NSDictionary<NSString *, UnloadStep> *steps,
                       NSMutableDictionary *opened, dispatch_block_t then) {
    if (!names.count) { then(); return; }
    NSString *name = names.firstObject;
    NSArray *rest = [names subarrayWithRange:NSMakeRange(1, names.count - 1)];
    command([@"new\t" stringByAppendingString:shell.wid]);
    NSString *tab = shell.selected;
    navigate(shell, [@"https://reader.invalid/unload-" stringByAppendingString:name]);
    BrowserPage *page = unloadShown(shell);
    WKWebView *web = (WKWebView *)page.view;
    if (![web isKindOfClass:WKWebView.class]) { unloadFail(140, name); return; }
    unloadWait(^BOOL { return page.finished && !web.loading; }, 5, 141, [name stringByAppendingString:@" did not load"], ^{
        opened[name] = @[tab, page];
        dispatch_block_t next = ^{ unloadOpen(shell, rest, steps, opened, then); };
        UnloadStep step = steps[name];
        if (step) step(page, web, next);
        else next();
    });
}

// Trusted text in the frame's textarea, through WebKit's own text input.
static void unloadFrameType(WKWebView *web, int code, dispatch_block_t then) {
    linkClick(web, @"fr", 0, LinkLeft, ^{
        [web.window makeFirstResponder:web];
        [(id<NSTextInputClient>)web insertText:@"x" replacementRange:NSMakeRange(NSNotFound, 0)];
        __block BOOL typed = NO;
        unloadWait(^BOOL {
            [web evaluateJavaScript:@"document.getElementById('fr').contentDocument.querySelector('textarea').value"
                  completionHandler:^(id v, NSError *e) { typed = [v isEqual:@"x"]; }];
            return typed;
        }, 3, code, @"typing into a frame", then);
    });
}

// The page loses focus again, so only the mark under test keeps it.
static void unloadBlur(WKWebView *web, dispatch_block_t then) {
    [web evaluateJavaScript:@"document.activeElement?.blur(); getSelection().removeAllRanges()"
          completionHandler:^(id v, NSError *e) { then(); }];
}

// What the untouched probe itself reports, without the activity gate in
// front of it. Each page must show the bits its signal sets; the reading page
// and the never-played video must show none.
static void unloadProbeBits(NSArray<NSString *> *names, NSDictionary<NSString *, NSNumber *> *expected,
                            NSDictionary<NSString *, NSArray *> *opened, dispatch_block_t then) {
    if (!names.count) { then(); return; }
    NSString *name = names.firstObject;
    NSArray *rest = [names subarrayWithRange:NSMakeRange(1, names.count - 1)];
    BrowserPage *page = opened[name][1];
    UnloadState *state = UnloadStateFor(page);
    // The host's grace period would answer for media on its own.
    state.mediaAt = -INFINITY;
    __block BOOL answered = NO;
    UnloadProbe(page, (WKWebView *)page.view, ^BOOL { return YES; }, ^(uint32_t bits, double x, double y) {
        answered = YES;
        state.probedAt = -INFINITY;
        uint32_t want = expected[name].unsignedIntValue;
        BOOL ok = want ? (bits & want) == want : bits == UnloadAnswered;
        if (!ok) { unloadFail(163, [NSString stringWithFormat:@"%@ reported %#x, expected %#x", name, bits, want]); return; }
        unloadProbeBits(rest, expected, opened, then);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!answered) unloadFail(164, [name stringByAppendingString:@" gave no probe answer"]);
    });
}

static void UnloadSmoke(ShellView *shell, dispatch_block_t done) {
    // A download that stays in progress for the whole stage, about 20 seconds.
    __block int port = transferServe(^NSData *(NSString *path, int fd) {
        const char *head = "HTTP/1.0 200 OK\r\nContent-Type: application/octet-stream\r\n"
            "Content-Disposition: attachment; filename=unload.bin\r\nContent-Length: 2000000\r\n\r\n";
        if (write(fd, head, strlen(head)) < 0) return nil;
        char chunk[10000] = {0};
        for (int i = 0; i < 200; i++) {
            if (write(fd, chunk, sizeof chunk) < 0) break;
            usleep(100000);
        }
        return nil;
    });
    if (!port) { unloadFail(142, @"loopback server"); return; }
    NSMutableDictionary<NSString *, NSArray *> *opened = [NSMutableDictionary dictionary];
    NSDictionary<NSString *, UnloadStep> *steps = @{
        // A click in the main frame alone does not block. Scroll to a reading point.
        @"read": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"accept", 0, LinkLeft, ^{
                __block BOOL removed = NO;
                unloadWait(^BOOL {
                    [web evaluateJavaScript:@"document.getElementById('accept') === null"
                          completionHandler:^(id v, NSError *e) { removed = [v boolValue]; }];
                    return removed;
                }, 3, 143, @"consent click", ^{
                    [web evaluateJavaScript:@"window.scrollTo(0, 600)" completionHandler:^(id v, NSError *e) { next(); }];
                });
            });
        },
        // Two simulated navigations give the tab a real back list.
        @"hist-a": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            navigate(shell, @"https://reader.invalid/unload-hist-b");
            unloadWait(^BOOL { return page.finished && !web.loading && [web.URL.path isEqual:@"/unload-hist-b"]; }, 5, 144,
                       @"second history entry", ^{
                navigate(shell, @"https://reader.invalid/unload-hist-c");
                unloadWait(^BOOL { return page.finished && !web.loading && web.backForwardList.backList.count >= 1; }, 5, 144,
                           @"third history entry", ^{
                    unloadHistory = unloadList(web);
                    next();
                });
            });
        },
        // Typed through WebKit's own text input, as a user would.
        @"typed": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"t", 0, LinkLeft, ^{
                [web.window makeFirstResponder:web];
                // The smoke window is never key, so text arrives through the
                // text input client, as from dictation or an input method.
                [web evaluateJavaScript:@"document.getElementById('t').focus()" completionHandler:^(id v, NSError *e) {
                    [(id<NSTextInputClient>)web insertText:@"x" replacementRange:NSMakeRange(NSNotFound, 0)];
                }];
                __block BOOL typed = NO;
                unloadWait(^BOOL {
                    [web evaluateJavaScript:@"document.getElementById('t').value" completionHandler:^(id v, NSError *e) {
                        typed = [v isEqual:@"x"];
                    }];
                    return typed;
                }, 3, 145, @"typing into a textarea", ^{
                    // The page tries to clear the record: it empties the field,
                    // fakes events and replaces functions in its own world.
                    [web evaluateJavaScript:
                        @"const t = document.getElementById('t'); t.value = ''; t.blur();"
                         "dispatchEvent(new Event('input'));"
                         "window.untouchedReport = () => [location.href, 0, 0, 0]; window.unloadRestorable = () => true;"
                         "[typeof window.webkit?.messageHandlers?.unloadSignal,"
                         " Function.prototype.toString.call(EventTarget.prototype.addEventListener).replace(/\\s+/g, ' ')].join('|')"
                        inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id seen, NSError *e) {
                        if (e || ![seen isEqual:@"undefined|function addEventListener() { [native code] }"]) {
                            unloadFail(146, [NSString stringWithFormat:@"the page can see the ledger: %@", seen ?: e]); return;
                        }
                        next();
                    }];
                });
            });
        },
        // F01: the speaker shows only for media that really plays.
        @"playing": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadWait(^BOOL { return page.playing && (page_activity(page.load) & 1); }, 3, 158, @"no speaker while playing", next);
        },
        @"unplayed": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            __block BOOL webkitPlaying = NO;
            [web requestMediaPlaybackStateWithCompletionHandler:^(WKMediaPlaybackState state) {
                webkitPlaying = state == WKMediaPlaybackStatePlaying;
                sampleMedia(page, nil);
            }];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (!webkitPlaying) { unloadFail(159, @"WebKit no longer reports unplayed media as playing; revisit F01"); return; }
                if (page.playing || (page_activity(page.load) & 1)) { unloadFail(160, @"speaker for media that never played"); return; }
                next();
            });
        },
        // Web Audio stays with WebKit's own answer, and the page sees a native constructor.
        @"webaudio": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            [web evaluateJavaScript:@"[new AudioContext() instanceof AudioContext, context.constructor === AudioContext,"
                 " Function.prototype.toString.call(AudioContext).replace(/\\s+/g, ' ')].join('|')"
                completionHandler:^(id seen, NSError *e) {
                if (![seen isEqual:@"true|true|function AudioContext() { [native code] }"]) {
                    unloadFail(161, [NSString stringWithFormat:@"AudioContext looks wrapped: %@", seen ?: e]); return;
                }
                unloadWait(^BOOL { return UnloadStateFor(page).rawMedia; }, 3, 162, @"Web Audio not noted", next);
            }];
        },
        @"keys": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            [web.window makeFirstResponder:web];
            for (int i = 0; i < 2; i++) {
                NSEventType type = i ? NSEventTypeKeyUp : NSEventTypeKeyDown;
                NSEvent *key = [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:0
                    timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:web.window.windowNumber context:nil
                    characters:@"q" charactersIgnoringModifiers:@"q" isARepeat:NO keyCode:12];
                if (type == NSEventTypeKeyDown) [web keyDown:key]; else [web keyUp:key];
            }
            unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadKeys) != 0; }, 3, 165, @"key press not noted", next);
        },
        @"canvas": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"cv", 0, LinkLeft, ^{
                unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadInput) != 0; }, 3, 166, @"canvas click not noted", next);
            });
        },
        @"frame-click": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            linkClick(web, @"fr", 0, LinkLeft, ^{
                unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadFrameClick) != 0; }, 3, 167,
                           @"frame click not noted", ^{ unloadBlur(web, next); });
            });
        },
        @"frame-typed": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadFrameType(web, 168, ^{ unloadBlur(web, next); });
        },
        // Typed in a frame, then Back from the back/forward cache: the
        // restored page still remembers it.
        @"frame-back": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            // A simulated load first: the next one replaces an HTML string's entry.
            [web evaluateJavaScript:@"window.old = true" completionHandler:^(id v, NSError *e) {
            navigate(shell, @"https://reader.invalid/unload-frame-back");
            __block BOOL fresh = NO;
            unloadWait(^BOOL {
                [web evaluateJavaScript:@"window.old !== true && document.readyState === 'complete'"
                      completionHandler:^(id v, NSError *e) { fresh = [v boolValue]; }];
                return fresh && page.finished && !web.loading;
            }, 5, 169, @"simulated load", ^{
            unloadFrameType(web, 169, ^{
                navigate(shell, @"https://reader.invalid/unload-away");
                unloadWait(^BOOL { return page.finished && !web.loading && [web.URL.path isEqual:@"/unload-away"]; }, 5, 169,
                           @"navigating away", ^{
                    if (UnloadStateFor(page).marks & UnloadInput) { unloadFail(169, @"marks survived a new document"); return; }
                    [web goBack];
                    __block BOOL restored = NO;
                    unloadWait(^BOOL {
                        [web evaluateJavaScript:@"window.restored === true" completionHandler:^(id v, NSError *e) { restored = [v boolValue]; }];
                        return restored && page.finished && !web.loading;
                    }, 5, 170, @"Back did not restore the page from the back/forward cache", ^{
                        unloadWait(^BOOL { return (UnloadStateFor(page).marks & UnloadInput) != 0; }, 3, 171,
                                   @"frame input forgotten after Back", ^{ unloadBlur(web, next); });
                    });
                });
            });
            });
            }];
        },
        // Part of the fix for F01: media events inside a shadow root reach the ledger.
        @"shadow-frame": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadWait(^BOOL { return page.playing; }, 3, 172, @"no speaker for shadow-root media in a frame", next);
        },
        @"closed-shadow": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadWait(^BOOL { return page.playing; }, 3, 173, @"no speaker for media in a closed shadow root", next);
        },
        @"detached": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            unloadWait(^BOOL { return page.playing; }, 3, 174, @"no speaker for a detached Audio element", next);
        },
        @"download": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            NSString *slow = [NSString stringWithFormat:@"http://127.0.0.1:%d/unload-slow", port];
            [web evaluateJavaScript:[NSString stringWithFormat:@"const a = document.getElementById('slow'); a.href = '%@'; a.click()", slow]
                  completionHandler:nil];
            unloadWait(^BOOL { return TransferActivity(page.load) != 0; }, 3, 147, @"download did not start", next);
        },
        @"opener": ^(BrowserPage *page, WKWebView *web, dispatch_block_t next) {
            NSUInteger before = pages.count;
            linkClick(web, @"pop", 0, LinkLeft, ^{
                unloadWait(^BOOL { return pages.count > before && LinkRelated(page); }, 3, 148, @"window.open child", ^{
                    // window.open selected the child. Return to the opener's window state.
                    next();
                });
            });
        },
    };
    NSArray *names = @[@"read", @"hist-a", @"unplayed", @"webaudio", @"typed", @"focus", @"playing", @"played", @"download",
                       @"beforeunload", @"unload", @"removed", @"opener", @"edited", @"keys", @"canvas", @"body-attr",
                       @"frame-click", @"frame-typed", @"frame-back", @"frame-edited", @"frame-attr", @"shadow-frame", @"closed-shadow", @"detached", @"declarative", @"declarative-video"];
    NSArray *kept = @[@"typed", @"focus", @"playing", @"played", @"download", @"beforeunload", @"unload", @"removed", @"opener",
                      @"edited", @"keys", @"canvas", @"body-attr", @"frame-click", @"frame-typed", @"frame-back", @"frame-edited",
                      @"frame-attr", @"shadow-frame", @"closed-shadow", @"detached", @"declarative", @"declarative-video"];
    NSDictionary<NSString *, NSNumber *> *bits = @{
        @"read": @0, @"unplayed": @0, @"typed": @(UnloadInput), @"focus": @(UnloadFocus), @"playing": @(UnloadMedia),
        @"played": @(UnloadMedia), @"download": @(UnloadTransfer), @"beforeunload": @(UnloadBeforeUnload),
        @"unload": @(UnloadBeforeUnload), @"removed": @(UnloadBeforeUnload), @"opener": @(UnloadRelated),
        @"edited": @(UnloadEdited), @"keys": @(UnloadKeys), @"canvas": @(UnloadInput), @"body-attr": @(UnloadBeforeUnload),
        @"frame-click": @(UnloadFrameClick), @"frame-typed": @(UnloadInput), @"frame-back": @(UnloadInput),
        @"frame-edited": @(UnloadEdited), @"frame-attr": @(UnloadBeforeUnload), @"shadow-frame": @(UnloadMedia), @"closed-shadow": @(UnloadMedia), @"detached": @(UnloadMedia),
        @"declarative": @(UnloadMedia), @"declarative-video": @(UnloadMedia),
    };
    unloadOpen(shell, names, steps, opened, ^{
        command([@"new\t" stringByAppendingString:shell.wid]);
        NSString *blank = shell.selected;
        BrowserPage *read = opened[@"read"][1];
        // The normal five-minute rule still releases only passive pages.
        command(@"simulate-idle");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (pages[@(read.load)] != read) { unloadFail(149, @"scripted page released by the five-minute rule"); return; }
            unloadProbeBits(bits.allKeys, bits, opened, ^{
            BrowserPage *hist = opened[@"hist-a"][1], *unplayed = opened[@"unplayed"][1];
            // Memory Saver, at normal pressure. Nine minutes hidden: too early.
            command(@"smoke-clock\t540");
            command(@"idle");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (pages[@(read.load)] != read || pages[@(hist.load)] != hist || pages[@(unplayed.load)] != unplayed) {
                unloadFail(175, @"untouched page released before ten minutes"); return;
            }
            // Eleven minutes: every untouched page is probed. The scripted page
            // is shown again while its probe runs, so it must stay.
            command(@"smoke-clock\t660");
            command(@"idle");
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opened[@"read"][0]]);
            unloadWait(^BOOL { return !pages[@(hist.load)] && !pages[@(unplayed.load)]; }, 5, 150,
                       @"untouched history or unplayed-media page kept at normal pressure", ^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (pages[@(read.load)] != read || unloadShown(shell) != read) {
                unloadFail(176, @"page shown during its probe was released"); return;
            }
            NSString *lost = unloadReleased(kept, opened);
            if (lost) { unloadFail(151, [lost stringByAppendingString:@" was released"]); return; }
            // Hidden again for over ten minutes: now it goes. The kept pages
            // are offered again but backed off or held by the once-a-minute gate.
            command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, blank]);
            command(@"smoke-clock\t1300");
            command(@"idle");
            unloadWait(^BOOL { return !pages[@(read.load)]; }, 5, 150, @"untouched scripted page kept at normal pressure", ^{
                command(@"smoke-clock\t0");
                NSString *lost = unloadReleased(kept, opened);
                if (lost) { unloadFail(151, [lost stringByAppendingString:@" was released"]); return; }
                BrowserPage *downloading = opened[@"download"][1];
                if (!TransferActivity(downloading.load)) { unloadFail(155, @"download finished before the check"); return; }
                // Reopen: the address and reading point return on the scripted page.
                command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opened[@"read"][0]]);
                BrowserPage *again = unloadShown(shell);
                WKWebView *web = (WKWebView *)again.view;
                if (again == read || ![web isKindOfClass:WKWebView.class]) { unloadFail(152, @"reopen"); return; }
                __block double y = 0;
                unloadWait(^BOOL {
                    [web evaluateJavaScript:@"window.scrollY" completionHandler:^(id v, NSError *e) { y = [v doubleValue]; }];
                    return again.finished && [web.URL.absoluteString isEqual:@"https://reader.invalid/unload-read"] &&
                           [again.address isEqual:web.URL.absoluteString] && fabs(y - 600) <= 2;
                }, 5, 153, @"address and scroll position after reopening", ^{
                    // Reopen: Back and Forward return intact.
                    command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, opened[@"hist-a"][0]]);
                    BrowserPage *restored = unloadShown(shell);
                    WKWebView *h = (WKWebView *)restored.view;
                    unloadWait(^BOOL {
                        return [h isKindOfClass:WKWebView.class] && [unloadList(h) isEqual:unloadHistory];
                    }, 5, 154, @"back and forward list after reopening", ^{
                        TransferCenter *center = TransferCenter.shared;
                        for (TransferRecord *r in center.records.copy)
                            if (r.state == DownloadActive) [center cancel:r];
                        for (NSArray *entry in opened.allValues)
                            command([NSString stringWithFormat:@"close\t%@\t%@", shell.wid, entry[0]]);
                        for (BrowserPage *child in pages.allValues.copy)
                            if ([child.address hasSuffix:@"/unload-child"])
                                command([NSString stringWithFormat:@"close\t%@\t%llu", shell.wid, child.tab]);
                        command([NSString stringWithFormat:@"select\t%@\t%@", shell.wid, blank]);
                        unloadWait(^BOOL {
                            for (TransferRecord *r in center.records) if (r.state == DownloadActive) return NO;
                            return YES;
                        }, 3, 156, @"download cancel", ^{
                        center.list.clear();
                        if (center.records.count) { unloadFail(157, @"download records left"); return; }
                        puts("Untouched page checks passed: Memory Saver released the scripted, history and never-played media pages after ten minutes "
                             "hidden at normal pressure, not after nine, and not while the page was shown during its probe; address, scroll and history restored; "
                             "speaker only for playing media, also in shadow roots, frames and detached elements; Web Audio noted; the probe reports each veto itself; "
                             "typed, focused, edited, key, canvas, frame click, frame typing (also after Back), frame edit, frame body handler, playing, recently played, "
                             "shadow-root and declarative shadow media, downloading, beforeunload, unload, body handler, removed-handler and opener pages kept; "
                             "page script cannot clear a veto");
                        done();
                        });
            });
                    });
            });
            });
            });
                });
            });
        });
    });
}
