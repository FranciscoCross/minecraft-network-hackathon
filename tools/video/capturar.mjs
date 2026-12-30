// Captura cuadro por cuadro las escenas HTML de un guion (guion-*.json) y las deja como clips en la carpeta de salida.
// Las animaciones se pausan y se adelantan a mano en cada cuadro, así el resultado no depende de lo rápido que capture
// la máquina. Antes, si el guion los pide ("recursos"), saca imágenes fijas que usan las escenas (build/recursos/):
//   panel        el panel de la organización (infra/panel/sitio) con datos de ejemplo y sin la grilla de fallas
//   tablero      el tablero de la TV (tools/panel) con datos de ejemplo
//   diapo-juega  la diapositiva "Cómo se juega" de la presentación
//
//   node capturar.mjs <guion.json> <carpeta de salida> [escena ...]
//
// Requiere playwright (npm) y ffmpeg. Si el Chromium de Playwright no coincide con la versión instalada, pasar
// CHROMIUM=/ruta/al/chrome.
import { chromium } from 'playwright';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { readFile, mkdir } from 'node:fs/promises';
import { extname, join, resolve, dirname, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const aqui = dirname(fileURLToPath(import.meta.url));
const raiz = resolve(aqui, '../..');
const [archivoGuion, carpeta, ...pedidas] = process.argv.slice(2);
if (!archivoGuion) { console.error('uso: node capturar.mjs <guion.json> <carpeta de salida> [escena ...]'); process.exit(2); }
const guion = JSON.parse(await readFile(resolve(archivoGuion), 'utf8'));
const salida = resolve(carpeta || join(aqui, 'build'));
const { ancho, alto, fps } = guion;
// Traducción de las pantallas reales (tablero, panel, diapositiva) al capturarlas, si el guion la pide ("textos": un JSON
// con frases exactas y reemplazos por expresión regular). Los archivos del repo no cambian. Con PENDIENTES=1 lista los
// textos que quedaron sin traducir.
const textos = guion.textos ? JSON.parse(await readFile(resolve(aqui, guion.textos), 'utf8')) : null;
const pendientes = new Set();
// Dominio de las direcciones de ejemplo del panel.
const dominio = guion.dominio_ejemplo || 'minecraft.example.com';
await mkdir(join(salida, 'recursos'), { recursive: true });

// Servidor de archivos: el repo en / (fuentes, capturas, diagramas) y la carpeta de salida en /build/ (recursos).
const tipos = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.json': 'application/json' };
const servidor = createServer(async (req, res) => {
  const camino = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  const [base, resto] = camino.startsWith('/build/') ? [salida, camino.slice(7)] : [raiz, camino];
  const ruta = join(base, resto);
  if (ruta !== base && !ruta.startsWith(base + sep)) { res.writeHead(403).end(); return; }
  let cuerpo;
  try { cuerpo = await readFile(ruta); } catch { res.writeHead(404).end(); return; }
  res.writeHead(200, { 'Content-Type': tipos[extname(ruta)] || 'application/octet-stream' }).end(cuerpo);
});
await new Promise((ok) => servidor.listen(0, '127.0.0.1', ok));
const base = `http://127.0.0.1:${servidor.address().port}`;

const navegador = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});

// ffmpeg que recibe los cuadros por la entrada estándar. Con transparencia: PNG dentro de MOV (conserva el canal alfa).
function codificador(archivo, alfa) {
  const args = ['-v', 'error', '-y', '-f', 'image2pipe', '-framerate', String(fps), '-i', '-',
    ...(alfa ? ['-c:v', 'png', '-pix_fmt', 'rgba'] : ['-c:v', 'libx264', '-preset', 'medium', '-crf', '14', '-pix_fmt', 'yuv420p']), archivo];
  const p = spawn('ffmpeg', args, { stdio: ['pipe', 'inherit', 'inherit'] });
  const fin = new Promise((ok, mal) => p.on('close', (c) => (c ? mal(new Error(`ffmpeg terminó con ${c}`)) : ok())));
  return { escribir: (buf) => new Promise((ok) => (p.stdin.write(buf) ? ok() : p.stdin.once('drain', ok))), cerrar: () => { p.stdin.end(); return fin; } };
}

