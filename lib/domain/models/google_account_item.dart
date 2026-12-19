import 'package:flutter/foundation.dart';

/// Represents a Google Account available on device or remembered by the user.
@immutable
class GoogleAccountItem {
  final String email;
  final String displayName;
  final bool isDeviceAccount;

  const GoogleAccountItem({
    required this.email,
    required this.displayName,
    this.isDeviceAccount = false,
  });

  /// The primary initial letter to render inside the Google-style avatar circle
  String get initialLetter {
    final name = displayName.trim();
    if (name.isNotEmpty) {
      return name.substring(0, 1).toUpperCase();
    }
    final mail = email.trim();
    if (mail.isNotEmpty) {
      return mail.substring(0, 1).toUpperCase();
    }
    return 'G';
  }

  /// Clean display name, falling back to email user prefix
  String get resolvedDisplayName {
    if (displayName.trim().isNotEmpty &&
        displayName.trim().toLowerCase() != email.trim().toLowerCase()) {
      return displayName.trim();
    }
    final parts = email.split('@');
    if (parts.isNotEmpty && parts.first.isNotEmpty) {
      return parts.first;
    }
    return email;
  }

  Map<String, dynamic> toJson() => {
        'email': email,
        'displayName': displayName,
        'isDeviceAccount': isDeviceAccount,
      };

  factory GoogleAccountItem.fromJson(Map<String, dynamic> json) {
    return GoogleAccountItem(
      email: json['email'] as String? ?? '',
      displayName: json['displayName'] as String? ?? '',
      isDeviceAccount: json['isDeviceAccount'] as bool? ?? false,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GoogleAccountItem &&
          runtimeType == other.runtimeType &&
          email.trim().toLowerCase() == other.email.trim().toLowerCase();

  @override
  int get hashCode => email.trim().toLowerCase().hashCode;

  @override
  String toString() => 'GoogleAccountItem(email: $email, name: $displayName)';
}
