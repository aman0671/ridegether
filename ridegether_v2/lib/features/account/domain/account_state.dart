import 'package:flutter/foundation.dart';

@immutable
class AccountState {
  const AccountState({
    this.currentUserId,
    this.isAnonymous = true,
    this.isBusy = false,
    this.errorCode,
    this.displayName,
    this.email,
    this.avatarUrl,
    this.authProvider,
  });

  const AccountState.initial()
    : currentUserId = null,
      isAnonymous = true,
      isBusy = false,
      errorCode = null,
      displayName = null,
      email = null,
      avatarUrl = null,
      authProvider = null;

  final String? currentUserId;
  final bool isAnonymous;
  final bool isBusy;
  final String? errorCode;
  final String? displayName;
  final String? email;
  final String? avatarUrl;
  final String? authProvider;

  AccountState copyWith({
    String? currentUserId,
    bool? isAnonymous,
    bool? isBusy,
    String? errorCode,
    String? displayName,
    String? email,
    String? avatarUrl,
    String? authProvider,
  }) {
    return AccountState(
      currentUserId: currentUserId ?? this.currentUserId,
      isAnonymous: isAnonymous ?? this.isAnonymous,
      isBusy: isBusy ?? this.isBusy,
      errorCode: errorCode ?? this.errorCode,
      displayName: displayName ?? this.displayName,
      email: email ?? this.email,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      authProvider: authProvider ?? this.authProvider,
    );
  }
}