// Pausa todas las animaciones (de la página y sus iframes) y las pone en el instante t (ms). Las que aparecen después
// (por ejemplo, las que crea el tablero) arrancan en el cuadro en que se las ve por primera vez.
async function adelantar(pagina, t) {
  for (const marco of pagina.frames()) {
    await marco.evaluate((t) => {
      window.__inicio ??= new Map();
      for (const a of document.getAnimations()) {
        if (!window.__inicio.has(a)) { window.__inicio.set(a, t); a.pause(); }
        a.currentTime = t - window.__inicio.get(a);
      }
    }, t).catch(() => {});
  }
}

// Reemplaza los textos visibles (nodos de texto, placeholder, title) según el diccionario. Se llama en cada cuadro, porque
// las páginas reales reescriben sus textos (reloj, estados).
async function traducir(pagina) {
  if (!textos) return;
  for (const marco of pagina.frames()) {
    const faltan = await marco.evaluate((d) => {
      const exactas = d.exactas || {}, regex = (d.regex || []).map(([p, r]) => [new RegExp(p, 'g'), r]);
      const faltan = [];
      const pasar = (t) => {
        const k = t.trim().replace(/\s+/g, ' ');
        if (!k) return t;
        if (k in exactas) return t.match(/^\s*/)[0] + exactas[k] + t.match(/\s*$/)[0];
        let n = t;
        for (const [re, r] of regex) n = n.replace(re, r);
        // Números con formato español (1.234,56) a formato inglés (1,234.56)
        if (d.numeros && /^[-−\s]*(US\$\s*)?[\d.,]+$/.test(n.trim()) && /\d[.,]\d/.test(n)) n = n.replace(/[.,]/g, (c) => (c === '.' ? ',' : '.'));
        if (n === t && /[a-záéíóúñ¿¡]{3}/i.test(k)) faltan.push(k);
        return n;
      };
      const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, { acceptNode: (n) =>
        ['SCRIPT', 'STYLE'].includes(n.parentNode.nodeName) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT });
      const nodos = [];
      while (w.nextNode()) nodos.push(w.currentNode);
      for (const n of nodos) { const v = pasar(n.nodeValue); if (v !== n.nodeValue) n.nodeValue = v; }
      for (const el of document.querySelectorAll('[placeholder],[title]')) {
        for (const a of ['placeholder', 'title']) if (el.hasAttribute(a)) el.setAttribute(a, pasar(el.getAttribute(a)));
      }
      return faltan;
    }, textos).catch(() => []);
    faltan.forEach((t) => pendientes.add(t));
  }
}

async function esperarRecursos(pagina) {
  for (const marco of pagina.frames()) {
    await marco.evaluate(async () => {
      await document.fonts.ready;
      await Promise.all([...document.images].map((i) => i.complete ? 0 : new Promise((ok) => { i.onload = i.onerror = ok; })));
    }).catch(() => {});
  }
}

async function escenaHtml(e) {
  const alfa = !e.html;   // las que van encima del video real se capturan transparentes
  const pagina = await navegador.newPage({ viewport: { width: ancho, height: alto } });
  await pagina.goto(`${base}/tools/video/${guion.escenas_html}#${e.id}`, { waitUntil: 'load' });
  await pagina.waitForTimeout(200);   // iframes
  await esperarRecursos(pagina);
  const archivo = join(salida, `${e.id}.${alfa ? 'mov' : 'mp4'}`);
  const cod = codificador(archivo, alfa);
  const cuadros = Math.round(e.dur * fps);
  for (let i = 0; i < cuadros; i++) {
    await adelantar(pagina, (i * 1000) / fps);
    await traducir(pagina);
    await cod.escribir(await pagina.screenshot(alfa ? { omitBackground: true } : { type: 'jpeg', quality: 95 }));
  }
  await cod.cerrar();
  await pagina.close();
  return archivo;
}

