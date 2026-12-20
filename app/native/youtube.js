// Isolated main-frame script. Leave the player, previews and media controls alone.
(() => {
    if (location.origin !== 'https://www.youtube.com' &&
        location.origin !== 'https://youtube.com') return;

    const cards = 'ytd-compact-video-renderer, ytd-rich-item-renderer, ytd-comment-thread-renderer';
    const thumbnails = 'ytd-thumbnail img, yt-thumbnail-view-model img, img.ytCoreImageHost';
    const selectors = cards + ', ' + thumbnails;

    function prepare(element) {
        if (element.localName === 'img') {
            if (element.closest('#movie_player, #player, ytd-video-preview') ||
                element.hasAttribute('loading') || element.fetchPriority === 'high') return;
            element.loading = 'lazy';
            if (element.decoding === 'auto') element.decoding = 'async';
        } else if ('contentVisibility' in element.style && !element.style.contentVisibility) {
            // Remember measured heights when scrolling back up the feed.
            element.style.containIntrinsicHeight = 'auto 120px';
            element.style.contentVisibility = 'auto';
        }
    }
    // Recommendations are added incrementally, including on same-document navigation.
    // Inspect only new subtrees and never hold references to removed cards.
    new MutationObserver(records => {
        for (const record of records) {
            for (const node of record.addedNodes) {
                if (node.nodeType !== Node.ELEMENT_NODE || !node.isConnected) continue;
                if (node.matches(selectors)) prepare(node);
                if (node.childElementCount) node.querySelectorAll(selectors).forEach(prepare);
            }
        }
    }).observe(document, {childList: true, subtree: true});
})();
