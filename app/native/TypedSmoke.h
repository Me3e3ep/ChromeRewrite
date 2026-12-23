// Offline smoke stage for typed addresses (TypedInput.h). A loopback HTTP
// server stands in for every site; no real host is contacted.
//   finishSmoke → LinkSmokeOnce → TypedSmokeOnce
// 110 search encoding, 111 localhost:PORT, 112 refused https falls back,
// 113 TLS failure falls back, 114 a link to the same failing https address
// never falls back, 115 loopback http shows no "Not secure", 116 a URL WebKit
// rewrites still falls back, 117 a redirect drops the fallback, 118 the red
// chip from a certificate failure, 120 Reload after both fail tries https
// again, 121 typed credentials never fall back to http, 122 a certificate
// error never falls back and shows the privacy error, 119 setup.

// While set, the generic page check (checkSmoke) ignores this stage's pages.
static BOOL typedTest;

static void typedFail(int code, NSString *why) {
    typedTest = NO;
    ShellTypedInputHTTPSPortForTesting = 0;
    fprintf(stderr, "Typed address check %d failed: %s\n", code, LossyUTF8(why));
    finishSmoke(code);
}

static void typedWait(BOOL (^ready)(void), double seconds, int code, NSString *what, dispatch_block_t then) {
    if (ready()) { then(); return; }
    if (seconds <= 0) { typedFail(code, what); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        typedWait(ready, seconds - 0.05, code, what, then);
    });
}

static BrowserPage *typedPage(ShellView *shell) {
    for (BrowserPage *page in pages.allValues)
        if ([@(page.tab).stringValue isEqual:shell.selected] && page.view.superview == shell.content) return page;
    return nil;
}

// The selected page committed exactly this address with no error page.
static BOOL typedLoaded(ShellView *shell, NSString *address) {
    BrowserPage *page = typedPage(shell);
    WKWebView *web = (WKWebView *)page.view;
    return [web isKindOfClass:WKWebView.class] && !web.loading && !page.errorPage &&
        [web.URL.absoluteString isEqual:address] && page.finished;
}

static void TypedRewritten(ShellView *shell, int server, uint16_t port, uint16_t refused);
static void TypedRedirect(ShellView *shell, int server, uint16_t port, uint16_t refused);
static void TypedCertificate(ShellView *shell, int server, uint16_t port, uint16_t refused);
static void TypedReload(ShellView *shell, int server, uint16_t port, uint16_t refused, NSArray<NSString *> *paths, NSUInteger count);
static void TypedCredentials(ShellView *shell, int server, uint16_t port, uint16_t refused);
static void TypedNoCertificateFallback(ShellView *shell, int server, uint16_t port, uint16_t refused);
static NSInteger typedHandshakeCode;

