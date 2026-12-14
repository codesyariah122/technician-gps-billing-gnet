class TechnicianGpsSite {
  const TechnicianGpsSite({required this.id, required this.name});

  final int? id;
  final String name;
}

class TechnicianGpsIdentity {
  const TechnicianGpsIdentity({
    required this.name,
    required this.hasSiteContext,
    required this.site,
  });

  final String name;

  /// False means this is a legacy response that did not include `site`.
  /// True with a null [site] means the server authoritatively has no site.
  final bool hasSiteContext;
  final TechnicianGpsSite? site;

  factory TechnicianGpsIdentity.fromJson(Map<String, dynamic> json) {
    final rawName = json['name'];
    if (rawName is! String || rawName.trim().isEmpty) {
      throw const TechnicianGpsIdentityException(
        'Respons identitas teknisi tidak valid.',
      );
    }

    if (!json.containsKey('site')) {
      return TechnicianGpsIdentity(
        name: rawName,
        hasSiteContext: false,
        site: null,
      );
    }

    final rawSite = json['site'];
    if (rawSite == null) {
      return TechnicianGpsIdentity(
        name: rawName,
        hasSiteContext: true,
        site: null,
      );
    }
    if (rawSite is! Map<String, dynamic>) {
      throw const TechnicianGpsIdentityException(
        'Respons site teknisi tidak valid.',
        hasSiteContext: true,
      );
    }

    final rawId = rawSite['id'];
    final rawSiteName = rawSite['name'];
    if (rawId is! num ||
        !rawId.isFinite ||
        rawId < 1 ||
        rawId != rawId.round() ||
        rawSiteName is! String ||
        rawSiteName.trim().isEmpty) {
      throw const TechnicianGpsIdentityException(
        'Respons site teknisi tidak valid.',
        hasSiteContext: true,
      );
    }

    return TechnicianGpsIdentity(
      name: rawName,
      hasSiteContext: true,
      site: TechnicianGpsSite(id: rawId.toInt(), name: rawSiteName),
    );
  }
}

class TechnicianGpsIdentityException implements Exception {
  const TechnicianGpsIdentityException(
    this.message, {
    this.hasSiteContext = false,
  });

  final String message;
  final bool hasSiteContext;

  @override
  String toString() => message;
}

/// Resolves GPS identity as authoritative; Work Order site data is legacy-only.
class TechnicianGpsSiteResolver {
  TechnicianGpsSite? site;
  bool hasAuthoritativeGpsContext = false;

  void applyGpsIdentity(TechnicianGpsIdentity identity) {
    if (!identity.hasSiteContext) return;
    site = identity.site;
    hasAuthoritativeGpsContext = true;
  }

  void markMalformedGpsSite() {
    site = null;
    hasAuthoritativeGpsContext = true;
  }

  void applyWorkOrderFallback(String? siteName) {
    if (hasAuthoritativeGpsContext) return;
    final normalized = siteName?.trim();
    site = normalized == null || normalized.isEmpty
        ? null
        : TechnicianGpsSite(id: null, name: normalized);
  }

  void clearLegacyFallback() {
    if (hasAuthoritativeGpsContext) return;
    site = null;
  }

  void clear() {
    site = null;
    hasAuthoritativeGpsContext = false;
  }
}
