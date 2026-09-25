import 'package:flutter/foundation.dart';

@immutable
class AccountState {
  const AccountState({
    this.currentUserId,
    this.isAnonymous = true,
    this.isBusy = false,
    this.errorCode,
  });

  const AccountState.initial()
    : currentUserId = null,
      isAnonymous = true,
      isBusy = false,
      errorCode = null;

  final String? currentUserId;
  final bool isAnonymous;
  final bool isBusy;
  final String? errorCode;

  AccountState copyWith({
    String? currentUserId,
    bool? isAnonymous,
    bool? isBusy,
    String? errorCode,
  }) {
    return AccountState(
      currentUserId: currentUserId ?? this.currentUserId,
      isAnonymous: isAnonymous ?? this.isAnonymous,
      isBusy: isBusy ?? this.isBusy,
      errorCode: errorCode ?? this.errorCode,
    );
  }
}
