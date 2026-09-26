import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/account_repository.dart';
import '../domain/account_state.dart';

class AccountController extends ChangeNotifier {
  AccountController({required this._repository, required this._hasActiveRide})
    : _state = _repository.current {
    _authSubscription = _repository.changes.listen(_handleAuthStateChange);
  }

  final AccountRepository _repository;
  final bool Function() _hasActiveRide;
  late final StreamSubscription<AccountState> _authSubscription;
  AccountState _state;

  AccountState get state => _state;

  Future<void> linkGoogle({required String redirectTo}) async {
    _setBusy();
    try {
      await _repository.linkGoogle(redirectTo: redirectTo);
      _finishOperation();
    } on AccountLinkException catch (error) {
      _setError(
        error.code == 'existing_account' && _hasActiveRide()
            ? 'identity_in_use_active_ride'
            : error.code,
      );
    } on Object {
      _setError('link_failed');
    }
  }

  Future<void> linkEmail({
    required String email,
    required String redirectTo,
  }) async {
    final normalized = email.trim();
    if (!_isValidEmail(normalized)) {
      _setError('invalid_email');
      return;
    }

    _setBusy();
    try {
      await _repository.linkEmail(email: normalized, redirectTo: redirectTo);
      _finishOperation();
    } on AccountLinkException catch (error) {
      if (error.code != 'existing_account') {
        _setError(error.code);
        return;
      }
      if (_hasActiveRide()) {
        _setError('identity_in_use_active_ride');
        return;
      }
      await _startExistingAccountSignIn(
        email: normalized,
        redirectTo: redirectTo,
      );
    } on Object {
      _setError('link_failed');
    }
  }

  Future<void> signInExistingEmail({
    required String email,
    required String redirectTo,
  }) async {
    final normalized = email.trim();
    if (!_isValidEmail(normalized)) {
      _setError('invalid_email');
      return;
    }
    if (_hasActiveRide()) {
      _setError('identity_in_use_active_ride');
      return;
    }

    _setBusy();
    await _startExistingAccountSignIn(
      email: normalized,
      redirectTo: redirectTo,
    );
  }

  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    final normalized = email.trim();
    if (!_isValidEmail(normalized) || password.isEmpty) {
      _setError('invalid_credentials');
      return;
    }
    if (_hasActiveRide()) {
      _setError('identity_in_use_active_ride');
      return;
    }

    _setBusy();
    try {
      await _repository.signInWithPassword(
        email: normalized,
        password: password,
      );
      _finishOperation();
    } on Object {
      _setError('sign_in_failed');
    }
  }

  Future<void> signOutAfterDeletion() async {
    _setBusy();
    try {
      await _repository.signOutLocal();
      _handleAuthStateChange(const AccountState.initial());
    } on Object {
      _setError('sign_out_failed');
    }
  }

  Future<void> handleAuthStateChange({
    required String? userId,
    required bool isAnonymous,
  }) async {
    _handleAuthStateChange(
      AccountState(currentUserId: userId, isAnonymous: isAnonymous),
    );
  }

  Future<void> _startExistingAccountSignIn({
    required String email,
    required String redirectTo,
  }) async {
    try {
      await _repository.signOutLocal();
      await _repository.sendExistingAccountLink(
        email: email,
        redirectTo: redirectTo,
      );
      _setError('existing_account');
    } on AccountLinkException catch (error) {
      _setError(error.code);
    } on Object {
      _setError('existing_account_link_failed');
    }
  }

  void _handleAuthStateChange(AccountState next) {
    _state = AccountState(
      currentUserId: next.currentUserId,
      isAnonymous: next.isAnonymous,
      errorCode: null,
    );
    notifyListeners();
  }

  void _setBusy() {
    _state = _state.copyWith(isBusy: true, errorCode: null);
    notifyListeners();
  }

  void _finishOperation() {
    final current = _repository.current;
    _state = AccountState(
      currentUserId: current.currentUserId,
      isAnonymous: current.isAnonymous,
    );
    notifyListeners();
  }

  void _setError(String code) {
    _state = AccountState(
      currentUserId: _state.currentUserId,
      isAnonymous: _state.isAnonymous,
      errorCode: code,
    );
    notifyListeners();
  }

  bool _isValidEmail(String email) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);

  @override
  void dispose() {
    unawaited(_authSubscription.cancel());
    super.dispose();
  }
}
