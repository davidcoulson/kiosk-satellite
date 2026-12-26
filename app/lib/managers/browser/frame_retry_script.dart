import 'dart:convert';

/// Loads the page's iframes that show one of [urls] again and answers how many
/// there were. Shadow roots are searched too: Home Assistant's cards live in
/// them. The WebView reports failed images and scripts the same way as failed
/// frames, so an address no iframe has is ignored here.
///
/// shortcut: a frame whose address redirected before failing, or one nested in
/// another frame, is not found. Match by frame once the WebView reports which
/// frame failed.
String retryFramesJs(Set<String> urls) =>
    '''
(function () {
  function address(url) {
    try { return new URL(url, location.href).href.split('#')[0]; }
    catch (e) { return ''; }
  }
  var failed = ${jsonEncode(urls.toList())}.map(address);
  var count = 0;
  (function walk(root) {
    root.querySelectorAll('*').forEach(function (el) {
      if (el.shadowRoot) walk(el.shadowRoot);
      if (el.localName !== 'iframe' || !el.src) return;
      if (failed.indexOf(address(el.src)) < 0) return;
      el.src = el.src;
      count++;
    });
  })(document);
  return count;
})()
''';
