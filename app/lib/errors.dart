/// A request to the team server failed. Screens catch this one type; they never talk to the server directly.
class ApiException implements Exception {
  ApiException(this.status, this.message, {this.code});
  final int status;
  final String message;

  /// The server's reason code when it gave one: "version_conflict" (409, another phone changed the row
  /// first) or "update_required" (426, this app is older than the team server accepts).
  final String? code;
  bool get conflict => code == 'version_conflict';
  bool get updateRequired => status == 426;

  /// The server could not be reached at all (no network, wrong address, server down).
  bool get offline => status == 0;
  @override
  String toString() => message;
}
