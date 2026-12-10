import 'package:cloud_functions/cloud_functions.dart';

String accountDeletionMessage(Object error) {
  if (error is FirebaseFunctionsException) {
    final details = error.details;
    if (error.code == 'failed-precondition' &&
        details is Map &&
        details['reason'] == 'account-content-busy') {
      return 'An upload or another change is still finishing. '
          'Wait for it to finish, then tap Delete again.';
    }
    if (error.message case final String message when message.isNotEmpty) {
      return message;
    }
  }
  return 'Account deletion could not be completed. Please try again.';
}
