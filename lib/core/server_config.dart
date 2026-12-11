
class ServerConfig {
  // URL du backend Next.js : le serveur dédié au backend, api.alanya.cloud
  // (05/12/2026). alanyavox.com reste le site web et les liens publics
  // (profils, QR, pages légales) ; l'application ne passe plus par lui.
  // On force l'URL de production même en Debug pour tester sur de vrais téléphones.
  static const String apiBase = String.fromEnvironment(
    'API_URL',
    defaultValue: "https://api.alanya.cloud",
  );

  // URL du serveur WebSocket — exposé par Nginx sur le serveur backend au chemin /ws
  // (proxy vers alanya-ws sur localhost:3001).
  //
  // Bascule possible pour un test :
  //   --dart-define=WS_URL=wss://alanya-ws.d-bria00.workers.dev
  static const String wsBase = String.fromEnvironment(
    'WS_URL',
    defaultValue: "wss://api.alanya.cloud/ws",
  );
}
