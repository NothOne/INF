export 'inf_webview.dart' show InfWebView;

/// Weibo's own pages (the birthday gifts, old activity pages) still link pictures as
/// http://ww*.sinaimg.cn, which Android will not fetch; the same pictures are served over HTTPS.
/// Run once a page has loaded; it also catches pictures the page adds later.
const upgradeSinaimgScript = r'''
(function () {
  if (window.__infUpgrade) return;
  window.__infUpgrade = true;
  var plain = /^http:\/\/([^\/]*\.)?sinaimg\.cn\//;
  function fix(node) {
    if (node.tagName === 'IMG' && plain.test(node.getAttribute('src') || '')) {
      node.src = 'https' + node.getAttribute('src').slice(4);
    }
  }
  function scan(node) {
    if (!node.querySelectorAll) return;
    fix(node);
    node.querySelectorAll('img').forEach(fix);
  }
  scan(document.documentElement);
  new MutationObserver(function (changes) {
    changes.forEach(function (change) {
      if (change.type === 'attributes') fix(change.target);
      change.addedNodes.forEach(scan);
    });
  }).observe(document.documentElement, {subtree: true, childList: true, attributes: true, attributeFilter: ['src']});
})();
''';