static void TypedSmoke(ShellView *shell) {
    typedTest = YES;
    NSString *search = webURL(@"what is c++", NULL).absoluteString;
    if (![search isEqual:@"https://www.google.com/search?q=what+is+c%2B%2B"]) { typedFail(110, search ?: @"nil"); return; }
    int server = fixtureListen(0), dead = fixtureListen(0);
    uint16_t port = fixturePort(server), refused = fixturePort(dead);
    close(dead);
    if (server < 0 || !port || !refused) { typedFail(119, @"no loopback server"); return; }
    fixtureServe(server);
    command([@"new\t" stringByAppendingString:shell.wid]);

    NSString *local = [NSString stringWithFormat:@"http://localhost:%u/local", port];
    navigate(shell, [NSString stringWithFormat:@"localhost:%u/local", port]);
    typedWait(^BOOL { return typedLoaded(shell, local); }, 10, 111, @"localhost:PORT over http", ^{
      if (shell.securityLevel != ShellSecurityNone) { typedFail(115, @"localhost shows Not secure"); return; }
      // Testing https port with nothing listening: refused, then http.
      if (httpFallbackCount) { typedFail(112, @"unexpected fallback"); return; }
      ShellTypedInputHTTPSPortForTesting = refused;
      NSString *fallback = [NSString stringWithFormat:@"http://127.0.0.1:%u/fallback", port];
      navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u/fallback", port]);
      typedWait(^BOOL { return typedLoaded(shell, fallback); }, 10, 112, @"refused https fallback", ^{
        if (httpFallbackCount != 1) { typedFail(112, @"loaded without trying https"); return; }
        // The https port is the plain HTTP server: the TLS handshake fails.
        ShellTypedInputHTTPSPortForTesting = port;
        NSString *tls = [NSString stringWithFormat:@"http://127.0.0.1:%u/tls", port];
        navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u/tls", port]);
        typedWait(^BOOL { return typedLoaded(shell, tls); }, 10, 113, @"TLS failure fallback", ^{
          if (httpFallbackCount != 2) { typedFail(113, @"loaded without trying https"); return; }
          typedHandshakeCode = httpFallbackCode;
          ShellTypedInputHTTPSPortForTesting = 0;
          if (shell.securityLevel != ShellSecurityNone) { typedFail(115, @"127.0.0.1 shows Not secure"); return; }
          // A page-initiated load of the very https address the typed load
          // just tried shows its error page: the record was consumed.
          BrowserPage *page = typedPage(shell);
          WKWebView *web = (WKWebView *)page.view;
          NSString *link = [NSString stringWithFormat:@"https://127.0.0.1:%u/tls", port];
          [web evaluateJavaScript:[NSString stringWithFormat:@"location.href='%@'", link] completionHandler:nil];
          typedWait(^BOOL { return typedPage(shell).errorPage != nil; }, 10, 114, @"link error page", ^{
            BrowserPage *now = typedPage(shell);
            if (![now.errorPage.failedURL.absoluteString isEqual:link]) { typedFail(114, @"link error page address"); return; }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
              BrowserPage *later = typedPage(shell);
              // Still the error page: no http retry was made for the link.
              if (!later.errorPage || httpFallbackCount != 2 || ![later.errorPage.failedURL.absoluteString isEqual:link]) { typedFail(114, @"link fell back to http"); return; }
              if (shell.securityLevel != ShellSecurityNone) { typedFail(118, @"TLS failure page shows Not secure"); return; }
              TypedRewritten(shell, server, port, refused);
            });
          });
        });
      });
    });
}

// The selected page committed http://127.0.0.1:PORT<path> with no error page.
static BOOL typedLoadedPath(ShellView *shell, uint16_t port, NSString *path) {
    BrowserPage *page = typedPage(shell);
    WKWebView *web = (WKWebView *)page.view;
    return [web isKindOfClass:WKWebView.class] && !web.loading && !page.errorPage && page.finished &&
        [web.URL.scheme isEqual:@"http"] && web.URL.port.intValue == port && [web.URL.path isEqual:path];
}

// WebKit normalizes these addresses before they start, so a record keyed by
// address would miss them. The fallback follows the navigation instead.
static void TypedRewritten(ShellView *shell, int server, uint16_t port, uint16_t refused) {
    ShellTypedInputHTTPSPortForTesting = refused;
    navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u/a/../dots", port]);
    typedWait(^BOOL { return typedLoadedPath(shell, port, @"/dots"); }, 10, 116, @"dot segments fallback", ^{
      if (httpFallbackCount != 3) { typedFail(116, @"dot segments loaded without trying https"); return; }
      navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u/q?x=it's", port]);
      typedWait(^BOOL { return typedLoadedPath(shell, port, @"/q"); }, 10, 116, @"quote fallback", ^{
        if (httpFallbackCount != 4) { typedFail(116, @"quote loaded without trying https"); return; }
        if (typedPage(shell).fallbackNavigation) { typedFail(116, @"record kept after commit"); return; }
        TypedRedirect(shell, server, port, refused);
      });
    });
}