// Tablero de la TV con datos de ejemplo (como los que da api/tablero en el panel): cuatro equipos, tres caídos y la
// plata subiendo; a los 2 s Enderman resuelve su problema (cartel "¡Resuelto!", corazón y puntos). Se ve en 16:9, como
// en la TV. Devuelve la página lista y una función que avanza el reloj simulado hasta t (ms).
async function abrirTablero(resolver = true) {
  const pagina = await navegador.newPage({ viewport: { width: 1920, height: 1080 } });
  const t0 = Date.parse('2026-10-30T16:43:12-03:00');
  // El reloj simulado arranca antes de t0 y se congela en t0: después solo avanza cuadro a cuadro (runFor).
  await pagina.clock.install({ time: t0 - 3000 });
  let fase = 1, hecho = 0;
  // La caída de los equipos caídos crece con el reloj simulado, como la informa el validador.
  const equipo = (nombre, caido, caidaS, logros, puntos, ultimo) => ({ nombre, caido,
    caida_s: caidaS + (caido ? Math.floor(hecho / 1000) : 0), logros, puntos, penalidad_usd: 0, ultimo_logro: ultimo });
  await pagina.route('**/api/tablero', (r) => r.fulfill({ json: {
    problemas: 8, inicio: t0 / 1000 - 6180, detenida: null,
    equipos: [
      equipo('creeper', true, 4410, 5, 1400, t0 / 1000 - 900),
      fase === 1 ? equipo('enderman', true, 5320, 4, 1100, t0 / 1000 - 1500) : equipo('enderman', false, 5322, 5, 1300, t0 / 1000 + 2),
      equipo('zombie', false, 5085, 6, 1650, t0 / 1000 - 300),
      equipo('skeleton', true, 5590, 4, 1000, t0 / 1000 - 2000),
    ],
  } }));
  // En el evento jugaron cuatro equipos: el quinto (Wither) se sacó de la lista.
  await pagina.route('**/tools/panel/index.html', async (r) => {
    const resp = await r.fetch();
    let html = (await resp.text()).replace("'Skeleton', 'Wither'", "'Skeleton'");
    // Cambios de código que pide la traducción (por ejemplo, el formato de los montos, que se reescribe en cada cuadro).
    for (const [de, a] of textos?.parches?.['tools/panel/index.html'] || []) html = html.split(de).join(a);
    r.fulfill({ response: resp, body: html });
  });
  await pagina.goto(`${base}/tools/panel/index.html`, { waitUntil: 'load' });
  await esperarRecursos(pagina);
  await pagina.waitForTimeout(500);   // la primera respuesta de api/tablero llega por fuera del reloj simulado
  await pagina.clock.pauseAt(t0);
  const hasta = async (t) => {
    if (t > hecho) { await pagina.clock.runFor(t - hecho); hecho = t; }
    if (resolver && fase === 1 && t >= 2000) { fase = 2; await pagina.evaluate(() => loadAchievements()); }
  };
  return { pagina, hasta };
}

// "resolver": false deja el tablero corriendo sin que nadie resuelva (la plata sube y caen monedas).
async function tablero(e, archivo = join(salida, `${e.id}-16x9.mp4`)) {
  const { pagina, hasta } = await abrirTablero(e.resolver !== false);
  const cod = codificador(archivo, false);
  const cuadros = Math.round(e.dur * fps);
  for (let i = 0; i < cuadros; i++) {
    const t = Math.round((i * 1000) / fps);
    await hasta(t);
    await adelantar(pagina, t);
    await traducir(pagina);
    await cod.escribir(await pagina.screenshot({ type: 'jpeg', quality: 95 }));
  }
  await cod.cerrar();
  await pagina.close();
  return archivo;
}

