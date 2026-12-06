import 'package:flutter/widgets.dart';

/// Keeps the app's layout still while a full-screen page hides the system bars.
///
/// Hiding the bars makes the platform report a smaller [MediaQuery.padding], and every page laid
/// out against it — the app bars, the list insets, the detail header — moves up with it. The image
/// viewer did exactly that: the pages behind climbed 24dp while it was open, and dropped back when
/// the bars returned after closing it. While [lockedPadding] is set, the app's MediaQuery keeps
/// the padding it already had, so nothing behind the viewer moves.
class SystemBars {
  SystemBars._();
  static final SystemBars instance = SystemBars._();

  /// The padding to keep while a full-screen page is up, or null for the platform's own.
  final ValueNotifier<EdgeInsets?> lockedPadding = ValueNotifier<EdgeInsets?>(null);

  int _token = 0;

  int lock(EdgeInsets padding) {
    final token = ++_token;
    lockedPadding.value = padding;
    return token;
  }

  /// Locks the insets the current window reports. Reads [FlutterView.padding] instead of
  /// [MediaQuery.paddingOf]: a page inside a [Scaffold] with `extendBodyBehindAppBar` sees the app
  /// bar's height added to its top padding, and that is not the system bar inset to freeze.
  int lockFor(BuildContext context) {
    final view = View.of(context);
    final ratio = view.devicePixelRatio;
    final padding = view.padding;
    return lock(EdgeInsets.fromLTRB(
      padding.left / ratio,
      padding.top / ratio,
      padding.right / ratio,
      padding.bottom / ratio,
    ));
  }

  /// Releases the lock unless a newer [lock] has superseded [token].
  void release([int? token]) {
    if (token != null && token != _token) return;
    lockedPadding.value = null;
  }

  /// [media] with [locked] in place of its live insets. Both `padding` and `viewPadding` move
  /// together when the bars disappear, so both are replaced; everything else is kept.
  static MediaQueryData padded(MediaQueryData media, EdgeInsets? locked) =>
      locked == null ? media : media.copyWith(padding: locked, viewPadding: locked);
}
