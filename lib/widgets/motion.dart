import 'package:flutter/widgets.dart';

/// [milliseconds], or nothing for users who switched animations off.
Duration motionTime(BuildContext context, int milliseconds) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false
    ? Duration.zero
    : Duration(milliseconds: milliseconds);