// Panel de la organización (infra/panel/sitio/organizacion.html) con datos de ejemplo: sin login (sesión falsa sin
// correo) y sin catálogo de fallas, así la grilla no muestra ni fallas ni soluciones. Cuatro equipos desplegados y el
// juego en curso.
async function recursoPanel(archivo) {
  const pagina = await navegador.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 4 / 3 });
  const ahora = Math.floor(Date.parse('2026-10-30T16:43:12-03:00') / 1000);
  await pagina.clock.setFixedTime(ahora * 1000);
  const token = `x.${Buffer.from('{}').toString('base64url')}.x`;
  await pagina.addInitScript((t) => sessionStorage.setItem('sesion', JSON.stringify({ id: t, vence: Date.now() + 36e5 })), token);
  await pagina.route('**/config.json', (r) => r.fulfill({ json: { cliente: 'x', dominio: 'ejemplo.invalid', redireccion: 'x', version_java: '26.2' } }));
  const equipos = ['creeper', 'enderman', 'zombie', 'skeleton'];
  const dir = (eq) => ({ java: `${eq}.${dominio}`, bedrock: `play.${eq}.${dominio} (19132)`,
    mapa: `https://mapa.${eq}.${dominio}`, grafana: `https://grafana.${eq}.${dominio}` });
  await pagina.route('**/api/estado', (r) => r.fulfill({ json: {
    lista: equipos.map((nombre, posicion) => ({ nombre, posicion, activo: true, cluster: 'ACTIVE', direcciones: dir(nombre) })),
    equipos, catalogo: [], registros: {}, estado: { equipos: {} }, trabajos: [],
    validador: { activo: true, ultimo: ahora - 9 },
    secuencia: { activa: true, inicio: ahora - 6180 },
    canales: Object.fromEntries(equipos.map((eq, i) => [eq, { abiertos: i % 2 ? [] : ['No entra nadie'], del_cliente: 6 + i, del_equipo: 4 + i, pedido_pendiente: i === 2 }])),
  } }));
  await pagina.goto(`${base}/infra/panel/sitio/organizacion.html`, { waitUntil: 'load' });
  await pagina.waitForSelector('#equipos tr:nth-child(5)');
  await esperarRecursos(pagina);
  await traducir(pagina);
  await pagina.screenshot({ path: archivo });
  await pagina.close();
}

async function recursoTablero(archivo) {
  const { pagina, hasta } = await abrirTablero();
  await hasta(1200);
  await adelantar(pagina, 1200);
  await traducir(pagina);
  await pagina.screenshot({ path: archivo });
  await pagina.close();
}

async function recursoDiapo(archivo, n) {
  const pagina = await navegador.newPage({ viewport: { width: 1920, height: 1080 } });
  await pagina.goto(`${base}/presentacion/index.html#/${n}`, { waitUntil: 'load' });
  await esperarRecursos(pagina);
  await pagina.waitForTimeout(1200);   // transición de reveal.js
  await traducir(pagina);
  await pagina.screenshot({ path: archivo });
  await pagina.close();
}

const RECURSOS = { panel: recursoPanel, tablero: recursoTablero, 'diapo-juega': (a) => recursoDiapo(a, 3),
  // El tablero animado, 5 s sin que nadie resuelva, para insertarlo en otra escena (armar.py, "insertos").
  'tablero-vivo': (a) => tablero({ dur: 5, resolver: false }, a.replace(/\.png$/, '.mp4')) };

try {
  if (!pedidas.length) {
    for (const r of guion.recursos || []) {
      await RECURSOS[r](join(salida, 'recursos', `${r}.png`));
      console.log(`recurso: recursos/${r}.png`);
    }
  }
  for (const e of guion.escenas) {
    if (pedidas.length && !pedidas.includes(e.id)) continue;
    const t = Date.now();
    const hechos = e.tablero ? [await tablero(e), await escenaHtml(e)] : [await escenaHtml(e)];
    console.log(`${e.id}: ${hechos.map((h) => h.replace(salida + '/', '')).join(', ')} (${((Date.now() - t) / 1000).toFixed(1)} s)`);
  }
  if (process.env.PENDIENTES && pendientes.size) console.log('sin traducir:\n' + [...pendientes].map((t) => '  ' + JSON.stringify(t)).join('\n'));
} finally {
  await navegador.close();
  servidor.close();
}
