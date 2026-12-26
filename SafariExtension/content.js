/* HTML2PDF pour Safari — Script de contenu
 * Fournit la sérialisation HTML complète (avec inlining CSS même-origine),
 * l'ouverture du schéma URL html2pdf://capture-safari et l'impression format diapositives.
 */
(function () {
  "use strict";

  if (globalThis.__html2pdfContentLoaded) {
    return;
  }
  globalThis.__html2pdfContentLoaded = true;

  const ext = globalThis.browser || globalThis.chrome;

  function sanitizeFilename(rawTitle) {
    const base = (rawTitle || "page-safari")
      .replace(/[\/\\:*?"<>|]/g, " - ")
      .replace(/\s+/g, " ")
      .trim()
      .slice(0, 140);
    return (base || "page-safari") + ".html";
  }

  function detectPageGeometry() {
    const pages = Array.from(document.querySelectorAll(".page"));
    let cssPageSize = null;

    for (const sheet of Array.from(document.styleSheets)) {
      let rules;
      try {
        rules = sheet.cssRules;
      } catch (_err) {
        continue;
      }
      if (!rules) {
        continue;
      }
      for (const rule of Array.from(rules)) {
        if (rule.type === CSSRule.PAGE_RULE && rule.style && rule.style.size) {
          cssPageSize = rule.style.size.trim();
          break;
        }
      }
      if (cssPageSize) {
        break;
      }
    }

    let slideWidth = null;
    let slideHeight = null;
    if (pages.length > 0) {
      const rect = pages[0].getBoundingClientRect();
      if (rect.width > 50 && rect.height > 50) {
        slideWidth = Math.round(rect.width * 100) / 100;
        slideHeight = Math.round(rect.height * 100) / 100;
      }
    }

    return {
      title: document.title || location.hostname || "Sans titre",
      url: location.href,
      slideCount: pages.length,
      cssPageSize: cssPageSize,
      slideWidth: slideWidth,
      slideHeight: slideHeight
    };
  }

  function collectInlinedStylesheets() {
    const chunks = [];
    for (const sheet of Array.from(document.styleSheets)) {
      const owner = sheet.ownerNode;
      // Ne pas dupliquer les balises <style> déjà présentes dans le DOM
      if (!owner || owner.tagName !== "LINK") {
        continue;
      }
      let rules;
      try {
        rules = sheet.cssRules;
      } catch (_crossOrigin) {
        continue;
      }
      if (!rules || rules.length === 0) {
        continue;
      }
      const cssText = Array.from(rules)
        .map(function (r) {
          return r.cssText;
        })
        .join("\n");
      if (cssText.trim()) {
        chunks.push({
          href: sheet.href || "",
          cssText: cssText
        });
      }
    }
    return chunks;
  }

  function serializeDocumentHTML() {
    const clone = document.documentElement.cloneNode(true);
    const head = clone.querySelector("head") || clone.insertBefore(document.createElement("head"), clone.firstChild);

    // Ajoute une balise <base> si absente pour les ressources relatives restantes
    if (!head.querySelector("base") && location.href && /^https?:/i.test(location.href)) {
      const baseEl = document.createElement("base");
      baseEl.setAttribute("href", location.href);
      head.insertBefore(baseEl, head.firstChild);
    }

    // Inline les feuilles CSS externes de même origine (préserve @font-face, @page, @media print)
    const inlined = collectInlinedStylesheets();
    const inlinedHrefs = new Set();
    for (const item of inlined) {
      const styleEl = document.createElement("style");
      styleEl.setAttribute("data-html2pdf-inlined", item.href || "stylesheet");
      styleEl.textContent = item.cssText;
      head.appendChild(styleEl);
      if (item.href) {
        inlinedHrefs.add(item.href);
      }
    }

    // Retire les <link rel="stylesheet"> qui viennent d'être inlinés
    if (inlinedHrefs.size > 0) {
      const links = Array.from(clone.querySelectorAll('link[rel="stylesheet"]'));
      for (const link of links) {
        const href = link.getAttribute("href");
        if (!href) {
          continue;
        }
        try {
          const resolved = new URL(href, location.href).href;
          if (inlinedHrefs.has(resolved)) {
            link.remove();
          }
        } catch (_err) {
          // Ignore malformed href
        }
      }
    }

    // Retire les scripts temporaires injectés par l'extension
    const tempNodes = clone.querySelectorAll("[data-html2pdf-temp]");
    tempNodes.forEach(function (n) {
      n.remove();
    });

    let doctype = "<!DOCTYPE html>";
    if (document.doctype) {
      const dt = document.doctype;
      doctype =
        "<!DOCTYPE " +
        dt.name +
        (dt.publicId ? ' PUBLIC "' + dt.publicId + '"' : "") +
        (!dt.publicId && dt.systemId ? " SYSTEM" : "") +
        (dt.systemId ? ' "' + dt.systemId + '"' : "") +
        ">";
    }

    const html = doctype + "\n" + clone.outerHTML;
    return {
      ok: true,
      html: html,
      filename: sanitizeFilename(document.title),
      inlinedCount: inlined.length,
      byteLength: new Blob([html]).size
    };
  }

  function downloadHTMLInPage(html, filename) {
    const blob = new Blob([html], { type: "text/html;charset=utf-8" });
    const blobUrl = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = blobUrl;
    a.download = filename || "page-safari.html";
    a.style.display = "none";
    a.setAttribute("data-html2pdf-temp", "1");
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(function () {
      URL.revokeObjectURL(blobUrl);
    }, 4000);
    return { ok: true };
  }

  function triggerNativeAppCapture() {
    const link = document.createElement("a");
    link.href = "html2pdf://capture-safari";
    link.style.display = "none";
    link.setAttribute("data-html2pdf-temp", "1");
    document.body.appendChild(link);
    link.click();
    setTimeout(function () {
      link.remove();
    }, 250);
    return { ok: true };
  }

  function triggerSlidePrint() {
    const info = detectPageGeometry();
    const existing = document.getElementById("html2pdf-slide-print-style");
    if (existing) {
      existing.remove();
    }

    let sizeRule = "";
    if (!info.cssPageSize && info.slideWidth && info.slideHeight) {
      sizeRule = "size: " + info.slideWidth + "px " + info.slideHeight + "px;";
    }

    const styleEl = document.createElement("style");
    styleEl.id = "html2pdf-slide-print-style";
    styleEl.setAttribute("data-html2pdf-temp", "1");
    styleEl.textContent =
      "@media print {\n" +
      "  @page { " + sizeRule + " margin: 0; }\n" +
      "  html, body { margin: 0 !important; padding: 0 !important; -webkit-print-color-adjust: exact !important; print-color-adjust: exact !important; }\n" +
      (info.slideCount > 0
        ? "  .page { margin: 0 !important; box-shadow: none !important; break-after: page; page-break-after: always; }\n" +
          "  .page:last-of-type { break-after: auto; page-break-after: auto; }\n"
        : "") +
      "}\n";

    (document.head || document.documentElement).appendChild(styleEl);

    const cleanup = function () {
      const node = document.getElementById("html2pdf-slide-print-style");
      if (node) {
        node.remove();
      }
      window.removeEventListener("afterprint", cleanup);
    };
    window.addEventListener("afterprint", cleanup);

    setTimeout(function () {
      window.print();
    }, 60);

    return {
      ok: true,
      slideCount: info.slideCount,
      cssPageSize: info.cssPageSize,
      slideWidth: info.slideWidth,
      slideHeight: info.slideHeight
    };
  }

  if (ext && ext.runtime && ext.runtime.onMessage) {
    ext.runtime.onMessage.addListener(function (message, _sender, sendResponse) {
      if (!message || !message.action) {
        return false;
      }

      try {
        if (message.action === "getPageInfo") {
          sendResponse({ ok: true, info: detectPageGeometry() });
          return false;
        }
        if (message.action === "serializeHTML") {
          sendResponse(serializeDocumentHTML());
          return false;
        }
        if (message.action === "downloadInPage") {
          sendResponse(downloadHTMLInPage(message.html, message.filename));
          return false;
        }
        if (message.action === "triggerAppCapture") {
          sendResponse(triggerNativeAppCapture());
          return false;
        }
        if (message.action === "printSlides") {
          sendResponse(triggerSlidePrint());
          return false;
        }
      } catch (err) {
        sendResponse({ ok: false, error: err && err.message ? err.message : String(err) });
      }
      return false;
    });
  }
})();
