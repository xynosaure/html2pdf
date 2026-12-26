/* HTML2PDF pour Safari — Contrôleur de la fenêtre popup */
(function () {
  "use strict";

  const ext = globalThis.browser || globalThis.chrome;

  const pageTitleEl = document.getElementById("pageTitle");
  const pageMetaEl = document.getElementById("pageMeta");
  const statusEl = document.getElementById("status");
  const btnSendToApp = document.getElementById("btnSendToApp");
  const btnSaveHtml = document.getElementById("btnSaveHtml");
  const btnPrintSlides = document.getElementById("btnPrintSlides");

  function setStatus(message, type) {
    statusEl.textContent = message;
    statusEl.className = "status " + (type || "ok");
    statusEl.hidden = false;
  }

  function setBusy(isBusy) {
    btnSendToApp.disabled = isBusy;
    btnSaveHtml.disabled = isBusy;
    btnPrintSlides.disabled = isBusy;
  }

  async function getActiveTab() {
    const tabs = await ext.tabs.query({ active: true, currentWindow: true });
    if (!tabs || tabs.length === 0) {
      throw new Error("Aucun onglet actif détecté.");
    }
    return tabs[0];
  }

  async function sendToTab(tabId, payload) {
    try {
      return await ext.tabs.sendMessage(tabId, payload);
    } catch (_firstErr) {
      // Injecte content.js à la demande si l'onglet était ouvert avant l'activation de l'extension
      if (ext.scripting && typeof ext.scripting.executeScript === "function") {
        await ext.scripting.executeScript({
          target: { tabId: tabId },
          files: ["content.js"]
        });
        return await ext.tabs.sendMessage(tabId, payload);
      }
      throw new Error("Impossible d'accéder au contenu de cette page (page système ou restreinte).");
    }
  }

  function downloadViaAnchor(html, filename) {
    const blob = new Blob([html], { type: "text/html;charset=utf-8" });
    const blobUrl = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = blobUrl;
    a.download = filename || "page-safari.html";
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(function () {
      URL.revokeObjectURL(blobUrl);
    }, 3000);
  }

  function formatBytes(bytes) {
    if (!bytes || bytes < 1024) {
      return (bytes || 0) + " o";
    }
    if (bytes < 1024 * 1024) {
      return (bytes / 1024).toFixed(1) + " Ko";
    }
    return (bytes / (1024 * 1024)).toFixed(2) + " Mo";
  }

  async function loadPageInfo() {
    try {
      const tab = await getActiveTab();
      pageTitleEl.textContent = tab.title || tab.url || "Onglet actif";

      const res = await sendToTab(tab.id, { action: "getPageInfo" });
      if (res && res.ok && res.info) {
        const info = res.info;
        pageTitleEl.textContent = info.title;
        if (info.slideCount > 0) {
          const dim =
            info.cssPageSize ||
            (info.slideWidth && info.slideHeight
              ? info.slideWidth + "×" + info.slideHeight + " px"
              : "taille auto");
          pageMetaEl.textContent = info.slideCount + " diapositive(s) détectée(s) • " + dim;
        } else if (info.cssPageSize) {
          pageMetaEl.textContent = "Page HTML • @page " + info.cssPageSize;
        } else {
          pageMetaEl.textContent = "Page web standard";
        }
      } else {
        pageMetaEl.textContent = "Prêt pour la capture";
      }
    } catch (_err) {
      pageTitleEl.textContent = "Page non inspectable";
      pageMetaEl.textContent = "Essayez « Envoyer à HTML2PDF.app » ou ouvrez une page HTML.";
    }
  }

  btnSendToApp.addEventListener("click", async function () {
    setBusy(true);
    try {
      const tab = await getActiveTab();
      try {
        await sendToTab(tab.id, { action: "triggerAppCapture" });
      } catch (_err) {
        // Repli direct via lien dans le popup si la page refuse le script
        const a = document.createElement("a");
        a.href = "html2pdf://capture-safari";
        document.body.appendChild(a);
        a.click();
        a.remove();
      }
      setStatus("Demande envoyée à HTML2PDF.app.", "ok");
    } catch (err) {
      setStatus("Erreur : " + (err.message || err), "error");
    } finally {
      setBusy(false);
    }
  });

  btnSaveHtml.addEventListener("click", async function () {
    setBusy(true);
    try {
      const tab = await getActiveTab();
      const res = await sendToTab(tab.id, { action: "serializeHTML" });
      if (!res || !res.ok || !res.html) {
        throw new Error((res && res.error) || "Échec de la sérialisation HTML.");
      }

      let downloaded = false;
      try {
        const bgRes = await ext.runtime.sendMessage({
          action: "downloadHTML",
          html: res.html,
          filename: res.filename
        });
        downloaded = Boolean(bgRes && bgRes.ok);
      } catch (_bgErr) {
        downloaded = false;
      }

      if (!downloaded) {
        try {
          const dlRes = await sendToTab(tab.id, {
            action: "downloadInPage",
            html: res.html,
            filename: res.filename
          });
          downloaded = Boolean(dlRes && dlRes.ok);
        } catch (_tabDlErr) {
          downloaded = false;
        }
      }

      if (!downloaded) {
        downloadViaAnchor(res.html, res.filename);
      }

      const detail =
        res.inlinedCount > 0
          ? " (" + formatBytes(res.byteLength) + ", " + res.inlinedCount + " CSS intégré(s))"
          : " (" + formatBytes(res.byteLength) + ")";
      setStatus("Exporté : " + res.filename + detail, "ok");
    } catch (err) {
      setStatus("Erreur : " + (err.message || err), "error");
    } finally {
      setBusy(false);
    }
  });

  btnPrintSlides.addEventListener("click", async function () {
    setBusy(true);
    try {
      const tab = await getActiveTab();
      const res = await sendToTab(tab.id, { action: "printSlides" });
      if (!res || !res.ok) {
        throw new Error((res && res.error) || "Impossible d'ouvrir l'impression.");
      }
      const msg =
        res.slideCount > 0
          ? "Dialogue d'impression ouvert (" + res.slideCount + " diapositive(s)). Choisissez « Enregistrer au format PDF »."
          : "Dialogue d'impression ouvert. Choisissez « Enregistrer au format PDF ».";
      setStatus(msg, "ok");
    } catch (err) {
      setStatus("Erreur : " + (err.message || err), "error");
    } finally {
      setBusy(false);
    }
  });

  loadPageInfo();
})();