// https answered with a redirect: a failure after it is not retried over
// http. The https port accepts and never answers, so the upgrade stays
// pending while the redirect and failure callbacks are delivered as WebKit
// would deliver them; a trusted TLS server is not available offline.
static void TypedRedirect(ShellView *shell, int server, uint16_t port, uint16_t refused) {
    int silent = fixtureListen(0);
    uint16_t silentPort = fixturePort(silent);
    if (silent < 0 || !silentPort) { typedFail(119, @"no silent port"); return; }
    ShellTypedInputHTTPSPortForTesting = silentPort;
    navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u/redirect", port]);
    typedWait(^BOOL { return typedPage(shell).fallbackNavigation != nil; }, 10, 117, @"pending upgrade", ^{
      BrowserPage *page = typedPage(shell);
      WKWebView *web = (WKWebView *)page.view;
      WKNavigation *upgrade = page.fallbackNavigation;
      // Another navigation's callbacks never touch this record.
      [page webView:web didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)[NSObject new]];
      if (page.fallbackNavigation != upgrade || !page.httpFallback) { typedFail(117, @"record dropped by another navigation"); return; }
      [page webView:web didReceiveServerRedirectForProvisionalNavigation:upgrade];
      if (page.fallbackNavigation || page.httpFallback) { typedFail(117, @"redirect kept the fallback"); return; }
      NSURL *target = [NSURL URLWithString:@"https://127.0.0.1/redirected"];
      [page webView:web didFailProvisionalNavigation:upgrade withError:[NSError errorWithDomain:NSURLErrorDomain
          code:NSURLErrorCannotConnectToHost userInfo:@{NSURLErrorFailingURLErrorKey:target}]];
      if (httpFallbackCount != 4 || !page.errorPage) { typedFail(117, @"redirect target fell back to http"); return; }
      [web stopLoading];
      ShellTypedInputHTTPSPortForTesting = 0;
      close(silent);
      TypedCertificate(shell, server, port, refused);
    });
}

// A certificate failure from an http page shows the red chip: the navigation
// delegate sets the flag after showError: and the chip classifies the error
// page's https address, since the tab keeps its http one. Offline, the
// failure is WebKit's error for an untrusted certificate, delivered to the
// delegate.
static void TypedCertificate(ShellView *shell, int server, uint16_t port, uint16_t refused) {
    navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u/cert", port]);
    typedWait(^BOOL { return typedLoadedPath(shell, port, @"/cert"); }, 10, 118, @"http page", ^{
      BrowserPage *page = typedPage(shell);
      WKWebView *web = (WKWebView *)page.view;
      NSURL *bad = [NSURL URLWithString:[NSString stringWithFormat:@"https://127.0.0.1:%u/cert", refused]];
      [page webView:web didFailProvisionalNavigation:nil withError:[NSError errorWithDomain:NSURLErrorDomain
          code:NSURLErrorServerCertificateUntrusted userInfo:@{NSURLErrorFailingURLErrorKey:bad}]];
      if (!page.errorPage || !page.certificateError) { typedFail(118, @"certificate flag lost"); return; }
      typedWait(^BOOL { return shell.securityLevel == ShellSecurityDangerous; }, 10, 118, @"red Not secure chip", ^{
        if (![shell.siteButton.title hasSuffix:@"Not secure"]) { typedFail(118, @"chip label"); return; }
        TypedNoCertificateFallback(shell, server, port, refused);
      });
    });
}

