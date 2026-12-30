package io.craftech.mcnet.despertador;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.cert.CertificateFactory;
import java.time.Duration;
import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManagerFactory;

/**
 * Lo mínimo de la API de Kubernetes que hace falta: cambiar las réplicas de un StatefulSet, con la cuenta de
 * servicio del pod (token y CA montados por Kubernetes). Sin bibliotecas: el jar entra en un ConfigMap.
 */
final class Kubernetes {
  private static final Path CUENTA = Path.of("/var/run/secrets/kubernetes.io/serviceaccount");

  private final HttpClient http;
  private final String base;
  private final String namespace;

  Kubernetes() throws Exception {
    KeyStore confianza = KeyStore.getInstance(KeyStore.getDefaultType());
    confianza.load(null, null);
    byte[] ca = Files.readAllBytes(CUENTA.resolve("ca.crt"));
    confianza.setCertificateEntry("kubernetes",
        CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(ca)));
    TrustManagerFactory tmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
    tmf.init(confianza);
    SSLContext tls = SSLContext.getInstance("TLS");
    tls.init(null, tmf.getTrustManagers(), null);

    this.http = HttpClient.newBuilder().sslContext(tls).connectTimeout(Duration.ofSeconds(5)).build();
    this.base = "https://" + System.getenv().getOrDefault("KUBERNETES_SERVICE_HOST", "kubernetes.default.svc")
        + ":" + System.getenv().getOrDefault("KUBERNETES_SERVICE_PORT", "443");
    this.namespace = Files.readString(CUENTA.resolve("namespace")).trim();
  }

  /** Pone las réplicas del StatefulSet (el nombre del servidor en Velocity es el del StatefulSet). */
  void escalar(String statefulset, int replicas) throws IOException, InterruptedException {
    // El token se lee en cada llamada: Kubernetes lo renueva (proyectado, vence en ~1 h).
    String token = Files.readString(CUENTA.resolve("token")).trim();
    HttpRequest pedido = HttpRequest.newBuilder()
        .uri(URI.create(base + "/apis/apps/v1/namespaces/" + namespace + "/statefulsets/" + statefulset + "/scale"))
        .timeout(Duration.ofSeconds(10))
        .header("Authorization", "Bearer " + token)
        .header("Content-Type", "application/merge-patch+json")
        .method("PATCH", HttpRequest.BodyPublishers.ofString("{\"spec\":{\"replicas\":" + replicas + "}}"))
        .build();
    HttpResponse<String> respuesta = http.send(pedido, HttpResponse.BodyHandlers.ofString());
    if (respuesta.statusCode() / 100 != 2) {
      throw new IOException("Kubernetes respondió " + respuesta.statusCode() + " al escalar " + statefulset
          + " a " + replicas + ": " + respuesta.body());
    }
  }
}
