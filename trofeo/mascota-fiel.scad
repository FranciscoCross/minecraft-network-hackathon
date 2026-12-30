// La mascota de Craftech fiel al logo (assets/logo/mascota.png): cubo con aristas redondeadas y contorno azul oscuro,
// el ojo de tres aros (azul oscuro, blanco y coral), brazos segmentados que salen de los costados y se curvan hacia
// arriba, y pinzas en forma de "C" abiertas hacia arriba. Medidas en mm; el cubo mide 40 mm.
//
// color_sel elige un solo color para exportar su STL (turquesa, azul, blanco o coral). La mano derecha deja la
// abertura de la pinza libre para el objeto que sostiene (diamante, espada o pico).

color_sel = "";
$fn = 40;

TURQUESA = "#409cc1";   // Turquesa (Grilon)
AZUL = "#1c3f73";       // contorno: Cosmos (Gst3D PLA+) o Negro
BLANCO = "#f4f4f0";
CORAL = "#ff7800";      // Naranja (3N3)

L = 40;        // lado del cubo
R = 3.5;       // radio de las aristas
BORDE = 0.6;   // cuánto sobresale el contorno azul de las aristas

module pinta(c) { if (color_sel == "" || color_sel == c) color(c == "turquesa" ? TURQUESA : c == "azul" ? AZUL : c == "blanco" ? BLANCO : CORAL) children(); }

// Cubo redondeado, apoyado en z = 0 y centrado en x e y.
module cuerpo() {
  translate([-L / 2 + R, -L / 2 + R, R]) minkowski() { cube(L - 2 * R); sphere(R); }
}

// El contorno: un tubo azul sobre cada una de las 12 aristas y una esfera en cada vértice.
module aristas() {
  a = L / 2 - R;
  for (sx = [-1, 1], sy = [-1, 1]) translate([sx * a, sy * a, R]) cylinder(r = R + BORDE, h = L - 2 * R);
  for (sx = [-1, 1], sz = [R, L - R]) translate([sx * a, -a, sz]) rotate([-90, 0, 0]) cylinder(r = R + BORDE, h = 2 * a);
  for (sy = [-1, 1], sz = [R, L - R]) translate([-a, sy * a, sz]) rotate([0, 90, 0]) cylinder(r = R + BORDE, h = 2 * a);
  for (sx = [-1, 1], sy = [-1, 1], sz = [R, L - R]) translate([sx * a, sy * a, sz]) sphere(R + BORDE);
}

// El ojo, en la cara de adelante (-y), un poco hacia arriba como en el logo: aros en relieve de 0,8 mm cada uno.
module ojo(capa) {
  translate([2, -L / 2, L * 0.56]) rotate([90, 0, 0]) {
    if (capa == "azul") cylinder(r = 11, h = 0.8);
    if (capa == "blanco") translate([0, 0, 0.8]) cylinder(r = 9.4, h = 0.8);
    if (capa == "coral") translate([0, 0, 1.6]) cylinder(r = 6.4, h = 0.8);
  }
}

// Brazo: segmentos turquesa (cápsulas) separados por anillos azules, a lo largo de una curva en el plano xz.
// lado: -1 izquierda, 1 derecha. Sale del costado a la altura z0, avanza, se curva y sube hasta la pinza.
function camino(lado, z0, afuera, radio, subida) =
  concat(
    [[lado * (L / 2 - 2), 0, z0]],
    [for (t = [0 : 30 : 90]) [lado * (L / 2 - 2 + afuera + radio * sin(t)), 0, z0 + radio - radio * cos(t)]],
    [[lado * (L / 2 - 2 + afuera + radio), 0, z0 + radio + subida]]);

module brazo(lado, z0, afuera, radio, subida, capa) {
  p = camino(lado, z0, afuera, radio, subida);
  // Alma azul continua y, encima, discos turquesa cada 4,6 mm: entre disco y disco asoma el azul (las ranuras del logo).
  if (capa == "azul") for (i = [0 : len(p) - 2]) hull() { translate(p[i]) sphere(3.7); translate(p[i + 1]) sphere(3.7); }
  if (capa == "turquesa") for (i = [0 : len(p) - 2]) {
    d = p[i + 1] - p[i];
    n = max(1, round(norm(d) / 4.6));
    for (k = [0 : n - 1]) translate(p[i] + d * (k + 0.5) / n) rotate([0, atan2(d[0], d[2]), 0]) scale([1, 1, 0.62]) sphere(4.9);
  }
  // La pinza: un anillo en "C" abierto hacia arriba, en el plano de la cara de adelante.
  tope = p[len(p) - 1];
  if (capa == "turquesa") translate(tope + [0, 0, 8]) rotate([90, 0, 0]) rotate([0, 0, 90 + 32])
    rotate_extrude(angle = 296) translate([8, 0]) circle(r = 3.4);
}

module mascota_fiel() {
  difference() {
    union() {
      pinta("turquesa") { cuerpo(); brazo(-1, 21, 6, 10, 16, "turquesa"); brazo(1, 25, 6, 10, 16, "turquesa"); }
      pinta("azul") { aristas(); ojo("azul"); brazo(-1, 21, 6, 10, 16, "azul"); brazo(1, 25, 6, 10, 16, "azul"); }
      pinta("blanco") ojo("blanco");
      pinta("coral") ojo("coral");
    }
    // Agujero para el tetón de la base (cilíndrico: la mascota se puede girar al pegarla).
    translate([0, 0, -0.01]) cylinder(d = 10.6, h = 6.3);
  }
}

mascota_fiel();
