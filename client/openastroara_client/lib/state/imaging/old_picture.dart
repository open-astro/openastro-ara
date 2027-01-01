import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The reads of a picture that the app asks for over and over, as
/// `watchReading` takes them: its rule says when the picture is old. [silent]:
/// the rig does not answer them.
AsyncValue<Object?> pictureReads({required bool silent}) => silent
    ? const AsyncError('silent', StackTrace.empty)
    : const AsyncData(null);
