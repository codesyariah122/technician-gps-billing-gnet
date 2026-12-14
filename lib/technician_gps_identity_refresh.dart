import 'dart:async';

import 'technician_gps_api.dart';
import 'technician_gps_identity.dart';

Future<void> refreshTechnicianGpsIdentity({
  required Future<Map<String, dynamic>> Function() loadStatus,
  required FutureOr<void> Function(TechnicianGpsIdentity identity)
  applyIdentity,
  FutureOr<void> Function(TechnicianGpsIdentity identity)? onSiteUnassigned,
  required void Function(TechnicianGpsIdentityException error) onMalformed,
  required Future<void> Function(TechnicianGpsApiException error)
  onAuthorizationLost,
  required void Function(Object error) onFailure,
  bool Function()? isCurrent,
  bool Function()? isLatest,
}) async {
  final stillCurrent = isCurrent ?? () => true;
  final stillLatest = isLatest ?? () => true;
  final stillApplicable = () => stillCurrent() && stillLatest();
  try {
    final response = await loadStatus();
    if (!stillApplicable()) return;
    final identity = TechnicianGpsIdentity.fromJson(response);
    if (!stillApplicable()) return;
    await applyIdentity(identity);
    if (!stillApplicable()) return;
    if (identity.hasSiteContext && identity.site == null) {
      await onSiteUnassigned?.call(identity);
    }
  } on TechnicianGpsApiException catch (error) {
    if (!stillCurrent()) return;
    if (error.statusCode == 401 || error.statusCode == 403) {
      // A current-session auth failure is fail-safe even if a newer refresh
      // exists: it may represent real authorization loss after that response.
      await onAuthorizationLost(error);
    } else if (stillLatest()) {
      onFailure(error);
    }
  } on TechnicianGpsIdentityException catch (error) {
    if (!stillApplicable()) return;
    onMalformed(error);
    onFailure(error);
  } catch (error) {
    if (!stillApplicable()) return;
    onFailure(error);
  }
}
