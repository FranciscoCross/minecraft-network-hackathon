// Panel de la organización: login con Cognito (código + PKCE, MFA lo pide Cognito), grilla de fallas por equipo con
// romper y reparar (trabajos de CodeBuild), el validador y los registros de cada trabajo. Sin bibliotecas.
"use strict";

const NOMBRE_ESTADO = { regresion: "regresión" };
let config, sesion, datos, temporizador;

const $ = (id) => document.getElementById(id);
const hora = (ts) => {
  if (!ts) return "—";
  const fecha = typeof ts === "number" ? new Date(ts * 1000) : new Date(ts);
  return fecha.toLocaleTimeString("es", { hour: "2-digit", minute: "2-digit", second: "2-digit" });
};
function el(etiqueta, props = {}, ...hijos) {
  const e = document.createElement(etiqueta);
  for (const [k, v] of Object.entries(props)) {
    if (k === "class") e.className = v;
    else if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
    else if (v !== undefined && v !== null && v !== false) e.setAttribute(k, v === true ? "" : v);
  }
  for (const h of hijos) if (h !== null && h !== undefined) e.append(h);
  return e;
}
function avisar(texto, error = false) {
  const a = $("aviso");
  a.textContent = texto;
  a.className = error ? "aviso error-msj" : "aviso";
  a.hidden = !texto;
}

// ---- Íconos (SVG en línea, trazos al estilo Lucide) y color e ícono de cada falla
const ICONOS = {
  code: '<path d="m16 18 6-6-6-6M8 6l-6 6 6 6"/>',
  usuario: '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/>',
  usuarios: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0 1 13 0M16 4.6a3.5 3.5 0 0 1 0 6.8M18.5 20a6.5 6.5 0 0 0-2.8-5.3"/>',
  rayo: '<path d="M13 2 4 14h7l-1 8 9-12h-7z"/>',
  llave: '<path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94z"/>',
  candado: '<rect x="4" y="11" width="16" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  red: '<rect x="9" y="2" width="6" height="5" rx="1"/><rect x="2" y="17" width="6" height="5" rx="1"/><rect x="16" y="17" width="6" height="5" rx="1"/><path d="M12 7v5M5 17v-3h14v3"/>',
  escudo: '<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/>',
  escudoOk: '<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><path d="m9 12 2 2 4-4"/>',
  sube: '<path d="m3 17 6-6 4 4 8-8"/><path d="M14 7h7v7"/>',
  bicho: '<rect x="8" y="6" width="8" height="14" rx="4"/><path d="M12 20v-8M8 13H4M20 13h-4M9 6 7 3M15 6l2-3M4 19l4-2M20 19l-4-2"/>',
  base: '<ellipse cx="12" cy="5" rx="8" ry="3"/><path d="M4 5v14c0 1.7 3.6 3 8 3s8-1.3 8-3V5M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3"/>',
  indicador: '<path d="m12 14 4-4"/><path d="M3.3 19a10 10 0 1 1 17.4 0"/>',
  temporizador: '<circle cx="12" cy="14" r="8"/><path d="M12 10v4l2 2M10 2h4"/>',
  reloj: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  ayuda: '<circle cx="12" cy="12" r="9"/><path d="M9.5 9a2.5 2.5 0 0 1 5 0c0 1.7-2.5 2-2.5 4M12 17h.01"/>',
  abajo: '<path d="m6 9 6 6 6-6"/>', derecha: '<path d="m9 6 6 6-6 6"/>',
  servidor: '<rect x="3" y="3" width="18" height="7" rx="2"/><rect x="3" y="14" width="18" height="7" rx="2"/><path d="M7 6.5h.01M7 17.5h.01"/>',
  actividad: '<path d="M22 12h-4l-3 9L9 3l-3 9H2"/>',
  lista: '<path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"/>',
  bajar: '<path d="M12 3v12m-5-5 5 5 5-5M4 21h16"/>', mas: '<path d="M12 5v14M5 12h14"/>',
  encender: '<path d="M12 2v10"/><path d="M18.4 6.6a9 9 0 1 1-12.8 0"/>', borrar: '<path d="M3 6h18M8 6V4h8v2M6 6l1 15h10l1-15"/>',
  salir: '<path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4M16 17l5-5-5-5M21 12H9"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8h.01"/>', ok: '<circle cx="12" cy="12" r="9"/><path d="m8.5 12 2.5 2.5 4.5-5"/>',
  clave: '<circle cx="7.5" cy="15.5" r="4.5"/><path d="m10.7 12.3 9.3-9.3M17 6l3 3M14 9l2 2"/>',
  cohete: '<path d="M5 15c-1.5 1.3-2 5-2 5s3.7-.5 5-2c.7-.8.7-2.1-.1-2.9a2.2 2.2 0 0 0-2.9-.1z"/><path d="m12 15-3-3a22 22 0 0 1 10-9c0 2.5-.6 6.6-9 12z"/>',
  registro: '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><path d="M14 2v6h6M8 13h8M8 17h5"/>',
  chat: '<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/><path d="M8 9h8M8 13h5"/>',
};
function icono(nombre) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("class", "ic");
  svg.setAttribute("aria-hidden", "true");
  svg.innerHTML = ICONOS[nombre] || ""; // trazos fijos de este archivo, nunca datos
  return svg;
}
// Color e ícono de cada falla (insignia, acento de la tarjeta e ícono de al lado).
const ESTILO_FALLA = {
  "dns-srv": ["#ef4444", "candado"], "sg-nlb": ["#3b82f6", "red"], "nacl-udp": ["#06b6d4", "escudoOk"],
  "http-mapa": ["#f59e0b", "indicador"], "ruta-nat": ["#f97316", "red"], "dns-play": ["#14b8a6", "candado"], "sg-db": ["#a855f7", "escudo"],
  "host-grafana": ["#84cc16", "indicador"],
};
// Orden de la grilla: primero las fallas ya revisadas y validadas, en este orden; después el resto, alfabético (el
// orden del catálogo).
const FALLAS_PRIMERO = ["http-mapa", "dns-srv", "sg-nlb", "nacl-udp", "ruta-nat", "dns-play"];
const ordenarFallas = (catalogo) => {
  const lugar = (id) => (FALLAS_PRIMERO.includes(id) ? FALLAS_PRIMERO.indexOf(id) : FALLAS_PRIMERO.length);
  return [...catalogo].sort((a, b) => lugar(a.id) - lugar(b.id) || a.id.localeCompare(b.id));
};

// ---- Login: código de autorización con PKCE (https://docs.aws.amazon.com/cognito/latest/developerguide/authorization-endpoint.html)
const b64url = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const aleatorio = (n) => b64url(crypto.getRandomValues(new Uint8Array(n)));

async function ingresar() {
  const verificador = aleatorio(48);
  const estado = aleatorio(16);
  sessionStorage.setItem("pkce", JSON.stringify({ verificador, estado }));
  const desafio = b64url(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verificador)));
  const q = new URLSearchParams({
    response_type: "code", client_id: config.cliente, redirect_uri: config.redireccion, scope: "openid email",
    code_challenge_method: "S256", code_challenge: desafio, state: estado,
  });
  location.assign(`https://${config.dominio}/oauth2/authorize?${q}`);
}

async function pedirTokens(cuerpo) {
  const r = await fetch(`https://${config.dominio}/oauth2/token`, {
    method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" }, body: new URLSearchParams(cuerpo),
  });
  if (!r.ok) throw new Error(`Cognito respondió ${r.status}`);
  const t = await r.json();
  const anterior = JSON.parse(sessionStorage.getItem("sesion") || "{}");
  const nueva = { id: t.id_token, renovar: t.refresh_token || anterior.renovar, vence: Date.now() + (t.expires_in - 60) * 1000 };
  sessionStorage.setItem("sesion", JSON.stringify(nueva));
  return nueva;
}

async function obtenerSesion() {
  const q = new URLSearchParams(location.search);
  if (q.get("code")) {
    const pkce = JSON.parse(sessionStorage.getItem("pkce") || "{}");
    history.replaceState(null, "", location.pathname);
    if (q.get("state") !== pkce.estado) throw new Error("La respuesta del login no coincide (state): volver a entrar");
    sessionStorage.removeItem("pkce");
    return pedirTokens({ grant_type: "authorization_code", client_id: config.cliente, code: q.get("code"),
      redirect_uri: config.redireccion, code_verifier: pkce.verificador });
  }
  if (q.get("error")) throw new Error(`Login: ${q.get("error_description") || q.get("error")}`);
  const s = JSON.parse(sessionStorage.getItem("sesion") || "null");
  if (s && Date.now() < s.vence) return s;
  if (s && s.renovar) {
    try { return await pedirTokens({ grant_type: "refresh_token", client_id: config.cliente, refresh_token: s.renovar }); } catch (_) { /* vuelve a entrar */ }
  }
  return null;
}

