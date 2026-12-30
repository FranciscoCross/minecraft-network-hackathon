// Sprites de los banners del evento (adaptados de tools/banners/banner.html): bloques isométricos, el servidor en
// llamas, el bicho, el pico, la lupa y los corazones. Cada <svg class="deco" data-deco="<nombre>"> del deck se dibuja
// con la escena de ese nombre (ESCENAS, abajo), en su propio viewBox.
"use strict";
(() => {
	const NS = "http://www.w3.org/2000/svg";
	function el(tag, a, p) { const e = document.createElementNS(NS, tag); for (const k in a) e.setAttribute(k, a[k]); p.appendChild(e); return e; }
	function rng(seed) { let s = (seed * 2654435761) >>> 0 || 1; return () => { s ^= s << 13; s >>>= 0; s ^= s >>> 17; s ^= s << 5; s >>>= 0; return (s % 100000) / 100000; }; }
	const pick = (a, r) => a[Math.floor(r() * a.length)];
	function shade(h, f) { const n = parseInt(h.slice(1), 16); let r = n >> 16, g = (n >> 8) & 255, b = n & 255; r = Math.round(r * f); g = Math.round(g * f); b = Math.round(b * f); return "#" + ((1 << 24) | (Math.min(r, 255) << 16) | (Math.min(g, 255) << 8) | Math.min(b, 255)).toString(16).slice(1); }
	const G = ["#5fae3a", "#6cbf43", "#4f9a30", "#77c94c", "#58a636"], D = ["#8b5a3c", "#7a4e33", "#966646", "#6e452d", "#85573a"], S = ["#8a8f98", "#7b8089", "#9aa0a8", "#6e737c", "#858a93"];
	const MAT = {
		grass: { top: (i, j, r) => pick(G, r), side: (i, j, r) => (j < 1 || (j < 2 && r() < 0.65) || (j < 3 && r() < 0.2)) ? pick(G, r) : pick(D, r) },
		ore: { top: (i, j, r) => r() < 0.14 ? "#5eead4" : pick(S, r), side: (i, j, r) => ((i * 3 + j * 5) % 11 < 2) ? "#5eead4" : pick(S, r) },
		server: { top: (i, j, r) => pick(["#3a4458", "#343d50", "#404b60"], r), side: (i, j, r, f) => { if (j % 2 == 1 && i == 1) return f == "L" ? "#4ade80" : "#22d3ee"; if (j % 2 == 1 && i >= 3 && i <= 6) return "#1b2230"; return pick(["#2b3445", "#2f394b", "#273041"], r); } },
		broken: { top: (i, j, r) => ([[2, 3], [3, 3], [3, 4], [4, 5], [5, 5], [5, 6]].some((p) => p[0] == i && p[1] == j)) ? "#0b0f17" : pick(["#3a4458", "#343d50"], r), side: (i, j, r, f) => { const crack = f == "R" ? [[2, 0], [2, 1], [3, 2], [3, 3], [4, 4], [5, 4], [5, 5], [6, 6], [6, 7]] : [[5, 0], [5, 1], [4, 2], [4, 3], [3, 4]]; if (crack.some((p) => p[0] == i && p[1] == j)) return "#0b0f17"; if (j % 2 == 1 && i == 1) return "#ef4444"; if (j % 2 == 1 && i >= 3 && i <= 6) return "#1b2230"; return pick(["#2b3445", "#2f394b", "#273041"], r); } },
	};
	function cube(svg, cx, cy, s, mat, seed) {
		const N = 8, g = el("g", {}, svg), R = rng(seed), m = MAT[mat], q = s / N, h = s / (2 * N);
		const poly = (pts, c) => el("polygon", { points: pts.map((p) => p.join(",")).join(" "), fill: c, stroke: c, "stroke-width": 0.6 }, g);
		for (let i = 0; i < N; i++) for (let j = 0; j < N; j++) { const x = cx + (i - j) * q, y = cy + (i + j) * h; poly([[x, y], [x + q, y + h], [x, y + 2 * h], [x - q, y + h]], m.top(i, j, R, "T")); }
		for (let i = 0; i < N; i++) for (let j = 0; j < N; j++) { const x = cx - s + i * q, y = cy + s / 2 + i * h + j * q; poly([[x, y], [x + q, y + h], [x + q, y + h + q], [x, y + q]], shade(m.side(i, j, R, "L"), 0.82)); }
		for (let i = 0; i < N; i++) for (let j = 0; j < N; j++) { const x = cx + i * q, y = cy + s - i * h + j * q; poly([[x, y], [x + q, y - h], [x + q, y - h + q], [x, y + q]], shade(m.side(i, j, R, "R"), 0.64)); }
		el("polygon", { points: `${cx},${cy} ${cx + s},${cy + s / 2} ${cx + s},${cy + 1.5 * s} ${cx},${cy + 2 * s} ${cx - s},${cy + 1.5 * s} ${cx - s},${cy + s / 2}`, fill: "none", stroke: "#0f1d4a", "stroke-width": 3, "stroke-linejoin": "round", opacity: 0.55 }, g);
	}
	function shadow(svg, cx, cy, s) { el("ellipse", { cx, cy: cy + 2 * s + 8, rx: s * 1.05, ry: s * 0.32, fill: "#0f2a80", opacity: 0.28 }, svg); }
	function fire(svg, cx, cy, s, maxH, seed) {
		const R = rng(seed), px = 10, g = el("g", { "shape-rendering": "crispEdges" }, svg), cols = Math.round(2 * s * 0.95 / px);
		for (let c = 0; c < cols; c++) {
			const x = cx - s * 0.95 + c * px, t = (c + 0.5) / cols, bell = Math.sin(Math.PI * t), dx = Math.abs(x + px / 2 - cx), base = cy + s / 2 + (s / 2 - dx / 2) * 0.7;
			const h = Math.max(2, Math.round((maxH * (0.25 + 0.75 * bell * bell)) * (0.7 + R() * 0.45) / px));
			for (let k = 0; k < h; k++) { const r = k / h; let col = r > 0.78 ? "#dc2626" : r > 0.5 ? "#f97316" : r > 0.22 ? "#fbbf24" : "#fde68a"; if (bell < 0.35 && r > 0.5) col = "#dc2626"; el("rect", { x, y: base - (k + 1) * px, width: px + 0.4, height: px + 0.4, fill: col }, g); }
		}
	}
	function sprite(svg, x, y, px, rows, pal) { const g = el("g", { "shape-rendering": "crispEdges" }, svg); rows.forEach((row, j) => [...row].forEach((ch, i) => { if (pal[ch]) el("rect", { x: x + i * px, y: y + j * px, width: px + 0.3, height: px + 0.3, fill: pal[ch] }, g); })); }
	function cells(w, h, fn) { const rows = []; for (let j = 0; j < h; j++) { let s = ""; for (let i = 0; i < w; i++) s += fn(i, j) || "."; rows.push(s); } return rows; }
	const PICK = (() => { const outer = [[2, 2], [3, 1], [4, 1], [5, 1], [6, 1], [7, 1], [8, 1], [9, 2], [10, 2], [10, 3], [11, 3], [11, 4], [12, 5], [12, 6], [12, 7], [12, 8], [12, 9], [12, 10], [11, 11]]; const inner = [[3, 2], [4, 2], [5, 2], [6, 2], [7, 2], [8, 2], [9, 3], [10, 4], [11, 5], [11, 6], [11, 7], [11, 8], [11, 9], [11, 10]]; const m = {}; for (let t = 0; t < 8; t++) { m[(1 + t) + "," + (12 - t)] = "b"; if (t < 7) m[(2 + t) + "," + (12 - t)] = "d"; } outer.forEach((p) => (m[p] = "c")); inner.forEach((p) => (m[p] = "w")); m["9,4"] = "b"; m["10,3"] = "w"; return cells(14, 14, (i, j) => m[i + "," + j]); })();
	const PICKPAL = { c: "#7dd3fc", w: "#e0f2fe", b: "#a16207", d: "#713f12" };
	const MAG = cells(14, 14, (i, j) => { const d = Math.hypot(i - 5, j - 5); if (d < 2.2 && i < 5 && j < 5) return "w"; if (d < 3.6) return "c"; if (d < 4.9) return "K"; for (let t = 0; t < 4; t++) { if ((i == 8 + t || i == 9 + t) && (j == 8 + t || j == 9 + t) && Math.abs(i - j) <= 1) return "b"; } });
	const MAGPAL = { K: "#0f172a", c: "#bae6fd", w: "#ffffff", b: "#92400e" };
	const BUG = ["K.......K", ".K.....K.", "..KKKKK..", ".KRRKRRK.", "KKRWKRRKK", ".KRRKRRK.", "KKRRKRRKK", ".KKRKRKK.", "K..KKK..K"];
	const BUGPAL = { K: "#111827", R: "#ef4444", W: "#fecaca" };
	const HEART = [".RR.RR.", "RWRRRRR", "RRRRRRR", ".RRRRR.", "..RRR..", "...R..."];

	const ESCENAS = {
		// La red de bloques con un servidor en llamas (banner "¿Estamos listos?"). viewBox 0 0 700 760.
		red(svg) {
			const s = 62, o = [-900, -90], N = { a: [1030, 150, "server", 3], b: [1345, 135, "grass", 7], c: [1190, 355, "server", 9], d: [1450, 400, "broken", 4], e: [1010, 545, "ore", 11], f: [1300, 600, "grass", 2] };
			const C = (k) => [N[k][0] + o[0], N[k][1] + s + o[1]];
			const link = (p, q, mala) => { const [x1, y1] = C(p), [x2, y2] = C(q); el("line", { x1, y1, x2, y2, stroke: mala ? "#fca5a5" : "#e6efff", "stroke-width": 7, "stroke-dasharray": "14 12", opacity: 0.88 }, svg); return [x1, y1, x2, y2]; };
			for (const [p, q] of [["a", "c"], ["b", "c"], ["e", "c"], ["e", "f"]]) link(p, q);
			const [x1, y1, x2, y2] = link("c", "d", true), mx = (x1 + x2) / 2, my = (y1 + y2) / 2;
			link("b", "d", true); link("d", "f", true);
			el("circle", { cx: mx, cy: my, r: 26, fill: "#ef4444", stroke: "#7f1d1d", "stroke-width": 4 }, svg);
			el("path", { d: `M${mx - 10} ${my - 10}L${mx + 10} ${my + 10}M${mx + 10} ${my - 10}L${mx - 10} ${my + 10}`, stroke: "#fff", "stroke-width": 6, "stroke-linecap": "round" }, svg);
			for (const k in N) shadow(svg, N[k][0] + o[0], N[k][1] + o[1], s);
			for (const k of ["a", "b", "c", "e", "f", "d"]) cube(svg, N[k][0] + o[0], N[k][1] + o[1], s, N[k][2], N[k][3]);
			fire(svg, 1450 + o[0], 400 + o[1], 62, 150, 7);
			sprite(svg, 1335 + o[0], 470 + o[1], 7, MAG, MAGPAL);
		},
		bicho(svg) { sprite(svg, 0, 0, 8, BUG, BUGPAL); },          // viewBox 0 0 72 72
		pico(svg) { sprite(svg, 0, 0, 8, PICK, PICKPAL); },         // viewBox 0 0 112 112
		lupa(svg) { sprite(svg, 0, 0, 8, MAG, MAGPAL); },           // viewBox 0 0 112 112
		pasto(svg) { shadow(svg, 62, 0, 50); cube(svg, 62, 0, 50, "grass", 21); },          // viewBox 0 0 124 120
		servidor(svg) { shadow(svg, 62, 0, 50); cube(svg, 62, 0, 50, "server", 9); },      // viewBox 0 0 124 120
		roto(svg) { shadow(svg, 62, 60, 50); cube(svg, 62, 60, 50, "broken", 4); fire(svg, 62, 60, 50, 110, 7); }, // viewBox 0 0 124 180
		// La barra de vida del tablero: 10 corazones, uno por problema, 3 resueltos. viewBox 0 0 610 42
		vidas(svg) { for (let i = 0; i < 10; i++) sprite(svg, i * 62, 0, 7, HEART, { R: i < 3 ? "#ef4444" : "#1e3a8a", W: i < 3 ? "#fecaca" : "#1e3a8a" }); },
	};
	for (const svg of document.querySelectorAll("svg.deco[data-deco]")) {
		const escena = ESCENAS[svg.dataset.deco];
		if (escena) escena(svg);
	}
})();
