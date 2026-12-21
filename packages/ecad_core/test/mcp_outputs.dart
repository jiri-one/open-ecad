// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:json_schema/json_schema.dart';
import 'package:test/test.dart';

final class McpOutputs {
  McpOutputs(List<dynamic> tools)
    : _schemas = {
        for (final tool in tools)
          tool['name'] as String: tool['outputSchema'] as Map<String, dynamic>,
      };

  final Map<String, Map<String, dynamic>> _schemas;
  final _validators = <String, JsonSchema>{};
  Iterable<String> get names => _schemas.keys;

  void check(String tool, Map<String, dynamic> data) {
    final schema = _validators[tool] ??= JsonSchema.create(_schemas[tool]!);
    final outcome = schema.validate(data);
    expect(outcome.errors, isEmpty, reason: '$tool returned $data');
  }
}
