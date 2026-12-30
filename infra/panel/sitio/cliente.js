// Canal del cliente de un equipo: lo que escribe el cliente simulado (validador/cliente.py) y las respuestas del
// equipo. El enlace trae el equipo y su firma en el fragmento (cliente.html#<equipo>.<firma>), que no viaja en los
// pedidos ni queda en los registros; la API la recibe en Authorization. Sin bibliotecas.
"use strict";

const $ = (id) => document.getElementById(id);
const [equipo, firma] = (() => {
  const f = decodeURIComponent(location.hash.slice(1));
  const i = f.lastIndexOf(".");
  return i > 0 ? [f.slice(0, i), f.slice(i + 1)] : ["", ""];
})();
const vistos = new Set();
let primera = true, sinLeer = 0, avisos = false, audio = null;

function el(etiqueta, props = {}, ...hijos) {
  const e = document.createElement(etiqueta);
  for (const [k, v] of Object.entries(props)) {
    if (k === "class") e.className = v;
    else if (v !== undefined && v !== null && v !== false) e.setAttribute(k, v);
  }
  for (const h of hijos) if (h !== null && h !== undefined) e.append(h);
  return e;
}
const hora = (ts) => new Date(ts * 1000).toLocaleTimeString("es", { hour: "2-digit", minute: "2-digit" });
function avisar(texto, error = false) {
  $("aviso").textContent = texto;
  $("aviso").className = error ? "aviso error-msj" : "aviso";
  $("aviso").hidden = !texto;
}

async function api(metodo, cuerpo) {
  const r = await fetch(`api/canal/${encodeURIComponent(equipo)}`, {
    method: metodo, cache: "no-store",
    headers: { Authorization: `Equipo ${firma}`, ...(cuerpo ? { "Content-Type": "application/json" } : {}) },
    body: cuerpo ? JSON.stringify(cuerpo) : undefined,
  });
  const json = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(json.error || `Error del canal (${r.status})`);
  return json;
}

function burbuja(m) {
  const del_cliente = m.de === "cliente";
  const quien = del_cliente ? "Cliente" : m.autor ? `${m.autor} (equipo)` : "Equipo";
  // Captura de lo que ve el jugador (capturas/ del sitio): solo nombres de archivo simples, nunca una URL.
  const captura = /^[a-z0-9-]+\.png$/.test(m.captura || "")
    ? el("a", { class: "captura", href: `capturas/${m.captura}`, target: "_blank", rel: "noopener" },
      el("img", { src: `capturas/${m.captura}`, alt: "Captura de lo que ve el jugador", loading: "lazy" }))
    : null;
  // Enlace a lo que el cliente ve en el navegador (el mapa web o Grafana): solo HTTPS y solo a un nombre de este equipo.
  let enlace = null;
  try {
    const u = new URL(m.enlace || "");
    if (u.protocol === "https:" && ["mapa", "grafana"].some((s) => u.hostname.startsWith(`${s}.${equipo}.`)))
      enlace = el("a", { class: "enlace", href: u.href, target: "_blank", rel: "noopener noreferrer" }, `Abrir ${u.hostname} ↗`);
  } catch (_) { /* sin enlace */ }
  return el("article", { class: `msj ${del_cliente ? "cliente" : "equipo"}${!primera && !vistos.has(m.id) ? " nuevo" : ""}` },
    el("div", { class: "quien" }, el("b", {}, quien), el("span", {}, hora(m.ts))), el("p", {}, m.texto), captura, enlace);
}

// Avisos: un sonido corto (Web Audio, sin archivos) y, con la pestaña oculta, una notificación del navegador. El sonido
// necesita un clic en la página (política de los navegadores), por eso se activa con el botón.
function sonar() {
  try {
    audio = audio || new AudioContext();
    for (const [i, f] of [[0, 880], [0.18, 1175]]) {
      const o = audio.createOscillator(), g = audio.createGain();
      o.frequency.value = f; o.connect(g); g.connect(audio.destination);
      const t = audio.currentTime + i;
      g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(0.2, t + 0.02); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.16);
      o.start(t); o.stop(t + 0.17);
    }
  } catch (_) { /* sin audio */ }
}
function avisar_nuevo(m) {
  if (!avisos) return;
  sonar();
  if (document.hidden && "Notification" in window && Notification.permission === "granted") {
    try { new Notification(`Mensaje nuevo del cliente · ${equipo}`, { body: m.texto.slice(0, 160), tag: `canal-${equipo}` }); } catch (_) { /* sin notificaciones */ }
  }
}
async function activarAvisos() {
  avisos = !avisos;
  if (avisos) {
    sonar();
    if ("Notification" in window && Notification.permission === "default") { try { await Notification.requestPermission(); } catch (_) { /* nada */ } }
  }
  $("avisos").textContent = avisos ? "🔔 Avisos activados" : "🔕 Activar avisos";
  $("avisos").className = avisos ? "principal" : "";
  try { localStorage.setItem("canal-avisos", avisos ? "1" : ""); } catch (_) { /* sin almacenamiento */ }
}

