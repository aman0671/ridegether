import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/account_repository.dart';
import '../domain/account_state.dart';

class AccountController extends ChangeNotifier {
  AccountController({required this._repository, required this._hasActiveRide})
    : _state = _repository.current {
    _authSubscription = _repository.changes.listen(
      _handleAuthStateChange,
      onError: _handleAuthStateError,
    );
  }

  final AccountRepository _repository;
  final bool Function() _hasActiveRide;
  late final StreamSubscription<AccountState> _authSubscription;
  AccountState _state;

  AccountState get state => _state;

  void _handleAuthStateError(Object _, StackTrace _) {
    // A refresh failure must not discard the last authenticated identity.
  }

  Future<void> continueWithGoogle({required String redirectTo}) async {
    if (_hasActiveRide()) {
      _setError('identity_in_use_active_ride');
      return;
    }

    _setBusy();
    try {
      await _repository.continueWithGoogle(redirectTo: redirectTo);
      _finishOperation();
    } on AccountLinkException catch (error) {
      _setError(error.code);
    } on Object {
      _setError('google_auth_failed');
    }
  }

  Future<void> signUpWithEmail({
    required String email,
    required String password,
    required String confirmPassword,
    required String redirectTo,
  }) async {
    final normalized = email.trim();

    if (!_isValidEmail(normalized)) {
      _setError('invalid_email');
      return;
    }

    if (password.isEmpty) {
      _setError('password_required');
      return;
    }

    if (password != confirmPassword) {
      _setError('password_mismatch');
      return;
    }

    if (_hasActiveRide()) {
      _setError('identity_in_use_active_ride');
      return;
    }

    _setBusy();
    try {
      await _repository.signUpWithEmail(
        email: normalized,
        password: password,
        redirectTo: redirectTo,
      );
      _finishOperation();
    } on AccountLinkException catch (error) {
      _setError(error.code);
    } on Object {
      _setError('signup_failed');
    }
  }

  Future<void> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    final normalized = email.trim();

    if (!_isValidEmail(normalized)) {
      _setError('invalid_email');
      return;
    }

    if (password.isEmpty) {
      _setError('password_required');
      return;
    }

    if (_hasActiveRide()) {
      _setError('identity_in_use_active_ride');
      return;
    }

    _setBusy();
    try {
      await _repository.signInWithEmailPassword(
        email: normalized,
        password: password,
      );
      _finishOperation();
    } on AccountLinkException catch (error) {
      _setError(error.code);
    } on Object {
      _setError('signin_failed');
    }
  }

  Future<void> sendPasswordReset({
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
      await _repository.sendPasswordReset(
        email: normalized,
        redirectTo: redirectTo,
      );
      _finishOperation();
    } on AccountLinkException catch (error) {
      _setError(error.code);
    } on Object {
      _setError('password_reset_failed');
    }
  }

  Future<void> updatePassword({
    required String password,
    required String confirmPassword,
  }) async {
    if (password.isEmpty) {
      _setError('password_required');
      return;
    }

    if (password != confirmPassword) {
      _setError('password_mismatch');
      return;
    }

    _setBusy();
    try {
      await _repository.updatePassword(password: password);
      _finishOperation();
    } on AccountLinkException catch (error) {
      _setError(error.code);
    } on Object {
      _setError('password_update_failed');
    }
  }

  Future<void> signOut() async {
    if (_hasActiveRide()) {
      _setError('identity_in_use_active_ride');
      return;
    }

    _setBusy();
    try {
      await _repository.signOutLocal();
      _handleAuthStateChange(const AccountState.initial());
    } on Object {
      _setError('sign_out_failed');
    }
  }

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
    final current = _repository.current;
    if (current.currentUserId == userId && current.isAnonymous == isAnonymous) {
      _handleAuthStateChange(current);
      return;
    }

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
      displayName: next.displayName,
      email: next.email,
      avatarUrl: next.avatarUrl,
      authProvider: next.authProvider,
      errorCode: null,
    );
    notifyListeners();
  }

  void _setBusy() {
    _state = _state.copyWith(isBusy: true, errorCode: null);
    notifyListeners();
  }

  void _finishOperation() {
    _handleAuthStateChange(_repository.current);
  }

  void _setError(String code) {
    _state = AccountState(
      currentUserId: _state.currentUserId,
      isAnonymous: _state.isAnonymous,
      displayName: _state.displayName,
      email: _state.email,
      avatarUrl: _state.avatarUrl,
      authProvider: _state.authProvider,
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
