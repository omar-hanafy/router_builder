import 'package:dart_helper_utils/dart_helper_utils.dart' show JsonOptions;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:router_builder/router_builder.dart';

void main() {
  test('package barrel exposes core types', () {
    const policy = RoutePolicy();
    expect(policy, isA<RoutePolicy>());
    const route = RouteInfo('home', child: SizedBox());
    expect(route.name, 'home');
    const args = RouteArgs(route);
    expect(args.route.name, 'home');
  });

  test('all route reports accept the same JSON encoding options', () {
    const policy = RoutePolicy(
      duplicateBehavior: DuplicateRouteBehavior.refresh,
    );
    const route = RouteInfo('home', child: SizedBox(), policy: policy);
    const args = RouteArgs(route);
    const options = JsonOptions(dropNulls: true, encodeEnumsAsName: false);

    final policyReport = policy.report(options: options);
    expect(policyReport, {
      'duplicateBehavior': DuplicateRouteBehavior.refresh.index,
    });
    final routeReport = route.report(options: options);
    expect(routeReport['policy'], policyReport);
    expect(routeReport.containsKey('branchKey'), isFalse);
    final argsReport = args.report(options: options);
    expect(argsReport['effectivePolicy'], routeReport['resolvedPolicy']);
    expect(argsReport.containsKey('id'), isFalse);
  });
}
