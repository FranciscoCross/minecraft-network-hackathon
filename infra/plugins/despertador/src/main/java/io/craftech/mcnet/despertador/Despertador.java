package io.craftech.mcnet.despertador;

import com.google.inject.Inject;
import com.velocitypowered.api.event.Subscribe;
import com.velocitypowered.api.event.player.KickedFromServerEvent;
import com.velocitypowered.api.event.player.ServerPreConnectEvent;
import com.velocitypowered.api.event.proxy.ProxyInitializeEvent;
import com.velocitypowered.api.plugin.Plugin;
import com.velocitypowered.api.proxy.Player;
import com.velocitypowered.api.proxy.ProxyServer;
import com.velocitypowered.api.proxy.server.PingOptions;
import com.velocitypowered.api.proxy.server.RegisteredServer;
import com.velocitypowered.api.proxy.server.ServerPing;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.format.NamedTextColor;
import net.kyori.adventure.title.Title;
import org.slf4j.Logger;

/**
 * Duerme los mundos sin jugadores (StatefulSet a 0: Auto Mode saca el nodo vacío) y los despierta cuando alguien
 * los pide: el jugador espera en el lobby con un cartel y entra solo cuando el mundo responde. También cubre un
 * mundo que se está recuperando (por ejemplo, de una interrupción spot).
 *
 * <p>Con dos réplicas del proxy, cada una decide sola: los jugadores se cuentan con el ping al servidor (los de
 * todas las réplicas) y escalar es idempotente.
 *
 * <p>Configuración (variables de entorno): DESPERTADOR_INACTIVIDAD_MINUTOS (15), DESPERTADOR_ESPERA_MAXIMA_MINUTOS
 * (8), DESPERTADOR_NO_DUERMEN (prefijos separados por comas; "lobby") y DESPERTADOR_NOMBRES
 * ("minijuego=Parkour,pvp=PvP": cómo se muestra cada mundo).
 */
@Plugin(
    id = "despertador",
    name = "Despertador",
    version = "1.0.0",
    description = "Duerme los mundos sin jugadores y los despierta cuando alguien los pide",
    authors = {"Craftech"})
public final class Despertador {
  private static final Duration CADA = Duration.ofSeconds(10);
  private static final PingOptions PING = PingOptions.builder().timeout(Duration.ofSeconds(3)).build();
  /** Cuánto se espera para volver a mirar un mundo antes de dormirlo. */
  private static final Duration CONFIRMACION = Duration.ofSeconds(5);

  private final ProxyServer proxy;
  private final Logger log;
  private final Duration inactividad;
  private final Duration esperaMaxima;
  private final List<String> noDuermen;
  private final Map<String, String> nombres = new HashMap<>();
  private Kubernetes k8s;

  /** Resultado del último ping a cada mundo. */
  private final Map<String, Boolean> responde = new ConcurrentHashMap<>();
  /** Desde cuándo cada mundo está sin jugadores. */
  private final Map<String, Instant> vacioDesde = new ConcurrentHashMap<>();
  /** Mundos que se están despertando, y desde cuándo. */
  private final Map<String, Instant> despertando = new ConcurrentHashMap<>();
  /** Jugadores que esperan cada mundo. */
  private final Map<String, Set<UUID>> esperando = new ConcurrentHashMap<>();
  /** Mundos que cumplieron la inactividad y se vuelven a mirar antes de dormirlos. */
  private final Set<String> confirmando = ConcurrentHashMap.newKeySet();

  @Inject
  public Despertador(ProxyServer proxy, Logger log) {
    this.proxy = proxy;
    this.log = log;
    this.inactividad = Duration.ofMinutes(entero("DESPERTADOR_INACTIVIDAD_MINUTOS", 15));
    this.esperaMaxima = Duration.ofMinutes(entero("DESPERTADOR_ESPERA_MAXIMA_MINUTOS", 8));
    this.noDuermen = lista(System.getenv().getOrDefault("DESPERTADOR_NO_DUERMEN", "lobby"));
    for (String par : lista(System.getenv().getOrDefault("DESPERTADOR_NOMBRES", ""))) {
      String[] kv = par.split("=", 2);
      if (kv.length == 2) {
        nombres.put(kv[0].trim(), kv[1].trim());
      }
    }
  }

