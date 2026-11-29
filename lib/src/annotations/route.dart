/// Marks a `RouteInfo` declaration for code generation.
///
/// Annotate a public top-level variable or a public static field in a public
/// class under `lib/`. The generator writes routes to `lib/routes.g.dart` by
/// default.
///
/// ```dart
/// @RT()
/// const home = RouteInfo('home', child: SizedBox());
/// ```
class RT {
  /// Creates an [RT] annotation.
  const RT();
}

/// Marks a `const RoutePolicy` as the app's global route defaults.
///
/// A package can declare one annotated public top-level or static constant.
/// The generator fails the build on duplicate policies or a target that is
/// not a constant `RoutePolicy`. Call the generated
/// `RoutesHelper.installDefaults()` once in `main()` to install the policy.
///
/// ```dart
/// @RTConfig()
/// const appRoutePolicy = RoutePolicy(mustBeAuthorized: false);
/// ```
class RTConfig {
  /// Creates an [RTConfig] annotation.
  const RTConfig();
}
