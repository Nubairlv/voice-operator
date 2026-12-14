/* Voice Operator site: hero orb (hand-written 3D, no libraries), scroll reveals, flow highlight, phrase tabs, illustrative demo player. */
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;

/* ---------- hero orb: ~1100 points on a sphere, displaced by a simulated voice ---------- */
(function orb() {
  const c = $("#orb"), g = c.getContext("2d"); let W = 0, H = 0, dpr = 1, mx = 0, my = 0, tx = 0, ty = 0;
  const N = 1100, pts = [];
  for (let i = 0; i < N; i++) { const y = 1 - (i / (N - 1)) * 2, r = Math.sqrt(1 - y * y), th = Math.PI * (3 - Math.sqrt(5)) * i; pts.push([Math.cos(th) * r, y, Math.sin(th) * r]); }
  function size() { dpr = Math.min(2, devicePixelRatio || 1); W = c.clientWidth; H = c.clientHeight; c.width = W * dpr; c.height = H * dpr; g.setTransform(dpr, 0, 0, dpr, 0, 0); }
  addEventListener("resize", size); size();
  addEventListener("pointermove", e => { tx = (e.clientX / innerWidth - .5); ty = (e.clientY / innerHeight - .5); });
  let env = 0, t0 = performance.now();
  function frame(now) {
    const t = (now - t0) / 1000; mx += (tx - mx) * .04; my += (ty - my) * .04;
    // a speech-like envelope: bursts and pauses
    const target = Math.max(0, Math.sin(t * 1.9) * Math.sin(t * .55 + 1) + .15 * Math.sin(t * 7)); env += (target - env) * .08;
    g.clearRect(0, 0, W, H); g.globalCompositeOperation = "lighter";
    const R = Math.min(W, H) * .34, f = 3.2, ry = t * .22 + mx * 1.4, rx = .35 + my * .8, cy = Math.cos(ry), sy = Math.sin(ry), cx = Math.cos(rx), sx = Math.sin(rx);
    const proj = [];
    for (const [x, y, z] of pts) {
      const n = Math.sin(x * 4 + t * 2.3) + Math.sin(y * 5 - t * 1.7) + Math.sin(z * 3.5 + t * 2.9);
      const k = 1 + .075 * n * (.25 + env * 1.6);
      let X = x * k, Y = y * k, Z = z * k;
      let x1 = X * cy + Z * sy, z1 = -X * sy + Z * cy; let y1 = Y * cx - z1 * sx, z2 = Y * sx + z1 * cx;
      const s = f / (f + z2 + 1); proj.push([W / 2 + x1 * R * s, H / 2 + y1 * R * s, z2, s]);
    }
    proj.sort((a, b) => a[2] - b[2]);
    for (const [px, py, z, s] of proj) {
      const d = (z + 1) / 2, a = .18 + .75 * d, hue = 262 - 55 * d;
      g.fillStyle = `hsla(${hue},95%,${58 + 18 * d}%,${a})`; g.beginPath(); g.arc(px, py, 1 + 1.9 * s * (.6 + env * .5), 0, 7); g.fill();
    }
    // soft core glow
    const gr = g.createRadialGradient(W / 2, H / 2, 0, W / 2, H / 2, R * 1.2); gr.addColorStop(0, `rgba(110,90,255,${.10 + env * .12})`); gr.addColorStop(1, "rgba(110,90,255,0)");
    g.fillStyle = gr; g.fillRect(0, 0, W, H);
    if (!reduce) requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
})();

/* ---------- reveal on scroll, copy buttons, flow highlight ---------- */
const io = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) { e.target.classList.add("in"); io.unobserve(e.target); } }), { threshold: .12 });
$$(".reveal").forEach((el, i) => { el.style.transitionDelay = (i % 3) * 80 + "ms"; io.observe(el); });
$$(".copy").forEach(b => b.addEventListener("click", () => { navigator.clipboard.writeText($("#" + b.dataset.copy).innerText); b.textContent = "Copied"; setTimeout(() => b.textContent = "Copy", 1300); }));
(function flow() { const ns = $$("#flow .node"); let i = 0; if (reduce) return; setInterval(() => { ns.forEach(n => n.classList.remove("lit")); ns[i++ % ns.length].classList.add("lit"); }, 1000); })();