  @Subscribe
  public void alIniciar(ProxyInitializeEvent evento) {
    try {
      k8s = new Kubernetes();
    } catch (Exception e) {
      log.error("Sin acceso a la API de Kubernetes: el despertador queda apagado", e);
      return;
    }
    proxy.getScheduler().buildTask(this, this::revisar).delay(CADA).repeat(CADA).schedule();
    log.info("Despertador: los mundos sin jugadores duermen a los {} min (no duermen: {})",
        inactividad.toMinutes(), noDuermen);
  }

  /** Antes de pasar a un mundo: si está dormido o no responde, el jugador espera en donde está. */
  @Subscribe
  public void alElegirMundo(ServerPreConnectEvent evento) {
    Optional<RegisteredServer> destino = evento.getResult().getServer();
    // Al entrar a la red el jugador va al lobby (que no duerme): solo se intercepta el paso entre mundos.
    if (k8s == null || destino.isEmpty() || evento.getPlayer().getCurrentServer().isEmpty()) {
      return;
    }
    String mundo = destino.get().getServerInfo().getName();
    if (duerme(mundo) && (despertando.containsKey(mundo) || Boolean.FALSE.equals(responde.get(mundo)))) {
      evento.setResult(ServerPreConnectEvent.ServerResult.denied());
      esperar(evento.getPlayer(), mundo);
    }
  }

  /** Si la conexión al mundo falla (sin un motivo del servidor), se trata igual: esperar y despertar. */
  @Subscribe
  public void alFallarConexion(KickedFromServerEvent evento) {
    String mundo = evento.getServer().getServerInfo().getName();
    if (k8s == null || !duerme(mundo) || !evento.kickedDuringServerConnect()
        || evento.getServerKickReason().isPresent() || evento.getPlayer().getCurrentServer().isEmpty()) {
      return;
    }
    responde.put(mundo, false);
    evento.setResult(KickedFromServerEvent.Notify.create(
        Component.text(mostrar(mundo) + " no responde: lo estamos levantando.", NamedTextColor.GOLD)));
    esperar(evento.getPlayer(), mundo);
  }

  private void esperar(Player jugador, String mundo) {
    esperando.computeIfAbsent(mundo, k -> ConcurrentHashMap.newKeySet()).add(jugador.getUniqueId());
    jugador.showTitle(Title.title(
        Component.text("Levantando " + mostrar(mundo), NamedTextColor.GOLD),
        Component.text("Te pasamos en cuanto esté listo (1 a 2 minutos)", NamedTextColor.GRAY)));
    despertar(mundo);
  }

  /** Pone el StatefulSet en 1. Si ya se está despertando, no hace nada. */
  private void despertar(String mundo) {
    if (despertando.putIfAbsent(mundo, Instant.now()) != null) {
      return;
    }
    log.info("Despertando {}", mundo);
    escalar(mundo, 1);
  }

  /** Cada 10 s: ping a cada mundo que duerme; pasa a los que esperan, avisa y cuenta la inactividad. */
  private void revisar() {
    for (RegisteredServer servidor : proxy.getAllServers()) {
      String mundo = servidor.getServerInfo().getName();
      if (!duerme(mundo)) {
        continue;
      }
      servidor.ping(PING).whenComplete((ping, error) -> {
        boolean ok = error == null && ping != null;
        responde.put(mundo, ok);
        if (ok) {
          listo(servidor, mundo);
          contarInactividad(servidor, mundo, ping);
        } else {
          vacioDesde.remove(mundo);
          seguirEsperando(mundo);
        }
      });
    }
  }

  private void listo(RegisteredServer servidor, String mundo) {
    Instant desde = despertando.remove(mundo);
    if (desde != null) {
      log.info("{} despierto en {} s", mundo, Duration.between(desde, Instant.now()).toSeconds());
    }
    Set<UUID> jugadores = esperando.remove(mundo);
    if (jugadores == null) {
      return;
    }
    for (UUID id : jugadores) {
      proxy.getPlayer(id).ifPresent(jugador -> {
        boolean yaEsta = jugador.getCurrentServer()
            .map(c -> c.getServerInfo().getName().equals(mundo)).orElse(false);
        if (!yaEsta) {
          jugador.sendMessage(Component.text(mostrar(mundo) + " está listo: entrando…", NamedTextColor.GREEN));
          jugador.createConnectionRequest(servidor).fireAndForget();
        }
      });
    }
  }

