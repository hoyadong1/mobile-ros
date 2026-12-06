import 'l10n/generated/app_localizations.dart';

/// The error a screen should show for a bridge `status` message, or null when there is nothing to show.
///
/// A refused service call is answered twice: a `status` error and a failed `service_response` with the
/// same id. The caller of that service already handles the failed response (a lag probe, for example,
/// simply stops measuring), so the `status` copy is not shown again. The remote relay's fixed English
/// refusals are shown in the app's language.
String? statusErrorIn(Map<String, dynamic> event, AppLocalizations s) {
  if (event['level'] != 'error') return null;
  final id = event['id'];
  if (id is String && id.startsWith('request_')) return null;
  return relayMessageIn('${event['msg']}', s, code: event['code'] is String ? event['code'] as String : null);
}

/// The message for a server or relay error [code] (server/error_codes.mjs in the cloud repository), or null
/// for a code this app does not know yet.
String? remoteCodeIn(String? code, AppLocalizations s) => switch (code) {
    'access_revoked' => s.rtAccessRevoked,
    'account_changed' => s.rtAccountChanged,
    'account_deleted' => s.rtAccountDeleted,
    'app_closed' => s.rtAppClosed,
    'bad_goal' => s.remoteBadGoal,
    'choose_role' => s.rtChooseRole,
    'command_blocked' => s.remoteCommandBlocked,
    'connect_failed' => s.rtConnectFailed,
    'control_preparing' => s.rtControlPreparing,
    'delete_later' => s.rtDeleteLater,
    'diff_drive_only' => s.rtDiffDriveOnly,
    'email_failed' => s.rtEmailFailed,
    'email_not_confirmed' => s.rtVerifyEmail,
    'enter_code' => s.rtEnterCode,
    'enter_email' => s.rtEnterEmail,
    'enter_email_password' => s.rtEnterEmailPassword,
    'enter_invite' => s.rtEnterInvite,
    'enter_password_confirm' => s.rtEnterPasswordConfirm,
    'host_not_confirmed' => s.rtHostNotConfirmed,
    'letter_empty' => s.rtLetterEmpty,
    'letter_too_long' => s.rtLetterTooLong,
    'letters_limit' => s.rtLettersLimit,
    'ai_unavailable' => s.rtAiUnavailable,
    'ai_service_limit' => s.rtAiServiceLimit,
    'ai_daily_limit' => s.rtAiDailyLimit,
    'ai_unreachable' => s.rtAiUnreachable,
    'ai_busy' => s.rtAiBusy,
    'ai_bad_request' => s.rtAiBadRequest,
    'invalid_address' => s.rtInvalidAddress,
    'invalid_credentials' => s.rtSignInAgainCheck,
    'invalid_response' => s.rtInvalidResponse,
    'invite_invalid' => s.rtInviteInvalid,
    'key_unreadable' => s.rtKeyUnreadable,
    'new_password' => s.rtNewPassword,
    'own_robot' => s.rtOwnRobot,
    'password_change_failed' => s.rtPasswordChangeFailed,
    'password_length' => s.rtPasswordLength,
    'preparing' => s.rtPreparing,
    'purchase_already_linked' => s.rtPurchaseLinked,
    'purchase_invalid' => s.rtPurchaseInvalid,
    'purchase_other_account' => s.rtPurchaseOtherAccount,
    'purchase_review' => s.rtPurchaseReview,
    'purchases_unavailable' => s.rtPurchasesUnavailable,
    'read_only' => s.remoteReadOnly,
    'registration_busy' => s.rtRegistrationBusy,
    'registration_expired' => s.rtRegistrationExpired,
    'request_failed' => s.rtRequestFailed,
    'reset_expired' => s.rtResetExpired,
    'robot_limit' => s.rtRobotLimit,
    'robot_limit_changed' => s.rtRobotLimitChanged,
    'robot_name' => s.rtRobotName,
    'robot_offline' => s.rtRobotOffline,
    'robot_reconnected' => s.rtRobotReconnected,
    'robot_removed' => s.rtRobotRemoved,
    'service_blocked' => s.remoteServiceBlocked,
    'service_unavailable' => s.rtServiceUnavailable,
    'session_ended' => s.rtSessionEnded,
    'session_paused' => s.rtSessionPaused,
    'session_start_failed' => s.rtSessionStartFailed,
    'session_time_limit' => s.rtSessionTimeLimit,
    'setup_invalid' => s.rtSetupInvalid,
    'setup_lost' => s.rtSetupLost,
    'setup_unfinished' => s.rtSetupUnfinished,
    'shared_limit' => s.rtSharedLimit,
    'sign_in_canceled' => s.rtSignInCanceled,
    'sign_in_to_continue' => s.rtSignInToContinue,
    'sign_in_unavailable' => s.rtSignInUnavailable,
    'slow_link' => s.rtSlowLink,
    'speed_limit' => s.remoteSpeedLimit,
    'ssh_key_rejected' => s.rtSshKeyRejected,
    'ssh_password_rejected' => s.rtSshPasswordRejected,
    'ssh_unreachable' => s.rtSshUnreachable,
    'start_agent' => s.rtStartAgent,
    'stopped_by_viewer' => s.rtStoppedByViewer,
    'stronger_password' => s.rtStrongerPassword,
    'too_many_attempts' => s.rtTooManyAttempts,
    'too_many_invites' => s.rtTooManyInvites,
    'too_many_sessions' => s.rtTooManySessions,
    'too_many_topics' => s.rtTooManyTopics,
    'unreachable' => s.rtUnreachable,
    'usage_limit' => s.rtUsageLimit,
    'usage_month_changed' => s.rtUsageMonthChanged,
    'vault_failed' => s.rtVaultFailed,
    'viewer_read_only' => s.remoteViewerReadOnly,
    'wrong_password' => s.rtWrongPassword,
    _ => null,
  };

