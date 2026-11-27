// HoT Sync -- where the app signs in and which PrivateNexus it talks to. One installation per build for now (phase 0);
// a "connect to server" screen comes when other PN installations use the app.
class AppConfig {
  static const String pnBaseUrl = 'https://app.privatenexus.net';
  static const String issuer = 'https://auth.house-of-trae.com/realms/privatenexus';
  static const String clientId = 'hot-sync';
  static const String redirectUrl = 'net.privatenexus.hotsync:/oauthredirect';
  // offline_access: a 30-day idle offline session, so the phone stays signed in; PN also requires a registered device.
  static const List<String> scopes = ['openid', 'profile', 'email', 'offline_access'];
}