function dibujar(mensajes) {
  const caja = $("mensajes");
  const abajo = window.innerHeight + window.scrollY >= document.body.scrollHeight - 80;
  const deCliente = mensajes.filter((m) => !vistos.has(m.id) && m.de === "cliente");
  const nuevos = deCliente.length;
  if (!primera && nuevos) avisar_nuevo(deCliente[deCliente.length - 1]);
  caja.replaceChildren(...(mensajes.length ? mensajes.map(burbuja)
    : [el("p", { class: "vacio" }, "Todavía no hay mensajes. Cuando los jugadores tengan algún problema, el cliente escribirá aquí.")]));
  if (!primera && nuevos && document.hidden) sinLeer += nuevos;
  document.title = `${sinLeer ? `(${sinLeer}) ` : ""}Canal del cliente · ${equipo}`;
  for (const m of mensajes) vistos.add(m.id);
  if (abajo || primera) window.scrollTo({ top: document.body.scrollHeight });
  primera = false;
}

// El equipo responde solo cuando el cliente pide una explicación (la API decide: puede_responder). Mientras tanto el
// formulario queda a la vista, deshabilitado y con el motivo, y lo escrito no se pierde.
let puedeResponder = false;
function habilitarRespuesta(si) {
  puedeResponder = si;
  for (const id of ["texto", "autor", "enviar"]) $(id).disabled = !si;
  $("espera").hidden = si;
}

async function actualizar() {
  try {
    const c = await api("GET");
    dibujar(c.mensajes);
    habilitarRespuesta(c.puede_responder === true);
    $("actualizado").textContent = new Date().toLocaleTimeString("es");
    $("punto").className = "punto vivo";
    if ($("aviso").className === "aviso error-msj" && !$("aviso").dataset.fijo) avisar("");
  } catch (err) {
    $("punto").className = "punto";
    avisar(err.message, true);
  }
}

async function enviar(ev) {
  ev.preventDefault();
  const texto = $("texto").value.trim();
  if (!texto || !puedeResponder) return;
  $("enviar").disabled = true;
  try {
    await api("POST", { texto, autor: $("autor").value.trim() || undefined });
    $("texto").value = "";
    $("contador").textContent = "0 / 2000";
    try { localStorage.setItem("canal-autor", $("autor").value.trim()); } catch (_) { /* sin almacenamiento */ }
    await actualizar();
  } catch (err) {
    avisar(`No se pudo enviar: ${err.message}`, true);
  } finally {
    $("enviar").disabled = !puedeResponder;
  }
}

(() => {
  if (!equipo || !firma) {
    $("aviso").dataset.fijo = "1";
    return avisar("Este enlace no es válido. Pidan a la organización el enlace correcto.", true);
  }
  $("titulo").textContent = `Canal del cliente · ${equipo}`;
  try { $("autor").value = localStorage.getItem("canal-autor") || ""; } catch (_) { /* sin almacenamiento */ }
  $("texto").addEventListener("input", () => { $("contador").textContent = `${$("texto").value.length} / 2000`; });
  $("responder").addEventListener("submit", enviar);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) { sinLeer = 0; document.title = `Canal del cliente · ${equipo}`; } });
  $("responder").hidden = false;
  $("avisos").onclick = activarAvisos;
  try { if (localStorage.getItem("canal-avisos")) { avisos = true; $("avisos").textContent = "🔔 Avisos activados"; $("avisos").className = "principal"; } } catch (_) { /* nada */ }
  actualizar();
  setInterval(actualizar, 10000);
})();