/// A fixed English remote message, from the relay, the account server or the app's own remote code, in
/// the app's language. The server's [code] wins when it has one this app knows; the English text is the
/// fallback (older servers, and the app's own messages). Any other text (a robot's own error, an installer
/// line) is returned unchanged.
String relayMessageIn(String message, AppLocalizations s, {String? code}) {
  final byCode = remoteCodeIn(code, s);
  if (byCode != null) return byCode;
  final text = switch (message) {
      'This service is unavailable over remote access.' => s.remoteServiceBlocked,
      'This topic is read-only over remote access.' => s.remoteReadOnly,
      'Remote speed limit exceeded (0.25 m/s, 0.6 rad/s).' => s.remoteSpeedLimit,
      'Use a valid map goal with the default navigation behavior.' => s.remoteBadGoal,
      'This command is unavailable over remote access.' ||
      'Unsupported remote action.' ||
      'Invalid velocity command.' ||
      'Invalid robot answer.' =>
        s.remoteCommandBlocked,
      'Remote access paused. Reconnect when you return to the app.' =>
        s.rtSessionPaused,
      'Your account changed. Please try again.' ||
      'Your account changed. Please restore again.' ||
      'Purchase account changed.' =>
        s.rtAccountChanged,
      'The remote service returned an invalid response.' =>
        s.rtInvalidResponse,
      'Check your email to verify your account, then sign in.' ||
      'Verify your email and sign in again.' =>
        s.rtVerifyEmail,
      'Sign in again. Check your email and password.' =>
        s.rtSignInAgainCheck,
      'Too many attempts. Please wait a minute and try again.' ||
      'Too many attempts. Try again in a minute.' ||
      'Please wait before trying again.' ||
      'Try again later.' =>
        s.rtTooManyAttempts,
      'Could not complete this request. Check your details and try again.' ||
      'Invalid request.' ||
      'Invalid sign-in request.' =>
        s.rtRequestFailed,
      'Could not reach the remote service. Check your internet connection.' =>
        s.rtUnreachable,
      'Remote access is being prepared. You can still connect locally.' ||
      'Remote access is being configured.' =>
        s.rtPreparing,
      'Remote sign-in is unavailable. Please try again later.' =>
        s.rtSignInUnavailable,
      'Sign-in was canceled.' =>
        s.rtSignInCanceled,
      'Could not start your session.' =>
        s.rtSessionStartFailed,
      'Could not securely save your sign-in on this device.' =>
        s.rtVaultFailed,
      'Sign in to continue.' ||
      'Sign in again to continue.' ||
      'Sign in again.' ||
      'Refresh your sign-in and try again.' ||
      'Not authorized.' =>
        s.rtSignInToContinue,
      'Invalid robot address.' =>
        s.rtInvalidAddress,
      'Could not connect. The robot may be offline or in use.' =>
        s.rtConnectFailed,
      'Your remote session ended.' ||
      'Your remote session ended. Reconnect from My robots.' ||
      'Remote connection closed.' =>
        s.rtSessionEnded,
      'Your 30-minute remote session ended. Reconnect from My robots.' ||
      'Remote session time limit.' =>
        s.rtSessionTimeLimit,
      'Remote control is preparing. Try again.' =>
        s.rtControlPreparing,
      'Remote preview supports differential drive only.' =>
        s.rtDiffDriveOnly,
      'Remote usage limit reached.' =>
        s.rtUsageLimit,
      'Access revoked.' =>
        s.rtAccessRevoked,
      'Stopped by a viewer.' =>
        s.rtStoppedByViewer,
      'Too many remote topics.' =>
        s.rtTooManyTopics,
      'Slow remote connection.' ||
      'Remote link is too delayed.' =>
        s.rtSlowLink,
      'Robot went offline.' ||
      'The robot is offline.' =>
        s.rtRobotOffline,
      'Robot removed.' ||
      'Robot not found.' ||
      'Unknown robot.' ||
      'Not found.' =>
        s.rtRobotRemoved,
      'Robot reconnected.' =>
        s.rtRobotReconnected,
      'Remote robot limit changed.' =>
        s.rtRobotLimitChanged,
      'App closed.' =>
        s.rtAppClosed,
      'Use at least 12 password characters.' =>
        s.rtPasswordLength,
      'This robot is shared with the beta limit of 10 people.' =>
        s.rtSharedLimit,
      'Too many remote sessions. Sign out and try again.' =>
        s.rtTooManySessions,
      'Too many open invitations for this robot.' =>
        s.rtTooManyInvites,
      'Registration is busy. Try again later.' ||
      'Robot capacity is full. Try registering later.' =>
        s.rtRegistrationBusy,
      'The registration expired.' ||
      'This registration code is invalid or expired.' =>
        s.rtRegistrationExpired,
      'Usage month changed. Please try again.' =>
        s.rtUsageMonthChanged,
      'This is your own robot.' =>
        s.rtOwnRobot,
      'This account has reached the beta limit of 10 robots.' =>
        s.rtRobotLimit,
      'Start the robot agent before registering.' =>
        s.rtStartAgent,
      'This reset link has expired. Request a new one.' =>
        s.rtResetExpired,
      'That password is not correct.' =>
        s.rtWrongPassword,
      'This account was deleted.' =>
        s.rtAccountDeleted,
      'This invitation code is invalid or expired.' =>
        s.rtInviteInvalid,
      'Enter your password to confirm.' =>
        s.rtEnterPasswordConfirm,
      'Enter your email and password.' =>
        s.rtEnterEmailPassword,
      'Enter your email address.' =>
        s.rtEnterEmail,
      'Enter the registration code shown on the robot computer.' =>
        s.rtEnterCode,
      'Enter the invitation code.' =>
        s.rtEnterInvite,
      'Enter a robot name (1–60 characters).' =>
        s.rtRobotName,
      'Choose viewer or operator.' =>
        s.rtChooseRole,
      'Choose a stronger password.' =>
        s.rtStrongerPassword,
      'Choose a password you have not used before.' =>
        s.rtNewPassword,
      'Could not send the email. Try again later.' =>
        s.rtEmailFailed,
      'Could not delete the sign-in yet.' ||
      'Provider sign-out did not complete.' =>
        s.rtDeleteLater,
      'Remote purchase benefits are unavailable.' ||
      'Remote purchase benefits are being prepared.' =>
        s.rtPurchasesUnavailable,
      'Could not read the private key. Paste the whole key (-----BEGIN ... PRIVATE KEY----- to the END line) and its passphrase if it has one.' =>
        s.rtKeyUnreadable,
      'Could not reach the robot computer over SSH. Check that SSH is on (port 22).' =>
        s.rtSshUnreachable,
      'The robot computer was not confirmed. Nothing was installed.' =>
        s.rtHostNotConfirmed,
      'Could not sign in with this key. Check the user name and that the key is allowed on the robot computer.' =>
        s.rtSshKeyRejected,
      'Could not sign in to the robot computer. Check the user name and password.' =>
        s.rtSshPasswordRejected,
      'The connection to the robot computer was lost during setup.' =>
        s.rtSetupLost,
      'Setup did not finish. Try again.' =>
        s.rtSetupUnfinished,
      'The robot returned an invalid registration.' =>
        s.rtSetupInvalid,
      _ => null,
    };
  if (text != null) return text;
  final sudoNeedsPassword = RegExp(r'^sudo asks (.+) for a password\. Enter it under \"sudo password\"\.$').firstMatch(message);
  if (sudoNeedsPassword != null) return s.rtSudoNeedsPassword(sudoNeedsPassword.group(1)!);
  final sudoRefused = RegExp(r'^(.+) cannot use sudo with this password\. Use an administrator account\.$').firstMatch(message);
  if (sudoRefused != null) return s.rtSudoRefused(sudoRefused.group(1)!);
  return message;
}