  private void seguirEsperando(String mundo) {
    Set<UUID> jugadores = esperando.get(mundo);
    if (jugadores == null) {
      return;
    }
    jugadores.removeIf(id -> proxy.getPlayer(id).isEmpty());
    if (jugadores.isEmpty()) {
      esperando.remove(mundo);
      return;
    }
    // Por si lo durmió otra réplica del proxy o se cayó: si ya se está despertando, no hace nada.
    despertar(mundo);
    long segundos = Duration.between(despertando.getOrDefault(mundo, Instant.now()), Instant.now()).toSeconds();
    if (segundos > esperaMaxima.toSeconds()) {
      esperando.remove(mundo);
      despertando.remove(mundo);
      log.warn("{} no respondió en {} min", mundo, esperaMaxima.toMinutes());
      avisar(jugadores, Component.text("No se pudo levantar " + mostrar(mundo)
          + ". Prueba de nuevo en un rato o avisa a la organización.", NamedTextColor.RED));
      return;
    }
    for (UUID id : jugadores) {
      proxy.getPlayer(id).ifPresent(jugador -> jugador.sendActionBar(
          Component.text("Levantando " + mostrar(mundo) + "… " + segundos + " s", NamedTextColor.GOLD)));
    }
  }

  /** Jugadores en el mundo según el ping (los de todas las réplicas) o conectados por esta réplica, o esperándolo. */
  private boolean conJugadores(RegisteredServer servidor, String mundo, ServerPing ping) {
    int jugadores = ping.getPlayers().map(ServerPing.Players::getOnline).orElse(0);
    return jugadores > 0 || !servidor.getPlayersConnected().isEmpty() || esperando.containsKey(mundo);
  }

  private void contarInactividad(RegisteredServer servidor, String mundo, ServerPing ping) {
    if (conJugadores(servidor, mundo, ping)) {
      vacioDesde.remove(mundo);
      return;
    }
    Instant desde = vacioDesde.computeIfAbsent(mundo, k -> Instant.now());
    if (Duration.between(desde, Instant.now()).compareTo(inactividad) < 0 || !confirmando.add(mundo)) {
      return;
    }
    // Segunda mirada unos segundos después, justo antes de dormirlo: quien entra por la otra réplica del proxy todavía
    // no figura en el ping mientras se conecta. Sin esto, en k3d (14/10/2026) un jugador recién llegado al minijuego
    // quedó afuera con "Server closed" porque la otra réplica lo durmió en ese momento.
    proxy.getScheduler().buildTask(this, () -> servidor.ping(PING).whenComplete((otro, error) -> {
      confirmando.remove(mundo);
      vacioDesde.remove(mundo);
      if (error != null || otro == null || conJugadores(servidor, mundo, otro)) {
        return;
      }
      responde.put(mundo, false);
      log.info("{} lleva {} min sin jugadores: a dormir", mundo, inactividad.toMinutes());
      escalar(mundo, 0);
    })).delay(CONFIRMACION).schedule();
  }

  /** La llamada a Kubernetes bloquea: fuera del hilo de red de Velocity. */
  private void escalar(String mundo, int replicas) {
    CompletableFuture.runAsync(() -> {
      try {
        k8s.escalar(mundo, replicas);
      } catch (Exception e) {
        log.error("No se pudo escalar {} a {}", mundo, replicas, e);
        if (replicas > 0) {
          despertando.remove(mundo);
        }
      }
    });
  }

  private void avisar(Set<UUID> jugadores, Component mensaje) {
    for (UUID id : jugadores) {
      proxy.getPlayer(id).ifPresent(jugador -> jugador.sendMessage(mensaje));
    }
  }

  private boolean duerme(String mundo) {
    return noDuermen.stream().noneMatch(mundo::startsWith);
  }

  private String mostrar(String mundo) {
    return nombres.getOrDefault(mundo, mundo.isEmpty() ? mundo : Character.toUpperCase(mundo.charAt(0)) + mundo.substring(1));
  }

  private static List<String> lista(String valor) {
    return Arrays.stream(valor.split(",")).map(String::trim).filter(s -> !s.isEmpty()).toList();
  }

  private static int entero(String variable, int porDefecto) {
    try {
      return Integer.parseInt(System.getenv().getOrDefault(variable, String.valueOf(porDefecto)).trim());
    } catch (NumberFormatException e) {
      return porDefecto;
    }
  }
}