function salir() {
  sessionStorage.clear();
  location.assign(`https://${config.dominio}/logout?${new URLSearchParams({ client_id: config.cliente, logout_uri: config.redireccion })}`);
}

function correo(token) {
  try { return JSON.parse(atob(token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"))).email; } catch (_) { return ""; }
}

// ---- API
async function api(metodo, ruta, cuerpo) {
  if (Date.now() >= sesion.vence) {
    sesion = await obtenerSesion();
    if (!sesion) return ingresar();
  }
  const r = await fetch(`api/${ruta}`, {
    method: metodo, cache: "no-store",
    headers: { Authorization: sesion.id, ...(cuerpo ? { "Content-Type": "application/json" } : {}) },
    body: cuerpo ? JSON.stringify(cuerpo) : undefined,
  });
  if (r.status === 401) { sessionStorage.removeItem("sesion"); return ingresar(); }
  const json = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(json.error || `La API respondió ${r.status}`);
  return json;
}

// ---- Dibujo
const idValidador = (falla) => falla; // el panel y el validador usan los mismos ids

function ocupados() {
  return new Set(datos.trabajos.filter((t) => t.estado === "IN_PROGRESS").map((t) => t.equipo));
}

function celda(falla, equipo, enCurso) {
  const valor = (datos.registros[equipo] || {})[falla.clave];
  const est = ((datos.estado.equipos || {})[equipo] || {}).fallas || {};
  const v = valor !== undefined ? est[idValidador(falla.id)] : null;
  const estado = valor === undefined ? "sana" : v ? v.estado : "oculta";
  const div = el("div", { class: "g-celda" });
  const linea = el("div", { class: "estado-eq" }, icono("usuario"),
    valor === undefined ? el("span", { class: "sana" }, "sana") : el("span", { class: `chip ${estado}` }, NOMBRE_ESTADO[estado] || estado));
  if (valor !== undefined) linea.append(el("span", { class: "valor", title: "valor sembrado" }, String(valor)));
  if (v && v.puntos) linea.append(el("span", { class: "usuario" }, `${v.puntos} pts`));
  div.append(linea);
  if (v && v.detalle) div.append(el("span", { class: "detalle", title: v.detalle }, v.detalle));
  if (enCurso) div.append(el("span", { class: "ocupado" }, "trabajo en curso…"));
  else if (valor === undefined) div.append(el("button", { onclick: () => pedir("romper", falla, [equipo]) }, icono("rayo"), "Romper"));
  else div.append(el("button", { onclick: () => pedir("reparar", falla, [equipo]) }, icono("llave"), "Reparar"));
  return div;
}

const abiertas = new Set(); // fallas con "Impacto y solución" abierto: siguen abiertas cuando el panel se actualiza

function dibujarGrilla() {
  const enCurso = ocupados();
  // "Todos" solo con más de un equipo: con uno, repite el botón de la celda.
  const varios = datos.equipos.length > 1;
  const columnas = `minmax(400px, 1.5fr) minmax(220px, 1fr) ${datos.equipos.map(() => "minmax(170px, 210px)").join(" ")}${varios ? " minmax(230px, 270px)" : ""}`;
  const grilla = $("grilla");
  grilla.style.setProperty("--columnas", columnas);
  const cab = el("div", { class: "g-cab" }, el("div", {}, "Falla"), el("div", {}));
  for (const eq of datos.equipos) {
    // El error es del último ciclo del validador: con el validador apagado puede ser viejo (un equipo ya recreado).
    const err = datos.validador.activo ? ((datos.estado.equipos || {})[eq] || {}).error : null;
    cab.append(el("div", { class: "cab-eq" },
      el("span", { class: "fila" }, eq, el("span", { title: "Columna del equipo: el estado de cada falla según el validador" }, icono("ayuda"))),
      err ? el("span", { class: "nota-eq", title: err }, "Validador sin acceso") : null,
      pasoSecuencia(eq),
      botonesPenalidad(eq),
      chipCanal(eq),
      el("button", { class: "pastilla peligro", disabled: enCurso.has(eq), title: "Apply completo: deja el equipo sano y deshace también lo que tocó el equipo",
        onclick: () => pedir("reparar", { id: "todo", descripcion: "Todas las fallas (apply completo)" }, [eq]) }, "Reparar todo")));
  }
  if (varios) cab.append(el("div", {}, "Todos"));
  const filas = [cab];
  for (const falla of ordenarFallas(datos.catalogo)) {
    const [color, ic] = ESTILO_FALLA[falla.id] || ["#3b82f6", "info"];
    const abierta = abiertas.has(falla.id);
    const [nombre, subt] = (() => { const m = /^(.*?)\s*\((.+)\)\s*$/.exec(falla.descripcion); return m ? [m[1], `(${m[2]})`] : [falla.descripcion, ""]; })();
    const alternar = el("button", { class: "enlace", "aria-expanded": abierta ? "true" : "false", onclick: () => {
      if (abiertas.has(falla.id)) abiertas.delete(falla.id); else abiertas.add(falla.id);
      dibujarGrilla();
    } }, icono(abierta ? "abajo" : "derecha"), "Impacto y solución");
    const fila = el("article", { class: `g-fila${abierta ? " abierta" : ""}` },
      el("div", { class: "g-falla" }, el("span", { class: "insignia" }, falla.id.toUpperCase()), icono(ic),
        el("div", {}, el("div", { class: "nombre" }, nombre), subt ? el("div", { class: "subt" }, subt) : null, falla.sintoma ? alternar : null)),
      el("div", { class: "g-impacto" }, abierta ? impacto(falla) : null));
    fila.style.setProperty("--c", color);
    for (const eq of datos.equipos) fila.append(celda(falla, eq, enCurso.has(eq)));
    if (varios) {
      const sembradas = datos.equipos.filter((eq) => (datos.registros[eq] || {})[falla.clave] !== undefined).length;
      fila.append(el("div", { class: "g-todos" },
        el("button", { class: "principal", disabled: sembradas === datos.equipos.length, onclick: () => pedir("romper", falla, ["todos"]) }, icono("usuarios"), "Romper en todos"),
        el("button", { disabled: sembradas === 0, onclick: () => pedir("reparar", falla, ["todos"]) }, icono("llave"), "Reparar en todos")));
    }
    filas.push(fila);
  }
  grilla.replaceChildren(...filas);
}

// Penalización: US$ 50 más de pérdida en el panel de costo (por ejemplo, si se lo encuentra usando IA).
function botonesPenalidad(eq) {
  const usd = ((datos.tablero_penalidades || {})[eq]) || 0;
  const pedir = async (quitar) => {
    if (!quitar && !(await confirmar(`Penalizar a ${eq}`, "Suma US$ 50 a su pérdida en el panel de costo (por ejemplo, si se lo encuentra usando IA).", false))) return;
    try { await api("POST", `equipos/${encodeURIComponent(eq)}/penalidad`, quitar ? { quitar: true } : {}); await actualizar(); avisar(quitar ? `Se descontaron US$ 50 a ${eq}.` : `${eq}: +US$ 50 de pérdida.`); }
    catch (err) { avisar(err.message, true); }
  };
  return el("span", { class: "fila" },
    el("button", { class: "pastilla peligro", title: "Suma US$ 50 a su pérdida en el panel de costo", onclick: () => pedir(false) }, "+US$ 50"),
    usd ? el("button", { class: "pastilla", title: `Penalizado con US$ ${usd}: descontar US$ 50 (si fue un error)`, onclick: () => pedir(true) }, `−US$ 50 (${usd})`) : null);
}

// Avance del equipo en la secuencia del juego: cuántas resolvió y cuál tiene en juego (el orden completo, al pasar el mouse).
function pasoSecuencia(eq) {
  const s = datos.secuencia || {};
  const p = (s.equipos || {})[eq];
  if (!p || (!s.activa && !p.resueltas)) return null;
  const texto = p.actual ? `${p.resueltas}/${p.total} · ${p.actual}` : `${p.total}/${p.total} · terminó`;
  // Trabada: los trabajos de la secuencia para esa falla fallaron tres veces. Sembrarla a mano la destraba.
  if (p.trabada) return el("span", { class: "nota-eq", title: `Orden: ${p.orden.join(" → ")}` }, `${texto} · trabada: romperla a mano`);
  return el("span", { class: "paso-eq", title: `Orden: ${p.orden.join(" → ")}` }, texto);
}

// Quejas abiertas del cliente y si el equipo respondió el último mensaje (abre el canal).
function chipCanal(eq) {
  const c = (datos.canales || {})[eq];
  if (!c) return null;
  const n = c.abiertos.length;
  const sinResponder = c.pedido_pendiente === true; // el cliente pidió una explicación y el equipo no la dio
  const titulo = [n ? `Abiertas: ${c.abiertos.join("; ")}` : "Sin quejas abiertas", `${c.del_cliente} mensajes del cliente, ${c.del_equipo} respuestas`,
    sinResponder ? "El equipo no respondió el último mensaje" : ""].filter(Boolean).join("\n");
  return el("button", { class: `canal-chip${n ? " con-quejas" : ""}${sinResponder ? " sin-responder" : ""}`, title: titulo, onclick: () => verCanal(eq) },
    icono("chat"), n ? `${n} ${n === 1 ? "queja" : "quejas"}` : "cliente", sinResponder ? " · sin responder" : "");
}

function dibujarTrabajos() {
  const filas = [el("tr", {}, ...["Inicio", "Acción", "Falla", "Equipo", "Valor", "Pedido por", "Estado", ""].map((t) => el("th", {}, t)))];
  for (const t of datos.trabajos) {
    filas.push(el("tr", {},
      el("td", {}, hora(t.inicio)), el("td", {}, t.accion || ""), el("td", {}, (t.falla || "—").toUpperCase()), el("td", {}, t.equipo || ""),
      el("td", {}, t.valor || ""), el("td", {}, t.solicitante || ""),
      el("td", {}, el("span", { class: `chip ${t.estado}` }, t.estado === "IN_PROGRESS" ? `en curso (${(t.fase || "").toLowerCase()})` : t.estado.toLowerCase())),
      el("td", {}, el("button", { class: "chico", onclick: () => verRegistro(t.id) }, icono("registro"), "Registro"))));
  }
  if (filas.length === 1) filas.push(el("tr", {}, el("td", { colspan: 8, class: "usuario" }, "Todavía no hay trabajos.")));
  $("trabajos").replaceChildren(...filas);
}

function haceCuanto(ts) {
  if (!ts) return "sin chequeos todavía";
  const min = Math.floor((Date.now() / 1000 - ts) / 60);
  return min < 1 ? "hace menos de 1 min" : min < 60 ? `hace ${min} min` : `a las ${hora(ts)}`;
}

function dibujarValidador() {
  const v = datos.validador;
  $("validador-estado").textContent = v.activo ? "Prendido" : "Apagado";
  $("validador-estado").className = `chip ${v.activo ? "resuelta" : "oculta"}`;
  $("validador-ultimo").textContent = `Último chequeo: ${hora(v.ultimo)} · un arreglo cuenta en el primer chequeo que lo ve sano`;
  $("validador-texto").textContent = v.activo ? "Apagar" : "Prender";
  $("reiniciar").disabled = reiniciando;
  // Levantar: los equipos activos que todavía no tienen clúster ni un trabajo en curso.
  const pendientes = datos.lista.filter((e) => e.activo && !e.cluster && !e.en_curso);
  $("levantar").disabled = !pendientes.length;
  $("levantar-texto").textContent = pendientes.length ? `Levantar los entornos (${pendientes.length})` : "Entornos levantados";
  const s = datos.secuencia || {};
  $("secuencia-estado").textContent = !s.activa ? "Juego detenido"
    : s.preparando ? "Preparando: sembrando la primera falla de cada equipo" : `Juego en curso desde las ${hora(s.inicio)}`;
  $("secuencia-estado").className = `chip ${s.activa ? "resuelta" : "oculta"}`;
  $("secuencia-texto").textContent = s.activa ? "Detener el juego" : "Comenzar el juego";
  $("secuencia-boton").disabled = reiniciando && !s.activa;
  $("act-texto").textContent = haceCuanto(v.ultimo);
  // Punto verde: el validador está prendido y su último ciclo fue hace menos de 3 minutos.
  $("act-punto").className = `punto${v.activo && v.ultimo && Date.now() / 1000 - v.ultimo < 180 ? " vivo" : ""}`;
}

async function actualizar() {
  try {
    datos = await api("GET", "estado");
    if (!datos) return;
    dibujarEquipos();
    dibujarValidador();
    dibujarGrilla();
    dibujarTrabajos();
    if ($("aviso").className === "aviso") avisar("");
  } catch (err) {
    avisar(`No se pudo leer el estado: ${err.message}`, true);
  }
}

// ---- Acciones
function confirmar(titulo, texto, conValor, placeholder, etiqueta = "Valor (opcional)") {
  return new Promise((ok) => {
    $("confirmar-titulo").textContent = titulo;
    $("confirmar-texto").textContent = texto;
    $("confirmar-valor").hidden = !conValor;
    $("valor-etiqueta").textContent = etiqueta;
    $("valor").value = "";
    $("valor").placeholder = placeholder || "";
    const d = $("confirmar");
    d.onclose = () => ok(d.returnValue === "ok" ? { valor: $("valor").value.trim() } : null);
    d.showModal();
  });
}

async function pedir(accion, falla, equipos) {
  const quienes = equipos[0] === "todos" ? `todos los equipos (${datos.equipos.join(", ")})` : equipos.join(", ");
  const variantes = falla.variantes && falla.variantes.length ? `variante de cada equipo: ${falla.variantes.join(", ")}` : `por defecto: ${falla.valor}`;
  const extra = accion === "romper" && falla.sintoma ? `\n\nQué se tiene que ver: ${sinMarcas(falla.sintoma)}` + (falla.nota ? `\n\n${sinMarcas(falla.nota)}` : "")
    : accion === "reparar" && falla.solucion ? `\n\nEl arreglo de los equipos: ${sinMarcas(falla.solucion)}` : "";
  const r = await confirmar(
    `${accion === "romper" ? "Romper" : "Reparar"} ${falla.id.toUpperCase()}`,
    `${falla.descripcion}. En: ${quienes}.` + (falla.id === "todo" ? " Es un apply completo: deshace también los arreglos manuales." : "") + extra,
    accion === "romper", `Vacío: ${variantes}`);
  if (!r) return;
  try {
    const res = await api("POST", "acciones", { accion, falla: falla.id, equipos, ...(r.valor ? { valor: r.valor } : {}) });
    const no = res.resultado.filter((x) => !x.iniciado);
    avisar(no.length ? `No se lanzó en: ${no.map((x) => `${x.equipo} (${x.motivo})`).join(", ")}` : `Trabajos lanzados: ${res.resultado.map((x) => x.equipo).join(", ")}`, no.length > 0);
    await actualizar();
  } catch (err) {
    avisar(err.message, true);
  }
}

async function verRegistro(id) {
  const d = $("registro");
  const pintar = async () => {
    try {
      const t = await api("GET", `trabajos/${encodeURIComponent(id)}`);
      $("registro-titulo").textContent = `${t.accion}${t.falla ? " " + t.falla.toUpperCase() : ""} en ${t.equipo}: ${t.estado.toLowerCase()}`;
      const pre = $("registro-texto");
      const abajo = pre.scrollTop + pre.clientHeight >= pre.scrollHeight - 20;
      pre.textContent = t.registro.join("\n") || "(todavía sin registro)";
      if (abajo) pre.scrollTop = pre.scrollHeight;
      return t.estado === "IN_PROGRESS";
    } catch (err) {
      $("registro-texto").textContent = err.message;
      return false;
    }
  };
  d.showModal();
  let seguir = await pintar();
  const intervalo = setInterval(async () => {
    if (!d.open || !seguir) return clearInterval(intervalo);
    seguir = await pintar();
  }, 4000);
}

async function alternarValidador() {
  try {
    await api("POST", "validador", { activo: !datos.validador.activo });
    await actualizar();
  } catch (err) { avisar(err.message, true); }
}

async function levantarEntornos() {
  const pendientes = datos.lista.filter((e) => e.activo && !e.cluster && !e.en_curso).map((e) => e.nombre);
  if (!pendientes.length) return;
  const r = await confirmar("Levantar los entornos", `Despliega ${pendientes.join(", ")} en paralelo: unos 25 minutos, y desde ahí ≈ US$ 1,1 por hora cada uno. Los que ya tienen clúster no se tocan.`, false);
  if (!r) return;
  try {
    const res = await api("POST", "acciones", { accion: "desplegar", equipos: pendientes });
    const no = res.resultado.filter((x) => !x.iniciado);
    avisar(no.length ? `No se lanzó en: ${no.map((x) => `${x.equipo} (${x.motivo})`).join(", ")}` : `Desplegando: ${pendientes.join(", ")}`, no.length > 0);
    await actualizar();
  } catch (err) { avisar(err.message, true); }
}

async function alternarSecuencia() {
  const activa = (datos.secuencia || {}).activa;
  const r = activa
    ? await confirmar("Detener el juego", "No se siembran más fallas. Las que están en juego siguen y el validador sigue prendido.", false)
    : await confirmar("Comenzar el juego", "Prende el validador y, en el próximo minuto, siembra la primera falla de cada equipo. Cada vez que un equipo resuelve una, se siembra la siguiente de su orden. Antes: Reiniciar todo y esperar a que terminen las reparaciones.", false);
  if (!r) return;
  try { await api("POST", "secuencia", { activa: !activa }); await actualizar(); } catch (err) { avisar(err.message, true); }
}

// Reiniciar todo: deja los equipos sanos y el panel en cero para comenzar el juego. Un ciclo del validador que arrancó
// antes de apagarlo puede volver a escribir el estado: pasado esperar_s, se pide de nuevo el borrado (sin reparar).
let reiniciando = false;
async function reiniciarEstado() {
  const r = await confirmar("Reiniciar todo", "Apaga el validador, repara todas las fallas de cada equipo (apply completo: deshace también lo que tocaron) y borra puntos, horas, penalizaciones, los canales del cliente y la secuencia del juego. Las reparaciones tardan unos minutos; cuando terminan, queda listo para comenzar el juego.", false);
  if (!r) return;
  try {
    const res = await api("POST", "estado/reiniciar");
    const ocupados = res.ocupados.length ? ` Sin reparar (tienen un trabajo en curso): ${res.ocupados.join(", ")}.` : "";
    avisar(`Reparando: ${res.reparando.join(", ") || "ningún equipo"}.${ocupados}`, res.ocupados.length > 0);
    if (res.esperar_s > 0) {
      reiniciando = true;
      setTimeout(async () => {
        try { await api("POST", "estado/reiniciar", { reparar: false }); avisar("Estado en cero. Comenzar el juego cuando terminen las reparaciones."); }
        catch (err) { avisar(err.message, true); }
        reiniciando = false;
        await actualizar();
      }, (res.esperar_s + 5) * 1000);
    }
    await actualizar();
  } catch (err) { avisar(err.message, true); }
}

// ---- Impacto de cada falla (de docs/03-fallas-hackaton.md, por construir.sh): qué se tiene que ver y cómo se arregla
const sinMarcas = (t) => String(t || "").replace(/`/g, "");
function conCodigo(texto) { // `código` como <code>, el resto como texto (sin HTML)
  const frag = document.createDocumentFragment();
  String(texto || "").split("`").forEach((parte, i) => frag.append(i % 2 ? el("code", {}, parte) : document.createTextNode(parte)));
  return frag;
}
function impacto(falla) {
  if (!falla.sintoma) return null;
  const items = [["Qué se tiene que ver", falla.sintoma], ["Qué cambia", falla.cambia], ["Cómo se arregla", falla.solucion],
    ["Qué mira el validador", falla.chequeo], ["Atajo (mitad de puntos)", falla.atajo && falla.atajo !== "—" ? falla.atajo : ""],
    ["Puntos", falla.puntos ? String(falla.puntos) : ""], ["Nota", falla.nota]].filter(([, v]) => v);
  return el("dl", {}, ...items.flatMap(([k, v]) => [el("dt", {}, k), el("dd", {}, k === "Puntos" ? el("span", { class: "chip" }, v) : conCodigo(v))]));
}

// ---- Equipos: alta, desplegar, verificar, credenciales, destruir (cada una es un trabajo, salvo el alta y la baja)
const ESTADO_CLUSTER = { ACTIVE: ["listo", "resuelta"], CREATING: ["creando el clúster", "verificando"], DELETING: ["borrando", "verificando"],
  UPDATING: ["actualizando", "verificando"], FAILED: ["clúster con error", "rota"] };

function dibujarEquipos() {
  const filas = [el("tr", {}, ...["#", "Equipo", "Estado", "Direcciones", "Acciones"].map((t) => el("th", {}, t)))];
  for (const e of datos.lista) {
    const [texto, clase] = !e.activo ? ["dado de baja", "oculta"] : e.cluster ? (ESTADO_CLUSTER[e.cluster] || [e.cluster.toLowerCase(), "verificando"]) : ["sin desplegar", "oculta"];
    const estado = el("td", {}, el("span", { class: `chip ${clase}` }, texto));
    if (e.en_curso) estado.append(el("span", { class: "detalle ocupado" }, `trabajo en curso: ${e.en_curso}`));
    else if (e.ultimo && e.ultimo.estado !== "SUCCEEDED") estado.append(el("span", { class: "detalle rota" }, `último ${e.ultimo.accion}: ${e.ultimo.estado.toLowerCase()} (ver Trabajos)`));
    const dir = el("td", { class: "direcciones" });
    if (e.activo && e.cluster === "ACTIVE" && e.direcciones) {
      dir.append(`Java ${e.direcciones.java}`, el("br"), `Bedrock ${e.direcciones.bedrock}`, el("br"),
        el("a", { href: e.direcciones.mapa, target: "_blank", rel: "noopener" }, "mapa"), " · ",
        el("a", { href: e.direcciones.grafana, target: "_blank", rel: "noopener" }, "grafana"));
    }
    const acc = el("div", { class: "acciones" });
    const boton = (ic, txt, fn, clase = "chico") => el("button", { class: clase, disabled: !!e.en_curso, onclick: fn }, icono(ic), txt);
    if (!e.activo) acc.append(boton("mas", "Reactivar", () => cambiarLista(e.nombre, true)));
    else if (!e.cluster) acc.append(boton("cohete", "Desplegar", () => accionEquipo("desplegar", e), "chico principal"), boton("borrar", "Dar de baja", () => cambiarLista(e.nombre, false)));
    else {
      acc.append(boton("info", "Detalle", () => verDetalle(e.nombre), "chico principal"), boton("chat", "Canal del cliente", () => verCanal(e.nombre)),
        boton("bajar", "Descargar acceso", () => descargar([e.nombre])),
        boton("ok", "Verificar", () => accionEquipo("verificar", e)),
        boton("clave", "Mostrar contraseña", () => mostrarClave(e.nombre)),
        boton("clave", "Contraseña nueva", () => accionEquipo("credenciales", e)), boton("cohete", "Aplicar de nuevo", () => accionEquipo("desplegar", e)),
        boton("borrar", "Destruir", () => accionEquipo("destruir", e), "chico peligro"));
    }
    filas.push(el("tr", { class: e.activo ? "" : "baja" }, el("td", { class: "usuario" }, String(e.posicion + 1)),
      el("td", {}, el("span", { class: "fila nombre-eq" }, icono("usuarios"), el("b", {}, e.nombre))), estado, dir, el("td", {}, acc)));
  }
  if (filas.length === 1) filas.push(el("tr", {}, el("td", { colspan: 5, class: "usuario" }, "Todavía no hay equipos: agregar el primero abajo.")));
  $("equipos").replaceChildren(...filas);
}

const TEXTOS = {
  desplegar: (e) => e.cluster
    ? [`Aplicar de nuevo ${e.nombre}`, "Es un apply completo de toda la infra del equipo: deshace las fallas sembradas y lo que arreglaron a mano. Durante el evento, no."]
    : [`Desplegar ${e.nombre}`, "Crea la red, el clúster, la base, los balanceadores y los servidores (unos 25 minutos) y genera la contraseña de consola. Antes revisa que el equipo entre en las cuotas de la cuenta. Desde que termina cuesta ≈ US$ 1,1 por hora."],
  verificar: (e) => [`Verificar ${e.nombre}`, "Corre make verificar (nodos, balanceadores, Java y Bedrock por el NLB, DNS, mapa, Grafana, base, Valkey y accesos). El resultado queda en el registro del trabajo."],
  credenciales: (e) => [`Contraseña nueva para ${e.nombre}`, "Genera otra contraseña de consola: la que se repartió deja de servir."],
  destruir: (e) => [`Destruir ${e.nombre}`, "Borra todo el equipo (clúster, discos con los mundos, base, red y balanceadores; unos 15 minutos) y lo da de baja, conservando su lugar en la lista. No se puede deshacer."],
};

async function accionEquipo(accion, e) {
  const [titulo, texto] = TEXTOS[accion](e);
  const destruir = accion === "destruir";
  const r = await confirmar(titulo, texto, destruir, e.nombre, `Para confirmar, escribir el nombre del equipo (${e.nombre})`);
  if (!r) return;
  if (destruir && r.valor !== e.nombre) return avisar("No se destruyó: el nombre no coincide.", true);
  try {
    const res = await api("POST", "acciones", { accion, equipos: [e.nombre] });
    const x = res.resultado[0];
    avisar(x.iniciado ? `Trabajo lanzado: ${accion} en ${e.nombre} (ver Trabajos).` : `No se lanzó: ${x.motivo}`, !x.iniciado);
    await actualizar();
  } catch (err) { avisar(err.message, true); }
}

async function agregarEquipo() {
  const nombre = $("alta-nombre").value.trim();
  try {
    const r = await api("POST", "equipos", { nombre });
    $("alta-nombre").value = "";
    avisar(`${nombre} ${r.reactivado ? "reactivado en su lugar" : "agregado al final de la lista"}. Para levantarlo: Desplegar.`);
    await actualizar();
  } catch (err) { avisar(err.message, true); }
}

async function cambiarLista(nombre, activo) {
  if (!activo && !(await confirmar(`Dar de baja ${nombre}`, "Sale de la lista activa (no tiene infra desplegada) y conserva su lugar: se puede reactivar.", false))) return;
  try {
    await api("POST", "equipos", { nombre, activo });
    avisar(`${nombre} ${activo ? "reactivado" : "dado de baja"}.`);
    await actualizar();
  } catch (err) { avisar(err.message, true); }
}

async function mostrarClave(equipo, cual = "credenciales") {
  try {
    const c = await api("GET", `equipos/${encodeURIComponent(equipo)}/${cual}`);
    const url = c.consola || c.url;
    $("clave-titulo").textContent = cual === "grafana" ? `Admin de Grafana de ${equipo}` : `Consola del equipo ${equipo}`;
    $("clave-consola").textContent = url;
    $("clave-consola").href = url;
    $("clave-usuario").textContent = c.usuario;
    $("clave-contrasena").textContent = c.contrasena;
    $("clave").showModal();
  } catch (err) { avisar(err.message, true); }
}

// ---- Detalle de un equipo: todo lo que hace falta para validarlo (direcciones, DNS, servicios, accesos) y chequeos en vivo
function copiable(texto) {
  if (!texto) return el("span", { class: "usuario" }, "—");
  const c = el("code", {}, texto);
  return el("span", { class: "fila" }, c, el("button", { class: "chico", onclick: () => navigator.clipboard.writeText(texto).then(() => avisar("Copiado.")) }, "Copiar"));
}
function enlace(url) {
  if (!url) return el("span", { class: "usuario" }, "—");
  return url.startsWith("http") ? el("a", { href: url, target: "_blank", rel: "noopener" }, url) : copiable(url);
}
function tablaDetalle(filas) {
  return el("table", {}, ...filas.filter(Boolean).map(([k, v]) => el("tr", {}, el("td", {}, k), el("td", {}, v))));
}

async function verDetalle(equipo) {
  const d = $("detalle");
  $("detalle-titulo").textContent = `Equipo ${equipo}`;
  $("detalle-chequear").onclick = () => verDetalle(equipo);
  $("detalle-cuerpo").replaceChildren(el("p", { class: "usuario" }, "Leyendo y chequeando (unos segundos)…"));
  if (!d.open) d.showModal();
  let c;
  try { c = await api("GET", `equipos/${encodeURIComponent(equipo)}/info`); } catch (err) {
    $("detalle-cuerpo").replaceChildren(el("p", { class: "rota" }, err.message));
    return;
  }
  const s = c.servicios;
  $("detalle-cuerpo").replaceChildren(
    el("h3", {}, "Chequeos en vivo"),
    tablaDetalle(c.chequeos.map((x) => [x.chequeo, el("span", {}, el("span", { class: x.ok ? "ok-si" : "ok-no" }, x.ok ? "OK " : "FALLA "), x.detalle)])),
    el("h3", {}, "Para jugar"),
    tablaDetalle([
      ["Java (sin puerto)", copiable(c.jugar.java)], ["Java directo", copiable(c.jugar.java_directo)],
      ["Bedrock", copiable(c.jugar.bedrock)], ["NLB", copiable(c.jugar.nlb)],
    ]),
    el("h3", {}, "Web"),
    tablaDetalle([["Mapa", enlace(c.web.mapa)], ["Grafana", enlace(c.web.grafana)], ["Plan", enlace(c.web.plan)], ["ALB", copiable(c.web.alb)]]),
    el("h3", {}, "Accesos"),
    tablaDetalle([
      ["Consola del equipo", el("button", { class: "chico", onclick: () => mostrarClave(equipo) }, "Mostrar usuario y contraseña")],
      ["Admin de Grafana", el("button", { class: "chico", onclick: () => mostrarClave(equipo, "grafana") }, "Mostrar usuario y contraseña")],
      ["kubeconfig", copiable(c.kubeconfig)],
      ["Archivo para el equipo", el("button", { class: "chico", onclick: () => descargar([equipo]) }, "Descargar acceso")],
    ]),
    el("h3", {}, "Registros DNS"),
    tablaDetalle(c.dns.length ? c.dns.map((r) => [`${r.tipo}`, el("span", {}, el("code", {}, r.nombre), " → ", el("code", {}, r.valor))]) : [["—", "sin dominio"]]),
    el("h3", {}, "Servicios"),
    tablaDetalle([
      ["Clúster", copiable(`${c.cluster.nombre} (${c.cluster.estado.toLowerCase()}, ${c.cluster.region})`)],
      ["MariaDB (RDS)", s.mariadb ? copiable(`${s.mariadb.endpoint} · ${s.mariadb.estado}`) : "—"],
      ["Valkey", s.valkey ? copiable(`${s.valkey.endpoint} · ${s.valkey.estado}`) : "—"],
    ]),
  );
}

// ---- Canal del cliente de un equipo (validador/cliente.py): quejas abiertas, conversación y escribir como el cliente
const TIPO_MENSAJE = { queja: "queja", insiste: "insiste", seguimiento: "seguimiento", cambio: "cambió el síntoma", cierre: "se normalizó", fin: "despedida", manual: "escrito por la organización" };
const PLANTILLAS = { mundo: "ruta-nat: un mundo no levanta", 
  explicacion: "Pedir el resumen de lo que pasó" };
const enlaceCanal = (equipo, firma) => new URL(`cliente.html#${encodeURIComponent(equipo)}.${firma}`, location.href).href;
let canalAbierto = null;

function burbujaOrg(m, sintomas) {
  const cli = m.de === "cliente";
  const quien = el("div", { class: "quien" }, el("b", {}, cli ? "Cliente" : m.autor ? `${m.autor} (equipo)` : "Equipo"), el("span", {}, hora(m.ts)));
  if (cli && m.tipo) quien.append(el("span", { class: "etiqueta" }, TIPO_MENSAJE[m.tipo] || m.tipo));
  if (cli && m.sintoma) quien.append(el("span", { class: "etiqueta" }, sintomas[m.sintoma] || m.sintoma));
  if (m.enviado_por) quien.append(el("span", {}, m.enviado_por));
  return el("article", { class: `msj ${cli ? "cliente" : "equipo"}` }, quien, el("p", {}, m.texto));
}

// Lo que vio el último ciclo: cada sonda (ok o cómo falló, por ronda) y las señales del clúster. Sirve para ver al
// instante si un arreglo funcionó.
const SENALES = { survival_reinicia: "Survival se reinicia", mundo_no_levanta: "Mundo que no levanta" };
function enVivo(v, sintomas) {
  if (!v) return [el("span", { class: "usuario" }, "Sin sondas todavía: prender el validador.")];
  const s = v.sondas || {};
  const chip = (txt, ok, titulo) => el("span", { class: `chip ${ok ? "resuelta" : "rota"}`, title: titulo || "" }, txt);
  const rondas = (r) => (r || []).map((x) => (x === "ok" ? "✓" : "✗")).join(" ");
  const items = [el("span", { class: "usuario" }, "Ahora mismo:")];
  if ((s.java || []).length) items.push(chip(`Java por play. ${rondas(s.java)}`, s.java.includes("ok"), s.java.join(", ")));
  if ((s.bedrock || []).length) items.push(chip(`Bedrock ${rondas(s.bedrock)}`, s.bedrock.includes("ok"), s.bedrock.join(", ")));
  if (s.nombre) items.push(chip(`Por el nombre ${s.nombre === "ok" ? "✓" : "✗"}`, s.nombre === "ok", s.nombre));
  if (s.login) items.push(chip(`Login ${s.login[0] === "ok" ? "✓" : "✗"}`, s.login[0] === "ok", s.login.filter(Boolean).join(": ")));
  if (s.mapa !== undefined && s.mapa !== null) {
    const anda = typeof s.mapa === "number" && s.mapa < 400;
    items.push(chip(`Mapa web ${anda ? "✓" : "✗"} ${s.mapa}`, anda, "Código HTTP de https://mapa.<equipo>.<dominio>"));
  }
  if (s.grafana !== undefined && s.grafana !== null) {
    const anda = typeof s.grafana === "number" && s.grafana < 400;
    items.push(chip(`Grafana ${anda ? "✓" : "✗"} ${s.grafana}`, anda, "Código HTTP de https://grafana.<equipo>.<dominio>"));
  }
  for (const [k, val] of Object.entries(v.senales || {})) {
    items.push(chip(`${SENALES[k] || k} ${val === false ? "✓" : "✗"}`, val === false, val && typeof val === "object" ? JSON.stringify(val) : ""));
  }
  return items;
}

async function pintarCanal() {
  const equipo = canalAbierto;
  let c;
  try { c = await api("GET", `equipos/${encodeURIComponent(equipo)}/canal`); } catch (err) {
    $("canal-mensajes").replaceChildren(el("p", { class: "rota" }, err.message));
    return;
  }
  if (equipo !== canalAbierto) return;
  const sintomas = Object.fromEntries(c.abiertos.map((a) => [a.sintoma, a.titulo]));
  $("canal-abiertos").replaceChildren(...(c.abiertos.length ? c.abiertos.map((a) => el("span", { class: "chip rota", title: `desde las ${hora(a.desde)}` },
    `${a.titulo} · ${hora(a.desde)}${a.insistencias ? ` · insistió ${a.insistencias}` : ""}`))
    : [el("span", { class: "chip resuelta" }, "Sin quejas abiertas")]),
    el("span", { class: "usuario" }, c.ultimo_ciclo ? `sondas: ${haceCuanto(c.ultimo_ciclo)}` : "sondas: todavía sin ciclos (prender el validador)"));
  $("canal-vivo").replaceChildren(...enVivo(c.en_vivo, sintomas));
  const caja = $("canal-mensajes");
  const abajo = caja.scrollTop + caja.clientHeight >= caja.scrollHeight - 30;
  caja.replaceChildren(...(c.mensajes.length ? c.mensajes.map((m) => burbujaOrg(m, sintomas)) : [el("p", { class: "vacio" }, "Todavía no hay mensajes.")]));
  if (abajo) caja.scrollTop = caja.scrollHeight;
  const enlace = enlaceCanal(equipo, c.firma);
  $("canal-copiar").onclick = () => navigator.clipboard.writeText(enlace).then(() => avisar(`Enlace del canal de ${equipo} copiado.`));
  $("canal-abrir").onclick = () => window.open(enlace, "_blank", "noopener");
  const sel = $("canal-plantilla");
  if (sel.options.length === 1) {
    for (const [k, txt] of Object.entries(c.manuales)) sel.append(el("option", { value: k, "data-texto": txt }, PLANTILLAS[k] || k));
  }
}

async function verCanal(equipo) {
  canalAbierto = equipo;
  $("canal-titulo").textContent = `Canal del cliente de ${equipo}`;
  $("canal-mensajes").replaceChildren(el("p", { class: "usuario" }, "Leyendo…"));
  $("canal-abiertos").replaceChildren();
  $("canal-texto").value = "";
  const d = $("canal");
  if (!d.open) d.showModal();
  await pintarCanal();
  const intervalo = setInterval(() => { if (!d.open || canalAbierto !== equipo) return clearInterval(intervalo); pintarCanal(); }, 5000);
}

async function escribirComoCliente(ev) {
  ev.preventDefault();
  const texto = $("canal-texto").value.trim();
  if (!texto || !canalAbierto) return;
  $("canal-enviar").disabled = true;
  try {
    await api("POST", `equipos/${encodeURIComponent(canalAbierto)}/canal`, { texto, pide_respuesta: $("canal-pide").checked });
    $("canal-texto").value = "";
    $("canal-plantilla").value = "";
    $("canal-pide").checked = false;
    await pintarCanal();
  } catch (err) { avisar(err.message, true); } finally { $("canal-enviar").disabled = false; }
}

// ---- Archivo de acceso de cada equipo: todo lo que necesita para empezar, para mandárselo (lo arma el navegador)
const esc = (x) => String(x ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

// Instalación de k9s en CloudShell (la última versión publicada en GitHub), para el archivo de acceso.
const K9S_INSTALAR = `mkdir -p ~/bin && cd ~/bin
ARCH=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')
VER=$(curl -s https://api.github.com/repos/derailed/k9s/releases/latest | jq -r .tag_name)
curl -sL "https://github.com/derailed/k9s/releases/download/\${VER}/k9s_Linux_\${ARCH}.tar.gz" | tar xz k9s
chmod +x k9s
grep -q 'HOME/bin' ~/.bashrc || echo 'export PATH=$HOME/bin:$PATH' >> ~/.bashrc
export PATH=$HOME/bin:$PATH
k9s version`;

function archivoAcceso(info, consola, grafanaAdmin, canal, diagrama) {
  const eq = esc(info.equipo), j = info.jugar, w = info.web;
  const fila = (k, v) => `<tr><th>${esc(k)}</th><td>${v}</td></tr>`;
  const cod = (x) => `<code>${esc(x)}</code>`;
  const enl = (u) => (u ? `<a href="${esc(u)}">${esc(u)}</a>` : "—");
  let seccion = 0; // el canal es opcional: la numeración se arma al recorrer la plantilla
  const titulo = (t) => `<h2>${++seccion}. ${t}</h2>`;
  return `<!doctype html>
<html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Hackatón Minecraft: equipo ${eq}</title>
<style>
:root { --fondo: #ffffff; --texto: #14202b; --suave: #5b6b7a; --borde: #d6dde4; --caja: #f4f6f8; --acento: #1a7f37; --aviso: #b45309; }
@media (prefers-color-scheme: dark) { :root { --fondo: #0f1720; --texto: #e8eef4; --suave: #8fa3b5; --borde: #26333f; --caja: #17222e; --acento: #3fb950; --aviso: #f0883e; } }
body { margin: 0; background: var(--fondo); color: var(--texto); font: 15px/1.5 system-ui, -apple-system, "Segoe UI", sans-serif; padding: 24px 16px 48px; }
main { max-width: 820px; margin: 0 auto; }
h1 { font-size: 1.7rem; margin: 0 0 4px; } h2 { font-size: 1.1rem; margin: 26px 0 8px; } .sub { color: var(--suave); }
table { border-collapse: collapse; width: 100%; } th, td { text-align: left; vertical-align: top; padding: 6px 8px; border-bottom: 1px solid var(--borde); }
th { width: 30%; color: var(--suave); font-weight: 600; }
code, pre { font: .9em ui-monospace, Menlo, Consolas, monospace; } code { background: var(--caja); padding: 1px 5px; border-radius: 4px; overflow-wrap: anywhere; }
pre { background: var(--caja); border: 1px solid var(--borde); border-radius: 8px; padding: 10px 12px; overflow-x: auto; white-space: pre-wrap; }
.aviso { border: 1px solid var(--aviso); border-radius: 8px; padding: 8px 12px; } a { color: inherit; }
ol li { margin-bottom: 6px; } @media print { a { text-decoration: none; } }
.diagrama { display: block; width: 100%; height: auto; border: 1px solid var(--borde); border-radius: 8px; background: #fff; }
dl dt { font-weight: 600; margin-top: 10px; } dl dd { margin: 2px 0 0 0; }
</style></head><body><main>
<h1>Hackatón Minecraft · Equipo ${eq}</h1>
<div class="sub">Accesos y datos para la hackatón. Este documento contiene la contraseña de su consola de AWS: no lo
compartan con otros equipos.</div>

${titulo("Antes del primer problema")}
<ol>
<li>Entrar a la consola de AWS con el usuario del equipo, en la región ${cod("sa-east-1")}.</li>
<li>Abrir CloudShell, configurar ${cod("kubectl")} para el clúster y comprobar que llega (ver la sección de CloudShell).</li>
<li>Abrir el canal del cliente y activar los avisos.</li>
<li>Abrir Grafana y el mapa del Survival.</li>
<li>Repartir los roles: una persona en el teclado, otra que orienta y otra que le escribe al cliente. Rotan con cada
problema, y quien más sabe orienta: no toca el teclado.</li>
</ol>

${titulo("El servicio del cliente")}
<p>El cliente, Leaf Craft, opera una red de servidores de Minecraft. Si quieren, pueden conectarse al juego desde estas direcciones.</p>
<table>
${fila("Minecraft Java (computadoras)", `Versión ${esc(config.version_java)}. Protocolo TCP, puerto 25565.<br>Dirección habitual: ${cod(j.java)}${j.java_directo ? `<br>Dirección alternativa: ${cod(j.java_directo)}` : ""}`)}
${fila("Minecraft Bedrock (celulares, tablets y consolas)", `Protocolo UDP.<br>Dirección: ${cod(j.java_directo ? j.java_directo.replace(/:25565$/, "") : j.nlb)}<br>Puerto: ${cod("19132")}`)}
${fila("Cuenta de Minecraft", "El servidor no verifica cuentas: acepta cualquier nombre de usuario.")}
${fila("Mapa del Survival (navegador)", `${enl(w.mapa)}<br><span class="sub">Lo genera BlueMap, un plugin que corre dentro del servidor Survival y dibuja su mundo para verlo en el navegador.</span>`)}
</table>

${canal ? `${titulo("Canal del cliente")}
<p>${enl(canal)}</p>
<p>En este canal, el cliente avisa cuando sus jugadores tienen problemas. Manténganlo abierto durante toda la
hackatón y activen los avisos para escuchar cada mensaje nuevo. Cuando el validador ve el arreglo (chequea cada
unos 15 segundos), el cliente agradece y pide una explicación: respondan en el mismo canal. Hasta que respondan, no
llega el problema siguiente. El jurado evalúa esas respuestas. Una buena explicación cuenta,
en palabras que el cliente entienda:</p>
<ul>
<li>qué notaron los jugadores;</li>
<li>cuál era la causa;</li>
<li>qué lo confirma (lo que vieron en la consola, la terminal o Grafana);</li>
<li>qué cambiaron;</li>
<li>cómo evitar que se repita, y qué deben hacer los jugadores.</li>
</ul>
` : ""}
<p class="aviso">Gana la mejor explicación del diagnóstico, incluido el mensaje al cliente. Los puntos y el tiempo
desempatan. Un arreglo cuenta en cuanto el validador lo ve funcionando: chequea cada unos 15 segundos. Un atajo, que hace andar el servicio sin corregir la
causa, vale la mitad de los puntos.</p>

${titulo("Consola de AWS")}
<table>
${fila("Enlace", enl(consola.consola))}
${fila("Usuario", cod(consola.usuario))}
${fila("Contraseña", cod(consola.contrasena))}
${fila("Región", `${cod("sa-east-1")} (América del Sur, São Paulo)`)}
</table>
<p class="sub">Todos los integrantes del equipo comparten este usuario. Abrir el enlace en una <b>ventana privada</b> del
navegador: si ya hay una sesión abierta en otra cuenta de AWS, la consola puede mezclarlas o entrar a la cuenta equivocada.
En la pantalla de inicio de sesión, elegir <b>usuario de IAM</b>.</p>

${titulo("Terminal (CloudShell) y acceso al clúster")}
<p>CloudShell es una terminal en el navegador, dentro de la consola de AWS: se abre con el ícono ${cod(">_")} de la barra
superior, en la región ${cod("sa-east-1")}. La primera vez tarda alrededor de un minuto. Los comandos los arman
ustedes; esto es lo que tienen a mano.</p>
<table>
${fila("Herramientas", `Vienen instaladas ${cod("aws")} (la CLI de AWS), ${cod("kubectl")} (la CLI de Kubernetes), ${cod("curl")}, ${cod("jq")} y ${cod("ping")}. Otras, como ${cod("dig")}, se pueden instalar con el gestor de paquetes del sistema (${cod("dnf")}, con ${cod("sudo")}).`)}
${fila("Clúster de Kubernetes", `EKS, llamado ${cod(info.cluster.nombre)}, en ${cod("sa-east-1")}. ${cod("kubectl")} no viene configurado: la CLI de AWS puede generar su configuración para el clúster.`)}
${fila("Namespaces", `${cod("juego")}: el proxy, el lobby y los mundos. ${cod("monitoreo")}: Prometheus, Grafana y Loki.`)}
${fila("Prometheus", `No está publicado en internet: se llega desde CloudShell con un port-forward de ${cod("kubectl")} (un túnel desde CloudShell hasta el clúster) a su Service en ${cod("monitoreo")} (puerto 9090) y se consulta por su API HTTP.`)}
${fila("Editar recursos", `${cod("kubectl")} puede editar en vivo los recursos que el equipo tiene permitido modificar (ver "Qué pueden ver y modificar"); el editor que abre es vi. Si la respuesta es ${cod("Forbidden")}, ese recurso no es de los que el equipo puede modificar.`)}
${fila("k9s (opcional)", `Una interfaz de terminal para recorrer el clúster (pods, logs, eventos) sin escribir cada comando de ${cod("kubectl")}. No viene instalado; se instala así, una vez por equipo (queda en el directorio personal, que se conserva entre sesiones):<pre>${esc(K9S_INSTALAR)}</pre>Después se abre con ${cod("k9s")}.`)}
</table>
<ul>
<li><b>La terminal es del equipo:</b> como todos usan el mismo usuario, comparten el mismo entorno de CloudShell, con los
mismos archivos y la misma configuración de ${cod("kubectl")}. Lo que instala o cambia uno, lo ven los demás.</li>
<li><b>Pocas terminales a la vez:</b> la cuenta admite 30 sesiones de CloudShell por región entre todos los equipos,
así que conviene usar una o dos por equipo. Si CloudShell no abre o avisa que hay demasiadas sesiones, cerrar las
pestañas de CloudShell que no se estén usando.</li>
<li><b>Se cierra sola:</b> después de 20 a 30 minutos sin usar el teclado o el mouse, la sesión termina; un comando
que sigue corriendo no cuenta como actividad. Los archivos del directorio personal se conservan; lo instalado con
${cod("dnf")} hay que volver a instalarlo.</li>
<li><b>Solo desde CloudShell:</b> el usuario no tiene claves de acceso y no puede usar la CLI desde una notebook.</li>
</ul>

${titulo("Monitoreo (Grafana)")}
<table>
${fila("Grafana", `${enl(w.grafana)}<br><span class="sub">Acceso de solo lectura, sin contraseña. Dashboards: red Minecraft, CoreDNS, red y recursos por pod, discos y nodos.</span>`)}
${grafanaAdmin ? fila("Grafana (administrador)", `Usuario ${cod(grafanaAdmin.usuario)}, contraseña ${cod(grafanaAdmin.contrasena)}`) : ""}
</table>

${titulo("Qué pueden ver y modificar")}
<table>
${fila("Red (VPC, subredes, rutas, NACL, security groups)", "La VPC es la red privada del equipo, dividida en subredes; las rutas dicen por dónde sale el tráfico de cada subred; una NACL filtra el tráfico de una subred y un security group, el de un recurso. Pueden ver los recursos de toda la cuenta y modificar solo los que tienen la etiqueta " + cod("Equipo=" + info.equipo) + ".")}
${fila("Balanceadores y target groups", "Un listener es el puerto en el que escucha un balanceador; un target group, el grupo de destinos (pods) al que le manda el tráfico. Pueden ver todos. En los propios, pueden modificar listeners, target groups y atributos.")}
${datos.dominio ? fila("Route 53", "Pueden modificar los registros que terminan en " + cod(`.${info.equipo}.${datos.dominio}`) + ".") : ""}
${fila("Kubernetes", `Pueden ver todo el clúster y modificar el namespace ${cod("juego")} y el Ingress ${cod("grafana")} de ${cod("monitoreo")}.`)}
${fila("CloudWatch", "Pueden ver las métricas y los Flow Logs de su VPC: el registro del tráfico aceptado (ACCEPT) y rechazado (REJECT). Están en CloudWatch, en el grupo de logs " + cod("/aws/vpc-flow-log/<ID de su VPC>") + ", y se pueden consultar con Logs Insights.")}
</table>
<p class="sub">No está permitido leer S3 ni Secrets Manager, cambiar etiquetas, crear o borrar instancias, clústeres o
balanceadores, ni modificar IAM.</p>


${titulo("Documentación del servicio")}
${diagrama ? `<a href="${esc(new URL("img/arquitectura-servicio.svg", location.href).href)}"><img class="diagrama" alt="Arquitectura del servicio"
src="data:image/svg+xml;charset=utf-8,${encodeURIComponent(diagrama)}"></a>
<p class="sub">Clic en el diagrama para verlo en tamaño completo.</p>` : ""}
<dl>
<dt>Proxy (Velocity, Geyser y Valkey)</dt>
<dd>Velocity es un proxy para Minecraft Java: un servidor intermedio que recibe al jugador y lo conecta con los
servidores del juego. Así el jugador entra por una sola dirección y puede pasar de un mundo a otro sin desconectarse.
Geyser es un plugin de Velocity que traduce el protocolo de Bedrock (celulares, tablets y consolas) al de Java, para que
todos jueguen en los mismos servidores. El proxy corre con dos réplicas (dos copias iguales que se reparten a los
jugadores), que se pasan mensajes por Valkey, una base de datos en memoria compatible con Redis, en ElastiCache (el
servicio administrado de AWS): así las dos muestran la misma lista de jugadores y el mismo estado de mantenimiento.</dd>
<dt>Servidores y mundos (Paper y BlueMap)</dt>
<dd>Cada mundo es un servidor Paper: el servidor de Minecraft Java que corre el mundo, con plugins (agregados que
suman funciones). El jugador llega al lobby, que corre con dos réplicas, y desde ahí pasa a otro mundo con los NPC
(personajes del juego que no son jugadores: se hace clic en ellos) o con el comando ${cod("/server <mundo>")}. Los
mundos son Survival (el mundo abierto, que se guarda), Skyblock, PvP (jugadores contra jugadores) y Minijuego; cada
uno corre en su propio nodo y guarda sus datos en su propio disco. Un mundo sin jugadores durante 15 minutos se
duerme (se apaga para ahorrar): cuando alguien lo elige, espera en el lobby con el cartel "Levantando…" y entra
cuando el mundo responde, en un par de minutos. El lobby y el Survival no se duermen nunca. El Survival tiene además
BlueMap, un plugin que dibuja su mundo en 3D para verlo en el navegador. El mapa no tiene un pod propio: la página
la sirve el mismo pod del Survival, con un servidor web que BlueMap levanta dentro del servidor de Minecraft.</dd>
<dt>Permisos (LuckPerms y MariaDB)</dt>
<dd>LuckPerms es el plugin que maneja los permisos y rangos de los jugadores (qué puede hacer cada uno). Los guarda
en MariaDB, una base de datos SQL, en RDS (el servicio de bases de datos administradas de AWS). El proxy y todos los
servidores leen de esa misma base, para que un rango valga en toda la red. La base está en una subred aparte, sin
salida a internet.</dd>
<dt>Monitoreo (Prometheus, Grafana y Loki)</dt>
<dd>Prometheus junta y guarda las métricas de los servidores y de los nodos (números que cambian con el tiempo: CPU,
memoria, jugadores conectados). Loki guarda los logs de todos los pods. Grafana muestra las dos cosas en dashboards.</dd>
</dl>

</main></body></html>
`;
}

function bajarArchivo(nombre, contenido) {
  const url = URL.createObjectURL(new Blob([contenido], { type: "text/html;charset=utf-8" }));
  const a = el("a", { href: url, download: nombre });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}

// El diagrama de arquitectura (la copia de la presentación, con letra más grande), embebido en el archivo de acceso
// para que se vea sin conexión. Sin diagrama, el archivo sale igual.
let diagramaCache;
async function diagramaArquitectura() {
  if (diagramaCache === undefined) {
    try {
      const r = await fetch("img/arquitectura-servicio.svg", { cache: "no-store" });
      diagramaCache = r.ok ? await r.text() : null;
    } catch (_) { diagramaCache = null; }
  }
  return diagramaCache;
}

function descargar(equipos) {
  $("descarga-titulo").textContent = equipos.length === 1 ? `Descargar acceso de ${equipos[0]}` : `Descargar acceso de ${equipos.length} equipos (${equipos.join(", ")})`;
  $("descarga-grafana").checked = false;
  const d = $("descarga");
  d.onclose = async () => {
    if (d.returnValue !== "ok") return;
    const conGrafana = $("descarga-grafana").checked;
    const hechos = [];
    for (const equipo of equipos) {
      try {
        avisar(`Armando el archivo de ${equipo}…`);
        const ruta = `equipos/${encodeURIComponent(equipo)}`;
        const [info, consola, grafana, canal] = await Promise.all([api("GET", `${ruta}/info`), api("GET", `${ruta}/credenciales`),
          conGrafana ? api("GET", `${ruta}/grafana`) : Promise.resolve(null), api("GET", `${ruta}/canal`)]);
        bajarArchivo(`hackaton-${equipo}.html`, archivoAcceso(info, consola, grafana, enlaceCanal(equipo, canal.firma), await diagramaArquitectura()));
        hechos.push(equipo);
        await new Promise((r) => setTimeout(r, 700)); // el navegador no bloquea descargas seguidas
      } catch (err) {
        avisar(`No se pudo armar el archivo de ${equipo}: ${err.message}`, true);
        return;
      }
    }
    avisar(`Descargado: ${hechos.map((e) => `hackaton-${e}.html`).join(", ")}. Cada archivo tiene la contraseña: enviarlo solo a su equipo.`);
  };
  d.showModal();
}

// ---- Arranque
(async () => {
  // Íconos de la página: dentro de los cuadrados de los títulos (.logo); en los botones, en lugar del marcador.
  for (const lugar of document.querySelectorAll("[data-icono]")) {
    if (lugar.classList.contains("logo")) lugar.append(icono(lugar.dataset.icono));
    else lugar.replaceWith(icono(lugar.dataset.icono));
  }
  try {
    config = await (await fetch("config.json", { cache: "no-store" })).json();
    sesion = await obtenerSesion();
    if (!sesion) return ingresar();
  } catch (err) {
    avisar(err.message, true);
    return;
  }
  $("usuario").textContent = correo(sesion.id);
  $("salir").hidden = false;
  $("salir").onclick = salir;
  $("validador-boton").onclick = alternarValidador;
  $("reiniciar").onclick = reiniciarEstado;
  $("secuencia-boton").onclick = alternarSecuencia;
  $("levantar").onclick = levantarEntornos;
  $("alta").onsubmit = (ev) => { ev.preventDefault(); agregarEquipo(); };
  $("descargar-todos").onclick = () => {
    const listos = datos.lista.filter((e) => e.activo && e.cluster === "ACTIVE").map((e) => e.nombre);
    if (!listos.length) return avisar("No hay equipos desplegados.", true);
    descargar(listos);
  };
  $("canal-form").onsubmit = escribirComoCliente;
  $("canal").onclose = () => { canalAbierto = null; };
  $("canal-plantilla").onchange = (ev) => {
    const op = ev.target.selectedOptions[0];
    if (op && op.dataset.texto) $("canal-texto").value = op.dataset.texto;
    $("canal-pide").checked = op?.value === "explicacion"; // el pedido del resumen habilita la respuesta del equipo
  };
  $("clave").onclose = () => { for (const id of ["clave-usuario", "clave-contrasena", "clave-consola"]) $(id).textContent = ""; };
  $("clave-copiar").onclick = () => navigator.clipboard.writeText($("clave-contrasena").textContent).then(() => avisar("Contraseña copiada."));
  $("contenido").hidden = false;
  await actualizar();
  clearInterval(temporizador);
  temporizador = setInterval(actualizar, 10000);
})();