// A typed upgrade whose certificate fails never falls back to http: it shows
// "Your connection is not private" with the red chip, and Reload tries https
// again. A generic TLS failure that carries a certificate counts as one; a
// plain handshake failure still falls back, and an explicit http:// address
// still loads. The https port accepts and never answers, so the upgrade stays
// pending while each failure is delivered to the navigation delegate as
// WebKit delivers it (WebKit reports untrusted, expired and mismatched
// certificates as -1202; a trusted TLS server is not available offline).
static void TypedNoCertificateFallback(ShellView *shell, int server, uint16_t port, uint16_t refused) {
    int silent = fixtureListen(0);
    uint16_t silentPort = fixturePort(silent);
    if (silent < 0 || !silentPort) { typedFail(119, @"no silent port"); return; }
    NSUInteger before = httpFallbackCount;
    // Starts a typed upgrade and fails it with this error once it is pending.
    void (^fail)(NSString *, NSInteger, NSDictionary *, dispatch_block_t) = ^(NSString *path, NSInteger code, NSDictionary *extra, dispatch_block_t then) {
        ShellTypedInputHTTPSPortForTesting = silentPort;
        navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u%@", port, path]);
        typedWait(^BOOL { return typedPage(shell).fallbackNavigation != nil; }, 10, 122, [@"pending upgrade " stringByAppendingString:path], ^{
            BrowserPage *page = typedPage(shell);
            WKWebView *web = (WKWebView *)page.view;
            NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:extra ?: @{}];
            info[NSURLErrorFailingURLErrorKey] = [NSURL URLWithString:[NSString stringWithFormat:@"https://127.0.0.1:%u%@", refused, path]];
            [page webView:web didFailProvisionalNavigation:page.fallbackNavigation withError:[NSError errorWithDomain:NSURLErrorDomain code:code userInfo:info]];
            then();
        });
    };
    BOOL (^privacyPage)(NSString *) = ^BOOL(NSString *code) {
        BrowserPage *page = typedPage(shell);
        return page.errorPage && page.certificateError && [page.errorPage.code isEqual:code] &&
            [page.errorPage.accessibilityLabel isEqual:@"Your connection is not private"] &&
            [page.errorPage.failedURL.scheme isEqual:@"https"];
    };
    fail(@"/untrusted", NSURLErrorServerCertificateUntrusted, nil, ^{
      [(WKWebView *)typedPage(shell).view stopLoading];
      if (httpFallbackCount != before || !privacyPage(@"NET::ERR_CERT_AUTHORITY_INVALID")) { typedFail(122, @"untrusted certificate fell back or no privacy page"); return; }
      typedWait(^BOOL { return shell.securityLevel == ShellSecurityDangerous; }, 10, 122, @"red chip on the privacy page", ^{
        // Reload retries the https address (refused here), never http.
        page_control(typedPage(shell).load, 0);
        typedWait(^BOOL {
            BrowserPage *page = typedPage(shell);
            return [page.errorPage.code isEqual:@"ERR_CONNECTION_REFUSED"] && [page.errorPage.failedURL.scheme isEqual:@"https"];
        }, 10, 122, @"Reload retried https", ^{
          if (httpFallbackCount != before) { typedFail(122, @"Reload fell back to http"); return; }
          fail(@"/expired", NSURLErrorServerCertificateHasBadDate, nil, ^{
            [(WKWebView *)typedPage(shell).view stopLoading];
            if (httpFallbackCount != before || !privacyPage(@"NET::ERR_CERT_DATE_INVALID")) { typedFail(122, @"expired certificate fell back"); return; }
            // A generic TLS failure with a certificate attached: unsure, so no fallback.
            fail(@"/generic-cert", NSURLErrorSecureConnectionFailed, @{@"_kCFStreamErrorCodeKey": @(-9807)}, ^{
              [(WKWebView *)typedPage(shell).view stopLoading];
              if (httpFallbackCount != before || !privacyPage(@"NET::ERR_CERT_INVALID")) { typedFail(122, @"certificate TLS failure fell back"); return; }
              // A plain handshake failure still falls back.
              fail(@"/handshake", NSURLErrorSecureConnectionFailed, nil, ^{
                typedWait(^BOOL { return typedLoadedPath(shell, port, @"/handshake"); }, 10, 122, @"handshake failure fallback", ^{
                  if (httpFallbackCount != before + 1) { typedFail(122, @"handshake failure did not fall back"); return; }
                  // An explicit http:// address loads as typed, never upgraded.
                  navigate(shell, [NSString stringWithFormat:@"http://127.0.0.1:%u/explicit", port]);
                  typedWait(^BOOL { return typedLoadedPath(shell, port, @"/explicit"); }, 10, 122, @"explicit http", ^{
                    if (httpFallbackCount != before + 1) { typedFail(122, @"explicit http was upgraded"); return; }
                    ShellTypedInputHTTPSPortForTesting = 0;
                    close(silent);
                    TypedReload(shell, server, port, refused, @[@"/both", @"/a/../both2", @"/q?x=it's"], httpFallbackCount + 1);
                  });
                });
              });
            });
          });
        });
      });
    });
}

