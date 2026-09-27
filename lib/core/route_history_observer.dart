import 'package:flutter/widgets.dart';

/// Tracks the routes currently on the navigator it is attached to.
///
/// Flutter gives a screen no way to ask whether a named route is still below
/// it. `Navigator.popUntil` only ever evaluates its predicate against the top
/// of the stack, so a name that is not on the stack is "discovered" by popping
/// every route looking for it — including the last one, which leaves the app
/// on an empty navigator: a blank screen with no way back.
///
/// The review-and-submit screen's Edit buttons need that answer *before* they
/// act, so they can step back when the step is behind them and open it fresh
/// when it is not.
///
/// Routes are tracked by identity rather than by name: names repeat, and an
/// unnamed route (a dialog, a modal sheet) has none at all.
class RouteHistoryObserver extends NavigatorObserver {
  RouteHistoryObserver._();

  /// The instance attached to the app's navigator.
  ///
  /// A single long-lived instance by necessity: [NavigatorObserver] holds the
  /// stack it has seen, and a fresh one created during a widget rebuild would
  /// start out empty and answer [contains] wrongly until the next push.
  static final RouteHistoryObserver instance = RouteHistoryObserver._();

  final List<Route<dynamic>> _stack = <Route<dynamic>>[];

  /// Whether a route with this name is on the stack right now.
  bool contains(String routeName) =>
      _stack.any((route) => route.settings.name == routeName);

  /// Route names currently on the stack, bottom first. Unnamed routes appear
  /// as null. Exposed for diagnostics.
  List<String?> get names =>
      List.unmodifiable(_stack.map((route) => route.settings.name));

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _stack.indexOf(oldRoute);

    if (index < 0) {
      // Replacing something never seen — record the survivor rather than
      // losing track of it.
      if (newRoute != null) _stack.add(newRoute);
      return;
    }

    if (newRoute == null) {
      _stack.removeAt(index);
      return;
    }

    // In place: a replacement keeps the old route's position in the stack.
    _stack[index] = newRoute;
  }
}
