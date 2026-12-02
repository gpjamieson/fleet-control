<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Classroom Chromebook Fleet Control</title>
  <style>
    :root {
      --bg: #0f172a;
      --card: #1e293b;
      --border: #334155;
      --text: #f8fafc;
      --muted: #94a3b8;
      --accent: #3b82f6;
      --accent-hover: #2563eb;
      --danger: #ef4444;
      --danger-hover: #dc2626;
      --success: #22c55e;
      --warn: #f59e0b;
    }
    * { box-sizing: border-box; }
    body {
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      background: var(--bg);
      color: var(--text);
      margin: 0;
      padding: 24px 16px 48px;
      display: flex;
      justify-content: center;
    }
    .container { width: 100%; max-width: 660px; }
    h1 { font-size: 1.5rem; margin: 0 0 6px; }
    p.sub { color: var(--muted); margin: 0 0 20px; font-size: 0.92rem; }
    .card {
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 18px 20px;
      margin-bottom: 16px;
    }
    .card-title {
      font-size: 0.85rem;
      text-transform: uppercase;
      letter-spacing: 0.06em;
      color: var(--muted);
      margin: 0 0 14px;
      font-weight: 700;
    }
    .auth-row { display: flex; gap: 8px; flex-wrap: wrap; }
    input[type="password"], input[type="text"] {
      flex: 1;
      min-width: 180px;
      background: #0f172a;
      border: 1px solid var(--border);
      color: var(--text);
      padding: 10px 12px;
      border-radius: 8px;
      font-size: 0.92rem;
    }
    input[readonly] {
      color: var(--muted);
      cursor: default;
    }
    button {
      background: var(--accent);
      color: #fff;
      border: none;
      border-radius: 8px;
      padding: 10px 14px;
      font-weight: 600;
      font-size: 0.9rem;
      cursor: pointer;
    }
    button:hover { background: var(--accent-hover); }
    button.secondary { background: #334155; }
    button.secondary:hover { background: #475569; }
    button.danger { background: var(--danger); }
    button.danger:hover { background: var(--danger-hover); }
    button:disabled { opacity: 0.5; cursor: not-allowed; }
    .toggle-row {
      display: flex;
      align-items: center;
      justify-content: space-between;
      padding: 12px 0;
      border-bottom: 1px solid var(--border);
    }
    .toggle-row:last-child { border-bottom: none; padding-bottom: 0; }
    .toggle-row:first-of-type { padding-top: 0; }
    .toggle-info strong { display: block; font-size: 1rem; }
    .toggle-info span { color: var(--muted); font-size: 0.83rem; }
    .switch { position: relative; display: inline-block; width: 50px; height: 28px; flex-shrink: 0; }
    .switch input { opacity: 0; width: 0; height: 0; }
    .slider {
      position: absolute; cursor: pointer; inset: 0;
      background-color: #475569; border-radius: 28px; transition: 0.2s;
    }
    .slider:before {
      position: absolute; content: ""; height: 20px; width: 20px;
      left: 4px; bottom: 4px; background-color: white;
      border-radius: 50%; transition: 0.2s;
    }
    input:checked + .slider { background-color: var(--danger); }
    input:checked + .slider:before { transform: translateX(22px); }
    .master-card input:checked + .slider { background-color: var(--warn); }
    .domain-list {
      display: flex; flex-wrap: wrap; gap: 8px; margin-top: 12px;
    }
    .tag {
      background: #0f172a; border: 1px solid var(--border);
      border-radius: 20px; padding: 5px 12px; font-size: 0.85rem;
      display: inline-flex; align-items: center; gap: 8px;
    }
    .tag button {
      background: none; color: var(--muted); padding: 0; font-size: 1rem; line-height: 1;
    }
    .tag button:hover { color: var(--danger); background: none; }
    .publish-bar { display: flex; flex-direction: column; gap: 10px; }
    .publish-btn { width: 100%; padding: 14px; font-size: 1rem; }
    .status {
      font-size: 0.88rem; padding: 10px 12px; border-radius: 8px;
      background: #0f172a; border: 1px solid var(--border); color: var(--muted);
    }
    .status.ok { border-color: var(--success); color: #86efac; }
    .status.err { border-color: var(--danger); color: #fca5a5; }
    .ota-meta {
      margin-top: 10px;
      font-size: 0.82rem;
      color: var(--muted);
      word-break: break-all;
    }
    .row-gap { display: flex; gap: 8px; flex-wrap: wrap; margin-top: 10px; }
  </style>
</head>
<body>
<div class="container">
  <h1>Chromebook Fleet Control</h1>
  <p class="sub">Policies sync automatically to all classroom Chromebooks within 30–60 seconds.</p>

  <div class="card">
    <div class="card-title">GitHub Authentication (Fine-Grained PAT)</div>
    <div class="auth-row">
      <input type="password" id="tokenInput" placeholder="Paste github_pat_... token" />
      <button id="connectBtn">Load Policy</button>
      <button id="copyUrlBtn" class="secondary" title="Copies URL with #token= for Edge InPrivate shortcut">Copy Edge InPrivate URL</button>
    </div>
  </div>

  <div class="card master-card">
    <div class="toggle-row">
      <div class="toggle-info">
        <strong>Global Master Switch (Lock All Categories)</strong>
        <span>Quickly toggle all five category blocks on or off together</span>
      </div>
      <label class="switch">
        <input type="checkbox" id="masterToggle" />
        <span class="slider"></span>
      </label>
    </div>
  </div>

  <div class="card">
    <div class="card-title">Category Blocks</div>
    <div class="toggle-row">
      <div class="toggle-info">
        <strong>Block YouTube</strong>
        <span>youtube.com, youtube.ca, youtu.be, youtubekids.com, youtube-nocookie.com</span>
      </div>
      <label class="switch"><input type="checkbox" class="cat-toggle" id="block_youtube" /><span class="slider"></span></label>
    </div>
    <div class="toggle-row">
      <div class="toggle-info">
        <strong>Block AI Chatbots</strong>
        <span>chatgpt.com, claude.ai, gemini.google.com, perplexity.ai, copilot.microsoft.com</span>
      </div>
      <label class="switch"><input type="checkbox" class="cat-toggle" id="block_ai" /><span class="slider"></span></label>
    </div>
    <div class="toggle-row">
      <div class="toggle-info">
        <strong>Block Search Engines</strong>
        <span>Google Search, Bing, DuckDuckGo, Yahoo, Brave, Ecosia (keeps Classroom/Drive working)</span>
      </div>
      <label class="switch"><input type="checkbox" class="cat-toggle" id="block_search" /><span class="slider"></span></label>
    </div>
    <div class="toggle-row">
      <div class="toggle-info">
        <strong>Block Browser Games</strong>
        <span>poki.com, coolmathgames.com, crazygames.com, y8.com, friv.com, agar.io, slither.io</span>
      </div>
      <label class="switch"><input type="checkbox" class="cat-toggle" id="block_games" /><span class="slider"></span></label>
    </div>
    <div class="toggle-row">
      <div class="toggle-info">
        <strong>Block Social &amp; Chat</strong>
        <span>tiktok.com, instagram.com, snapchat.com, discord.com, reddit.com, x.com</span>
      </div>
      <label class="switch"><input type="checkbox" class="cat-toggle" id="block_social" /><span class="slider"></span></label>
    </div>
  </div>

  <div class="card">
    <div class="card-title">Custom Blocked Domains</div>
    <div class="auth-row">
      <input type="text" id="newDomainInput" placeholder="e.g. slope-game.github.io" />
      <button id="addDomainBtn" class="secondary">Add</button>
    </div>
    <div class="domain-list" id="domainList"></div>
  </div>

  <div class="card">
    <div class="card-title">Over-the-Air (OTA) Script Release &amp; Fleet Power</div>
    <p class="sub" style="margin-bottom:12px;">
      Automatically reads <code>FLEET_VERSION</code> from <code>ft.sh</code> in your repo and computes its SHA-256 hash.
    </p>
    <div class="auth-row">
      <input type="text" id="targetVerInput" placeholder="Auto-detected from ft.sh" readonly />
      <button id="fetchShaBtn" class="secondary">Fetch ft.sh &amp; Stage OTA</button>
      <button id="clearOtaBtn" class="secondary" title="Clear active OTA target">Clear</button>
    </div>
    <div class="ota-meta" id="otaMeta">Active OTA Target: none</div>
    <div class="row-gap">
      <button id="shutdownBtn" class="danger" style="width:100%;">Power Off All Awake Chromebooks (5-Min Window)</button>
    </div>
  </div>

  <div class="publish-bar">
    <button id="publishBtn" class="publish-btn" disabled>Publish Changes to Fleet</button>
    <div id="statusBox" class="status">Waiting for GitHub token...</div>
  </div>
</div>

<script>
  const OWNER = "gpjamieson";
  const REPO = "fleet-control";
  const POLICY_PATH = "policy.json";
  const SCRIPT_PATH = "ft.sh";
  const API_BASE = `https://api.github.com/repos/${OWNER}/${REPO}/contents`;

  let fileSha = null;
  let extraDomains = [];
  let otaTargetVersion = "";
  let otaScriptSha256 = "";
  let shutdownAfter = 0;

  const tokenInput = document.getElementById("tokenInput");
  const connectBtn = document.getElementById("connectBtn");
  const copyUrlBtn = document.getElementById("copyUrlBtn");
  const publishBtn = document.getElementById("publishBtn");
  const statusBox = document.getElementById("statusBox");
  const masterToggle = document.getElementById("masterToggle");
  const catToggles = Array.from(document.querySelectorAll(".cat-toggle"));
  const newDomainInput = document.getElementById("newDomainInput");
  const addDomainBtn = document.getElementById("addDomainBtn");
  const domainList = document.getElementById("domainList");
  const targetVerInput = document.getElementById("targetVerInput");
  const fetchShaBtn = document.getElementById("fetchShaBtn");
  const clearOtaBtn = document.getElementById("clearOtaBtn");
  const otaMeta = document.getElementById("otaMeta");
  const shutdownBtn = document.getElementById("shutdownBtn");

  function setStatus(msg, type = "") {
    statusBox.textContent = msg;
    statusBox.className = "status " + type;
  }

  function updateMasterState() {
    masterToggle.checked = catToggles.every(cb => cb.checked);
  }

  function renderOtaMeta() {
    targetVerInput.value = otaTargetVersion;
    if (otaTargetVersion && otaScriptSha256) {
      otaMeta.textContent = `Active OTA Target: ${otaTargetVersion} | SHA-256: ${otaScriptSha256}`;
    } else {
      otaMeta.textContent = "Active OTA Target: none";
    }
  }

  masterToggle.addEventListener("change", () => {
    catToggles.forEach(cb => { cb.checked = masterToggle.checked; });
  });
  catToggles.forEach(cb => cb.addEventListener("change", updateMasterState));

  function renderDomains() {
    domainList.innerHTML = "";
    extraDomains.forEach((dom, idx) => {
      const tag = document.createElement("span");
      tag.className = "tag";
      tag.textContent = dom;
      const btn = document.createElement("button");
      btn.textContent = "×";
      btn.title = "Remove";
      btn.onclick = () => {
        extraDomains.splice(idx, 1);
        renderDomains();
      };
      tag.appendChild(btn);
      domainList.appendChild(tag);
    });
  }

  function addDomain() {
    const val = newDomainInput.value.trim().toLowerCase().replace(/^https?:\/\//, "").replace(/\/.*$/, "");
    if (!val) return;
    if (!extraDomains.includes(val)) {
      extraDomains.push(val);
      renderDomains();
    }
    newDomainInput.value = "";
  }

  addDomainBtn.addEventListener("click", addDomain);
  newDomainInput.addEventListener("keydown", e => { if (e.key === "Enter") addDomain(); });

  function getHeaders(token) {
    return {
      "Authorization": `Bearer ${token}`,
      "Accept": "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      "Content-Type": "application/json"
    };
  }

  async function sha256HexFromUint8(bytes) {
    const hashBuffer = await crypto.subtle.digest("SHA-256", bytes);
    return Array.from(new Uint8Array(hashBuffer))
      .map(b => b.toString(16).padStart(2, "0"))
      .join("");
  }

  function base64ToUint8(b64) {
    const clean = b64.replace(/\s/g, "");
    const bin = atob(clean);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  async function loadPolicy() {
    const token = tokenInput.value.trim();
    if (!token) {
      setStatus("Please paste your GitHub fine-grained token first.", "err");
      return;
    }
    try { localStorage.setItem("gh_fleet_pat", token); } catch (_) {}
    setStatus("Loading policy.json from GitHub...");

    try {
      const res = await fetch(`${API_BASE}/${POLICY_PATH}?t=${Date.now()}`, {
        headers: getHeaders(token),
        cache: "no-store"
      });
      if (!res.ok) throw new Error(`GitHub HTTP ${res.status}`);
      const data = await res.json();
      fileSha = data.sha;
      const decoded = JSON.parse(new TextDecoder().decode(base64ToUint8(data.content)));

      catToggles.forEach(cb => { cb.checked = Boolean(decoded[cb.id]); });
      updateMasterState();
      extraDomains = Array.isArray(decoded.extra_blocked_domains) ? decoded.extra_blocked_domains : [];
      renderDomains();

      otaTargetVersion = decoded.target_version || "";
      otaScriptSha256 = decoded.script_sha256 || "";
      shutdownAfter = decoded.shutdown_after || 0;
      renderOtaMeta();

      publishBtn.disabled = false;
      setStatus("Connected. Adjust switches or stage an OTA update and click Publish.", "ok");
    } catch (err) {
      setStatus(`Failed to load policy: ${err.message}`, "err");
    }
  }

  fetchShaBtn.addEventListener("click", async () => {
    const token = tokenInput.value.trim();
    if (!token) {
      setStatus("Load your GitHub token first.", "err");
      return;
    }
    setStatus("Fetching ft.sh from GitHub API and detecting version...");
    try {
      const res = await fetch(`${API_BASE}/${SCRIPT_PATH}?t=${Date.now()}`, {
        headers: getHeaders(token),
        cache: "no-store"
      });
      if (!res.ok) throw new Error(`GitHub HTTP ${res.status} fetching ft.sh`);
      const data = await res.json();
      const scriptBytes = base64ToUint8(data.content);
      const scriptText = new TextDecoder().decode(scriptBytes);
      const match = scriptText.match(/^FLEET_VERSION="([^"]+)"/m);
      if (!match) {
        setStatus('Could not find FLEET_VERSION="..." inside ft.sh.', "err");
        return;
      }
      otaTargetVersion = match[1].trim();
      otaScriptSha256 = await sha256HexFromUint8(scriptBytes);
      renderOtaMeta();
      setStatus(`Detected ${otaTargetVersion} & computed SHA-256. Click Publish Changes to Fleet to push OTA!`, "ok");
    } catch (err) {
      setStatus(`OTA fetch failed: ${err.message}`, "err");
    }
  });

  clearOtaBtn.addEventListener("click", () => {
    otaTargetVersion = "";
    otaScriptSha256 = "";
    renderOtaMeta();
    setStatus("OTA target cleared. Click Publish Changes to Fleet to save.", "ok");
  });

  async function publishPolicy() {
    const token = tokenInput.value.trim();
    if (!token || !fileSha) return;

    const payloadObj = {};
    catToggles.forEach(cb => { payloadObj[cb.id] = cb.checked; });
    payloadObj.extra_blocked_domains = extraDomains;
    if (otaTargetVersion && otaScriptSha256) {
      payloadObj.target_version = otaTargetVersion;
      payloadObj.script_sha256 = otaScriptSha256;
    }
    if (shutdownAfter > 0) {
      payloadObj.shutdown_after = shutdownAfter;
    }

    const jsonStr = JSON.stringify(payloadObj, null, 2) + "\n";
    const utf8Bytes = new TextEncoder().encode(jsonStr);
    let binStr = "";
    utf8Bytes.forEach(b => { binStr += String.fromCharCode(b); });
    const b64 = btoa(binStr);

    publishBtn.disabled = true;
    setStatus("Publishing policy.json to GitHub...");

    try {
      const res = await fetch(`${API_BASE}/${POLICY_PATH}`, {
        method: "PUT",
        headers: getHeaders(token),
        body: JSON.stringify({
          message: "Update fleet policy via web dashboard",
          content: b64,
          sha: fileSha
        })
      });
      if (!res.ok) throw new Error(`GitHub HTTP ${res.status}`);
      const data = await res.json();
      fileSha = data.content.sha;
      setStatus("Published! All online Chromebooks will sync within ~30–60 seconds.", "ok");
    } catch (err) {
      setStatus(`Publish failed: ${err.message}`, "err");
    } finally {
      publishBtn.disabled = false;
    }
  }

  shutdownBtn.addEventListener("click", async () => {
    if (!confirm("Shut down all currently awake Chromebooks within the next 30 seconds?")) return;
    shutdownAfter = Math.floor(Date.now() / 1000);
    await publishPolicy();
  });

  copyUrlBtn.addEventListener("click", async () => {
    const token = tokenInput.value.trim();
    if (!token) {
      setStatus("Paste your token first before copying the auto-login URL.", "err");
      return;
    }
    const base = window.location.href.split("#")[0];
    const fullUrl = `${base}#token=${encodeURIComponent(token)}`;
    try {
      await navigator.clipboard.writeText(fullUrl);
      setStatus("Copied auto-login URL! Paste it into your Edge --inprivate shortcut.", "ok");
    } catch (_) {
      prompt("Copy this URL for your Edge --inprivate shortcut:", fullUrl);
    }
  });

  connectBtn.addEventListener("click", loadPolicy);
  publishBtn.addEventListener("click", publishPolicy);

  // Check URL hash (#token=...) first, then localStorage
  const hashMatch = window.location.hash.match(/token=([^&]+)/);
  if (hashMatch) {
    tokenInput.value = decodeURIComponent(hashMatch[1]);
    history.replaceState(null, "", window.location.pathname + window.location.search);
    loadPolicy();
  } else {
    try {
      const saved = localStorage.getItem("gh_fleet_pat");
      if (saved) {
        tokenInput.value = saved;
        loadPolicy();
      }
    } catch (_) {}
  }
</script>
</body>
</html>
