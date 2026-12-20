// Installed before page scripts, in the browser's isolated main-frame world.
// Irreversible vetoes catch transient controls and scripts removed before idle.
(() => {
    if (location.protocol !== 'https:') return;
    const unsafe = 'script,form,input,button,textarea,select,[contenteditable],[role=textbox],' +
        'iframe,frame,object,embed,video,audio,canvas,svg,details,dialog,[download],' +
        '[aria-busy=true],[role=progressbar],meta[http-equiv],template';
    let blocked = false;
    const observer = new MutationObserver(records => {
        for (const record of records) {
            for (const node of record.addedNodes) {
                if (node.nodeType === Node.ELEMENT_NODE &&
                    (node.matches(unsafe) || node.querySelector(unsafe))) return veto();
            }
        }
    });
    function veto() {
        blocked = true;
        observer.disconnect();
    }
    observer.observe(document, {childList:true, subtree:true});
    for (const event of ['beforeinput','input','change','submit','drop','paste','click','play','pagehide'])
        addEventListener(event, veto, {once:true, capture:true});

    globalThis.readOnlyPosition = () => {
        if (blocked || location.protocol !== 'https:' || document.readyState !== 'complete' ||
            !['text/html','text/plain'].includes(document.contentType) ||
            !document.body || document.designMode !== 'off' || document.querySelector(unsafe) ||
            !getSelection()?.isCollapsed || document.fullscreenElement || document.pictureInPictureElement ||
            history.length !== 1 || history.state != null || window.opener ||
            navigator.serviceWorker?.controller || sessionStorage.length) return null;
        for (const element of document.querySelectorAll('*')) {
            if (element.shadowRoot || element.localName.includes('-') ||
                element.isContentEditable || (element.href && /^javascript:/i.test(element.href)) ||
                element.getAttributeNames().some(name => name.startsWith('on')) ||
                (element !== document.scrollingElement && (element.scrollLeft || element.scrollTop))) return null;
        }
        return [location.href, scrollX, scrollY];
    };
})();