/* ---------- what you can say ---------- */
const SAY = {
  "Browsers": [["go to the third tab", "switch by position"], ["go to youtube", "tab by title or address, else opens the site"], ["switch to the gmail tab", ""], ["next tab / previous tab / last tab", ""], ["new tab", ""], ["close this tab", "not available in hands-free"], ["reload · go back · go forward", "Chromium browsers"]],
  "Any app": [["go to the first tab", "tab strip of whatever is in front"], ["click sign in", "a button, link or field by its label"], ["zoom in", "finds the menu item"], ["type hello in the search box then press enter", "finds the field first"], ["press command t", "plain key presses"], ["scroll down", ""], ["open brave · switch to notes", "tolerates mishearings"], ["open my downloads", "folders and files"]],
  "Finder": [["new finder window", ""], ["make a folder called reports", "in the front window"], ["move this to the trash", "asks first", "ask"], ["empty the trash", "asks first", "ask"]],
  "Notes": [["take a note that the invoice is due Friday", ""], ["new note called ideas saying try packs", ""], ["find my note about taxes", ""]],
  "Calendar": [["what's on my calendar today", "read-only"], ["what do i have tomorrow", ""], ["what's my next meeting", ""]],
  "Music": [["pause the music", ""], ["next song · previous song", ""], ["what's playing", ""], ["play despacito in music", "searches your library"]],
  "Mail": [["how many unread emails", ""], ["read my latest email", "sender and subject"], ["write an email to jane at example dot com about lunch", "opens a draft, never sends"], ["check my mail", ""]],
  "Hands-free": [["(tap the key once)", "mic stays open"], ["…then keep talking, one command at a time", "queued in order"], ["stop listening", "ends it"]]
};
(function say() {
  const tabs = $("#sayTabs"), panel = $("#sayPanel");
  function show(k) { $$("button", tabs).forEach(b => b.classList.toggle("on", b.textContent === k)); panel.innerHTML = SAY[k].map(([p, n, t]) => `<div class="say"><q>${p}</q><span>${t ? `<span class="tag ${t}">asks first</span> ` : ""}${t ? "" : n}</span></div>`).join(""); }
  Object.keys(SAY).forEach(k => { const b = document.createElement("button"); b.textContent = k; b.onclick = () => show(k); tabs.appendChild(b); }); show("Browsers");
})();

