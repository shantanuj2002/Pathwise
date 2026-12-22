import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../session/session.dart';

/// Who the events belong to and what the app user agreed to, kept on the
/// device between launches (`identity.json`).
///
/// - [anonymousId]: random, created on first launch, new after a reset.
///   Never derived from the device or the user.
/// - [userId]: the app's own id for a logged-in user, set by `identify`.
/// - [consent]: the app user's decision, or null when not asked yet.
class IdentityStore {
  IdentityStore._(this._file,
      {required this.anonymousId, this.userId, this.consent});

  /// Not saved anywhere. Used in tests and when no folder is available.
  IdentityStore.inMemory() : this._(null, anonymousId: generateUuidV4());

  final File? _file;
  String anonymousId;
  String? userId;
  bool? consent;

  bool get persisted => _file != null;

  /// The id PostHog groups events by.
  String get distinctId => userId ?? anonymousId;

  /// Reads `identity.json` in [directory]. A missing or damaged file starts
  /// fresh with a new anonymous id.
  static Future<IdentityStore> open(Directory directory) async {
    final file = File(p.join(directory.path, 'identity.json'));
    try {
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json is Map && json['anonymous_id'] is String) {
          return IdentityStore._(
            file,
            anonymousId: json['anonymous_id'] as String,
            userId: json['user_id'] as String?,
            consent: json['consent'] as bool?,
          );
        }
      }
    } on Object {
      // Damaged file: start fresh below.
    }
    final store = IdentityStore._(file, anonymousId: generateUuidV4());
    await store.save();
    return store;
  }

  /// New anonymous id, no user. Consent is a device decision and is kept.
  void resetIdentity() {
    anonymousId = generateUuidV4();
    userId = null;
  }

  Future<void> save() async {
    final file = _file;
    if (file == null) return;
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
        jsonEncode({
          'anonymous_id': anonymousId,
          'user_id': userId,
          'consent': consent,
        }),
        flush: true);
    await temp.rename(file.path);
  }
}

/// Why [userId] should not be sent, or null when it is fine. Only the app's
/// internal ids are allowed: no emails, phone numbers or names.
String? userIdProblem(String userId) {
  final id = userId.trim();
  if (id.isEmpty) return 'the user id is empty';
  if (id.length > 200) return 'the user id is longer than 200 characters';
  if (id.contains('@')) {
    return 'the user id looks like an email address; pass your internal user id instead';
  }
  if (RegExp(r'\s').hasMatch(id)) {
    return 'the user id contains spaces; pass your internal user id, not a name';
  }
  if (RegExp(r'^\+?[\d\-() ]{10,}$').hasMatch(id) && id.startsWith('+')) {
    return 'the user id looks like a phone number; pass your internal user id instead';
  }
  return null;
}
