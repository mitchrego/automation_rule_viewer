import 'package:flutter_test/flutter_test.dart';

import 'package:rule_viewer/main.dart';
import 'package:rule_viewer/models/rules_model.dart';

void main() {
  test('parses tag labels into rule ID mappings', () {
    final ruleTags = parseRuleTags({
      'items': [
        {
          'labelName': 'Timesheets',
          'ruleIds': {
            'items': ['rule-1', 'rule-2'],
          },
        },
        {
          'labelName': 'Import',
          'ruleIds': {
            'items': ['rule-2'],
          },
        },
      ],
    });

    expect(ruleTags['rule-1'], {'Timesheets'});
    expect(ruleTags['rule-2'], {'Timesheets', 'Import'});
  });

  test('builds JavaScript export headers and scripts', () {
    final model = AutomationRuleList(
      items: [
        AutomationRule(
          id: 'rule-1',
          name: 'Example',
          description: 'Example rule',
          ownerService: '',
          ownerIdentity: '',
          pipeline: [
            PipelineStage(type: 'action:JavaScript', script: 'return true;'),
          ],
          disabled: false,
          version: 1,
          createDate: '',
          lastChangeDate: '2025-01-01T00:00:00.000Z',
          parameterDefinitions: const {},
          parameterValues: const {},
          policies: const {},
          createdByOrganizationAdmin: false,
        ),
      ],
    );

    final export = buildJavaScriptExport(model.items[0], {'Timesheets'});

    expect(export, contains('// ID: rule-1'));
    expect(export, contains('// Tags: Timesheets'));
    expect(export, contains('return true;'));
    expect(sanitizeExportFileName('Example: Rule?'), 'Example_ Rule_');
  });

  group('rule ordering helpers', () {
    final model = AutomationRuleList(
      items: [
        AutomationRule(
          id: '1',
          name: '',
          description: 'First rule',
          ownerService: '',
          ownerIdentity: '',
          pipeline: const [],
          disabled: false,
          version: 1,
          createDate: '',
          lastChangeDate: '2024-02-01T00:00:00.000Z',
          parameterDefinitions: const {},
          parameterValues: const {},
          policies: const {},
          createdByOrganizationAdmin: false,
        ),
        AutomationRule(
          id: '2',
          name: '',
          description: 'Second rule',
          ownerService: '',
          ownerIdentity: '',
          pipeline: const [],
          disabled: false,
          version: 1,
          createDate: '',
          lastChangeDate: '2025-01-01T00:00:00.000Z',
          parameterDefinitions: const {},
          parameterValues: const {},
          policies: const {},
          createdByOrganizationAdmin: false,
        ),
        AutomationRule(
          id: '3',
          name: '',
          description: 'Third rule',
          ownerService: '',
          ownerIdentity: '',
          pipeline: const [],
          disabled: false,
          version: 1,
          createDate: '',
          lastChangeDate: '2023-03-01T00:00:00.000Z',
          parameterDefinitions: const {},
          parameterValues: const {},
          policies: const {},
          createdByOrganizationAdmin: false,
        ),
      ],
    );

    test('keeps the natural order when the toggle is off', () {
      expect(sortRuleIndices(model, [0, 1, 2], sortByLastModified: false), [
        0,
        1,
        2,
      ]);
    });

    test('sorts rules by last modification date when the toggle is on', () {
      expect(sortRuleIndices(model, [0, 1, 2], sortByLastModified: true), [
        1,
        0,
        2,
      ]);
    });
  });
}