/* ---------- illustrative demo player ---------- */
(function player() {
  const wave = $("#wave"), heard = $("#heard"), steps = $("#steps"), stage = $("#stage"), dot = $("#dot"), stT = $("#stTitle"), stS = $("#stSub"), scn = $("#scenes");
  for (let i = 0; i < 44; i++) wave.appendChild(document.createElement("i")); const bars = $$("i", wave);
  const sleep = ms => new Promise(r => setTimeout(r, ms)); let token = 0, paused = false, cur = 0, loop = true;
  const status = (c, t, s) => { dot.className = "dot " + c; stT.textContent = t; stS.textContent = s; };
  let talking = false; setInterval(() => bars.forEach((b, i) => { b.style.height = talking ? 6 + Math.abs(Math.sin(Date.now() / 140 + i * .7)) * (10 + Math.random() * 28) + "px" : "4px"; }), 90);
  const tabsHTML = (tabs, on, hl) => `<div class="tabsbar">${tabs.map((t, i) => `<div class="t ${i === on ? "on" : ""} ${i === hl ? "hl" : ""}">${t}</div>`).join("")}</div><div class="page"><div class="big">${tabs[on]}</div><div class="ln" style="width:80%"></div><div class="ln" style="width:62%"></div><div class="ln" style="width:70%"></div></div>`;
  const SC = [
    { name: "Switch a tab", say: "go to the third tab",
      stage: () => { stage.innerHTML = `<div class="mock" id="m">${tabsHTML(["Inbox", "Docs", "YouTube", "Maps"], 0)}</div>`; },
      steps: [["Heard", "speech → text in 0.3 s, on this Mac"], ["Matched", "Browser connection: tab 3, “YouTube”"], ["Gate", "allow · switching tabs is safe", "ok"], ["Done", "✓ tab 3 is in front"]],
      at: { 2: () => { $("#m").innerHTML = tabsHTML(["Inbox", "Docs", "YouTube", "Maps"], 0, 2); }, 3: () => { $("#m").innerHTML = tabsHTML(["Inbox", "Docs", "YouTube", "Maps"], 2); } } },
    { name: "Open a site", say: "go to wikipedia",
      stage: () => { stage.innerHTML = `<div class="mock" id="m">${tabsHTML(["Inbox", "Docs", "YouTube"], 0)}</div>`; },
      steps: [["Heard", "speech → text in 0.3 s"], ["Matched", "No open tab matches. Wikipedia is a known site."], ["Gate", "allow · a plain https address", "ok"], ["Done", "✓ opened in a new tab"]],
      at: { 3: () => { $("#m").innerHTML = tabsHTML(["Inbox", "Docs", "YouTube", "Wikipedia"], 3); } } },
    { name: "Safety gate", say: "move this to the trash",
      stage: () => { stage.innerHTML = `<div class="mock"><div class="finder" id="f"><div class="fold"><div>📁</div>reports</div><div class="fold" id="sel"><div>📄</div>draft.txt</div><div class="fold"><div>📁</div>photos</div></div></div><div class="dialog" id="dlg"><p><b>Voice Operator wants to:</b><br>move the selection to the Trash</p><div class="row"><span class="b">Cancel</span><span class="b def" id="allow">Allow</span></div></div>`; },
      steps: [["Heard", "speech → text"], ["Matched", "Finder connection: move selection to Trash"], ["Gate", "asks first · this can’t be undone by voice", "ask"], ["You", "a mouse click on Allow (never a spoken “yes”)"], ["Done", "✓ moved 1 item to the Trash"]],
      at: { 2: async () => { $("#dlg").classList.add("show"); }, 3: async () => { $("#allow").classList.add("press"); await sleep(450); $("#dlg").classList.remove("show"); }, 4: () => { const s = $("#sel"); s.style.transition = ".5s"; s.style.opacity = 0; s.style.transform = "scale(.6)"; } } },
    { name: "Read calendar", say: "what's my next meeting",
      stage: () => { stage.innerHTML = `<div class="card2" id="c"><div class="k">Next event · example data</div><div class="v">…</div><small></small></div>`; },
      steps: [["Heard", "speech → text"], ["Matched", "Calendar connection: next event"], ["Gate", "allow · read-only", "ok"], ["Done", "✓ shown here only, never written to the log"]],
      at: { 3: () => { $("#c .v").textContent = "Design review · 3:30 PM Thursday"; $("#c small").textContent = "Private result: on screen only"; } } },
    { name: "Hands-free", hf: true, say: "",
      stage: () => { stage.innerHTML = `<div class="queue" id="q"></div>`; } }
  ];
  async function typeText(str, my) { heard.innerHTML = '<span class="caret"></span>'; for (let i = 1; i <= str.length; i++) { if (my !== token) return false; heard.innerHTML = "“" + str.slice(0, i) + "”<span class='caret'></span>"; await sleep(48); } heard.innerHTML = "“" + str + "”"; return true; }
  async function waitUnpaused() { while (paused) await sleep(200); }
  function reset() { heard.innerHTML = "&nbsp;"; steps.innerHTML = ""; talking = false; status("", "Ready", "Hold ⌃⌥Space and speak"); dot.className = "dot"; }
  async function play(i) {
    const my = ++token; cur = i; reset(); $$("button", scn).forEach((b, k) => b.classList.toggle("on", k === i)); const s = SC[i]; s.stage(); await sleep(600);
    if (s.hf) {
      status("purple", "Hands-free · listening", "Just keep talking, one command at a time");
      const cmds = [["new finder window", "✓ new Finder window"], ["make a folder called reports", "✓ created folder"], ["stop listening", "✓ hands-free ended"]], q = $("#q");
      for (const [c, r] of cmds) { talking = true; if (!await typeText(c, my)) return; talking = false; const d = document.createElement("div"); d.className = "q"; d.innerHTML = `<span>${c}</span><em>…</em>`; q.appendChild(d); await sleep(650); if (my !== token) return; $("em", d).textContent = r; await sleep(900); await waitUnpaused(); }
      status("", "Ready", "Hands-free ended"); await sleep(2200);
    } else {
      status("blue", "Listening…", "Release the key when you’re done"); talking = true; if (!await typeText(s.say, my)) return; talking = false;
      status("blue", "Working…", ""); const li = []; 
      for (let k = 0; k < s.steps.length; k++) {
        if (my !== token) return; await waitUnpaused(); const [a, b, g] = s.steps[k]; const el = document.createElement("li"); el.innerHTML = `<b>${a}</b><span class="${g ? "g-" + g : ""}">${b}</span>`; steps.appendChild(el); li.push(el); requestAnimationFrame(() => el.classList.add("on"));
        if (s.at && s.at[k]) await s.at[k](); await sleep(850);
      }
      status("", "Ready", "Done"); await sleep(2400);
    }
    await waitUnpaused(); if (my === token && loop) play((i + 1) % SC.length);
  }
  SC.forEach((s, i) => { const b = document.createElement("button"); b.textContent = s.name; b.onclick = () => { loop = true; play(i); }; scn.appendChild(b); });
  const pp = document.createElement("button"); pp.className = "pp"; pp.textContent = "⏸ Pause"; pp.onclick = () => { paused = !paused; pp.textContent = paused ? "▶ Play" : "⏸ Pause"; }; scn.appendChild(pp);
  let started = false; new IntersectionObserver(es => { if (es[0].isIntersecting && !started) { started = true; play(0); } }, { threshold: .25 }).observe($("#player"));
})();