// https and http both refused: Reload starts again from https, also when
// WebKit rewrote the typed address ("/a/../both2", "it's").
static void TypedReload(ShellView *shell, int server, uint16_t port, uint16_t refused, NSArray<NSString *> *paths, NSUInteger count) {
    if (!paths.count) { TypedCredentials(shell, server, port, refused); return; }
    int dead = fixtureListen(0);
    uint16_t deadPort = fixturePort(dead);
    close(dead);
    if (!deadPort) { typedFail(119, @"no second refused port"); return; }
    ShellTypedInputHTTPSPortForTesting = refused;
    NSString *path = paths.firstObject;
    navigate(shell, [NSString stringWithFormat:@"127.0.0.1:%u%@", deadPort, path]);
    BOOL (^failedHTTP)(void) = ^BOOL {
        NSURL *failed = typedPage(shell).errorPage.failedURL;
        return [failed.scheme isEqual:@"http"] && failed.port.intValue == deadPort;
    };
    typedWait(^BOOL { return failedHTTP() && httpFallbackCount == count; }, 10, 120, [@"both refused " stringByAppendingString:path], ^{
      if (shell.securityLevel != ShellSecurityNone) { typedFail(120, @"error page shows Not secure"); return; }
      page_control(typedPage(shell).load, 0);
      typedWait(^BOOL { return failedHTTP() && httpFallbackCount == count + 1; }, 10, 120, [@"Reload tried https " stringByAppendingString:path], ^{
        TypedReload(shell, server, port, refused, [paths subarrayWithRange:NSMakeRange(1, paths.count - 1)], count + 2);
      });
    });
}

// A loopback server that asks for Basic credentials and counts requests and
// Authorization headers.
static _Atomic int typedAuthRequests, typedAuthHeaders;
static void typedAuthServe(int fd) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (;;) {
            int client = accept(fd, NULL, NULL);
            if (client < 0) return;
            char request[4096] = {0};
            ssize_t n = read(client, request, sizeof request - 1);
            if (n > 0) {
                typedAuthRequests++;
                if (strcasestr(request, "\nAuthorization:")) typedAuthHeaders++;
            }
            const char *reply = "HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"synthetic\"\r\n"
                                "Content-Length: 0\r\nConnection: close\r\n\r\n";
            write(client, reply, strlen(reply));
            close(client);
        }
    });
}

// Typed "user:password@host" upgraded to https never retries over http, where
// the password would travel in cleartext. An explicit http:// address with
// credentials does reach the server, which shows the check would catch it.
static void TypedCredentials(ShellView *shell, int server, uint16_t port, uint16_t refused) {
    int auth = fixtureListen(0);
    uint16_t authPort = fixturePort(auth);
    if (auth < 0 || !authPort) { typedFail(119, @"no credential server"); return; }
    typedAuthServe(auth);
    NSUInteger before = httpFallbackCount;
    ShellTypedInputHTTPSPortForTesting = refused;
    navigate(shell, [NSString stringWithFormat:@"user:secret@127.0.0.1:%u/auth", authPort]);
    typedWait(^BOOL { return typedPage(shell).errorPage != nil; }, 10, 121, @"credential https error page", ^{
      NSURL *failed = typedPage(shell).errorPage.failedURL;
      if (![failed.scheme isEqual:@"https"] || failed.port.intValue != refused) { typedFail(121, @"credentials did not try https"); return; }
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (httpFallbackCount != before || typedAuthRequests || typedAuthHeaders || !typedPage(shell).errorPage) {
          typedFail(121, @"credentials fell back to http"); return;
        }
        ShellTypedInputHTTPSPortForTesting = 0;
        navigate(shell, [NSString stringWithFormat:@"http://user:secret@127.0.0.1:%u/control", authPort]);
        typedWait(^BOOL { return typedAuthHeaders > 0; }, 10, 121, @"control request with credentials", ^{
          close(auth);
          close(server);
          typedTest = NO;
          printf("Typed address checks passed: c++ encoding, localhost:PORT, refused and TLS https fallback "
                 "(handshake error %ld), no link fallback, rewritten URLs, redirect, red chip, no certificate fallback, "
                 "Reload retries https, no cleartext credentials\n", (long)typedHandshakeCode);
          finishSmoke(0);
        });
      });
    });
}

static BOOL TypedSmokeOnce(void) {
    static BOOL started;
    if (started) return NO;
    started = YES;
    NSSet *before = [NSSet setWithArray:windows.allKeys];
    command(@"window");
    ShellView *shell = nil;
    for (NSString *wid in windows)
        if (![before containsObject:wid] && [windows[wid].contentView isKindOfClass:ShellView.class])
            shell = (ShellView *)windows[wid].contentView;
    if (!shell) { typedFail(119, @"no fresh window"); return YES; }
    TypedSmoke(shell);
    return YES;
}
