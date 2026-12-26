/* HTML2PDF pour Safari — Background Service Worker (Manifest V3) */
(function () {
  "use strict";

  const ext = globalThis.browser || globalThis.chrome;

  async function downloadHTMLContent(html, filename) {
    if (!ext || !ext.downloads || typeof ext.downloads.download !== "function") {
      return { ok: false, fallbackRequired: true };
    }

    // Encode en UTF-8 data URL pour fonctionner dans les service workers sans URL.createObjectURL
    const dataUrl = "data:text/html;charset=utf-8," + encodeURIComponent(html);
    try {
      const downloadId = await ext.downloads.download({
        url: dataUrl,
        filename: filename || "page-safari.html",
        saveAs: true
      });
      return { ok: true, downloadId: downloadId };
    } catch (err) {
      return {
        ok: false,
        fallbackRequired: true,
        error: err && err.message ? err.message : String(err)
      };
    }
  }

  if (ext && ext.runtime && ext.runtime.onMessage) {
    ext.runtime.onMessage.addListener(function (message, _sender, sendResponse) {
      if (!message || message.action !== "downloadHTML") {
        return false;
      }

      downloadHTMLContent(message.html, message.filename)
        .then(function (result) {
          sendResponse(result);
        })
        .catch(function (err) {
          sendResponse({
            ok: false,
            fallbackRequired: true,
            error: err && err.message ? err.message : String(err)
          });
        });

      return true;
    });
  }
})();
