import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart' as fp;
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'models/rules_model.dart';

const Color _editorBackground = Color(0xFF1E1E1E);
const Color _panelBackground = Color(0xFF252526);
const Color _panelBorder = Color(0xFF3C3C3C);
//const Color _mutedText = Color(0xFF9E9E9E);

/// Enum representing the app's data state
enum AppState { loaded, unloaded }

List<int> sortRuleIndices(
  AutomationRuleList model,
  List<int> indices, {
  required bool sortByLastModified,
}) {
  if (!sortByLastModified) {
    return List<int>.from(indices);
  }

  final sorted = List<int>.from(indices);
  sorted.sort((a, b) {
    final ruleA = model.items[a];
    final ruleB = model.items[b];
    final dateA = DateTime.tryParse(ruleA.lastChangeDate);
    final dateB = DateTime.tryParse(ruleB.lastChangeDate);

    final comparableA = dateA ?? DateTime.fromMillisecondsSinceEpoch(0);
    final comparableB = dateB ?? DateTime.fromMillisecondsSinceEpoch(0);

    final byDate = comparableB.compareTo(comparableA);
    if (byDate != 0) {
      return byDate;
    }

    return a.compareTo(b);
  });

  return sorted;
}

String formatRuleDate(String rawDate) {
  if (rawDate.trim().isEmpty) {
    return 'Unknown';
  }

  final date = DateTime.tryParse(rawDate);
  if (date == null) {
    return rawDate;
  }

  return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

Map<String, Set<String>> parseRuleTags(Map<String, dynamic> json) {
  final ruleTags = <String, Set<String>>{};
  final items = json['items'];
  if (items is! List) return ruleTags;

  for (final item in items) {
    if (item is! Map) continue;
    final labelName = item['labelName'];
    final ruleIds = item['ruleIds'];
    final ids = ruleIds is Map ? ruleIds['items'] : null;
    if (labelName is! String || ids is! List) continue;

    for (final ruleId in ids) {
      if (ruleId is String) {
        ruleTags.putIfAbsent(ruleId, () => <String>{}).add(labelName);
      }
    }
  }

  return ruleTags;
}

String sanitizeExportFileName(String value) {
  final sanitized = value
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .trim()
      .replaceAll(RegExp(r'[. ]+$'), '');
  return sanitized.isEmpty ? 'automation-rule' : sanitized;
}

String buildJavaScriptExport(AutomationRule rule, Set<String> ruleTags) {
  final output = StringBuffer();
  final description = rule.description.trim().isEmpty
      ? 'None'
      : rule.description.trim().replaceAll('\n', ' ');
  final name = rule.name.trim().isEmpty ? 'None' : rule.name.trim();
  final tags = ruleTags.toList()..sort();

  output.writeln('// Automation Rule');
  output.writeln('// ID: ${rule.id}');
  output.writeln('// Name: $name');
  output.writeln('// Description: $description');
  output.writeln('// Last modified: ${formatRuleDate(rule.lastChangeDate)}');
  output.writeln('// Tags: ${tags.isEmpty ? 'None' : tags.join(', ')}');
  output.writeln();

  final scripts = rule.pipeline
      .where((stage) => stage.script != null)
      .map((stage) => stage.script!)
      .toList();
  for (var scriptIndex = 0; scriptIndex < scripts.length; scriptIndex++) {
    if (scripts.length > 1) {
      output.writeln('// Script ${scriptIndex + 1}');
    }
    output.writeln(scripts[scriptIndex]);
    output.writeln();
  }

  return output.toString();
}

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    final base = ThemeData.dark();
    return MaterialApp(
      title: 'Automation Rules Viewer',
      theme: base.copyWith(
        scaffoldBackgroundColor: _editorBackground,
        canvasColor: _editorBackground,
        cardColor: _panelBackground,
        dividerColor: _panelBorder,
        primaryColor: Colors.deepPurple,
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: Colors.deepPurple,
        ),
        textTheme: base.textTheme.apply(
          bodyColor: Colors.white,
          displayColor: Colors.white,
        ),
      ),
      home: const RuleViewerHomePage(title: 'Automation Rules Viewer'),
      debugShowCheckedModeBanner: false,
    );
  }
}

class RuleViewerHomePage extends StatefulWidget {
  const RuleViewerHomePage({super.key, required this.title});

  // This widget is the home page of your application. It is stateful, meaning
  // that it has a State object (defined below) that contains fields that affect
  // how it looks.

  // This class is the configuration for the state. It holds the values (in this
  // case the title) provided by the parent (in this case the App widget) and
  // used by the build method of the State. Fields in a Widget subclass are
  // always marked "final".

  final String title;

  @override
  State<RuleViewerHomePage> createState() => _RuleViewerHomePageState();
}

class _RuleViewerHomePageState extends State<RuleViewerHomePage> {
  /// The loaded automation rules model, null when unloaded
  AutomationRuleList? _rulesModel;

  /// Currently selected rule index
  int? _selectedRuleIndex;

  /// Loaded filename
  String? _loadedFileName;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _searchPanelOpen = false;
  bool _sortByLastModified = false;
  Map<String, Set<String>> _ruleTags = {};
  Set<String> _selectedTags = {};
  String? _loadedTagFileName;

  // Get a filtered list of rule indices based on the search query
  List<int> _calculateVisibleRuleIndices(String query) {
    final model = getRulesModel();
    if (model == null) return [];

    final normalized = query.trim().toLowerCase();
    final baseIndices = normalized.isEmpty
        ? List<int>.generate(model.items.length, (index) => index)
        : model.items
              .asMap()
              .entries
              .where(
                (entry) => entry.value.pipeline.any((stage) {
                  final script = stage.script;
                  return script != null &&
                      script.toLowerCase().contains(normalized);
                }),
              )
              .map((entry) => entry.key)
              .toList();

    final tagFilteredIndices = _selectedTags.isEmpty
        ? baseIndices
        : baseIndices.where((index) {
            final ruleTags =
                _ruleTags[model.items[index].id] ?? const <String>{};
            return _selectedTags.any(ruleTags.contains);
          }).toList();

    return sortRuleIndices(
      model,
      tagFilteredIndices,
      sortByLastModified: _sortByLastModified,
    );
  }

  List<int> get _visibleRuleIndices =>
      _calculateVisibleRuleIndices(_searchQuery);

  void _updateSearchQuery(String query) {
    final normalized = query.trim();
    final visible = _calculateVisibleRuleIndices(normalized);

    setState(() {
      _searchQuery = normalized;
      if (_selectedRuleIndex == null || !visible.contains(_selectedRuleIndex)) {
        _selectedRuleIndex = visible.isNotEmpty ? visible.first : null;
      }
    });
  }

  void _applySearch() {
    _updateSearchQuery(_searchController.text);
  }

  AutomationRuleList? getRulesModel() {
    return _rulesModel;
  }

  /// Get the current app state based on whether a model is loaded
  AppState get _appState =>
      getRulesModel() != null ? AppState.loaded : AppState.unloaded;

  /// Get the currently selected rule
  AutomationRule? get _selectedRule {
    if (getRulesModel() == null || _selectedRuleIndex == null) return null;
    if (_selectedRuleIndex! >= getRulesModel()!.items.length) return null;
    return getRulesModel()!.items[_selectedRuleIndex!];
  }

  /// Load a model (typically from JSON)
  void _loadModel(AutomationRuleList model, {String? fileName}) {
    setState(() {
      _rulesModel = model;
      _selectedRuleIndex = model.items.isNotEmpty ? 0 : null;
      _loadedFileName = fileName;
    });
  }

  /// Unload the current model
  void _unloadModel() {
    setState(() {
      _rulesModel = null;
      _selectedRuleIndex = null;
      _loadedFileName = null;
      _ruleTags = {};
      _selectedTags = {};
      _loadedTagFileName = null;
    });
  }

  List<String> get _availableTags {
    return _ruleTags.values.expand((tags) => tags).toSet().toList()..sort();
  }

  void _updateSelectedTags(Set<String> tags) {
    setState(() {
      _selectedTags = tags;
      final visible = _calculateVisibleRuleIndices(_searchQuery);
      if (_selectedRuleIndex == null || !visible.contains(_selectedRuleIndex)) {
        _selectedRuleIndex = visible.isNotEmpty ? visible.first : null;
      }
    });
  }

  Future<void> _showTagSelection() async {
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (context) {
        final draft = Set<String>.from(_selectedTags);
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Filter by tags'),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: _availableTags.map((tag) {
                      return CheckboxListTile(
                        value: draft.contains(tag),
                        title: Text(tag),
                        controlAffinity: ListTileControlAffinity.leading,
                        onChanged: (checked) {
                          setDialogState(() {
                            if (checked == true) {
                              draft.add(tag);
                            } else {
                              draft.remove(tag);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, draft),
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );

    if (selected != null) {
      _updateSelectedTags(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayTitle = _loadedFileName != null
        ? 'Automation Rules Viewer: $_loadedFileName'
        : widget.title;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text(displayTitle),
      ),
      body: _buildBody(),
      floatingActionButton: _buildFloatingActionButton(),
    );
  }

  /// Build the body based on the current app state
  Widget _buildBody() {
    if (_appState == AppState.unloaded) {
      return _buildUnloadedState();
    } else {
      return _buildLoadedState();
    }
  }

  /// UI for unloaded state
  Widget _buildUnloadedState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.upload_file, size: 64, color: Colors.grey),
          const SizedBox(height: 16),
          const Text('No model loaded', style: TextStyle(fontSize: 18)),
          const SizedBox(height: 8),
          const Text(
            'Load a JSON file to get started',
            style: TextStyle(color: Colors.grey),
          ),
        ],
      ),
    );
  }

  /// UI for loaded state - three section layout
  Widget _buildLoadedState() {
    return Column(
      children: [
        // Top section: Rule selector
        _buildRuleSelector(),
        // Main section: Split into left (JSON + params) and right (script)
        Expanded(
          child: Row(
            children: [
              // Left side: JSON and parameters
              Expanded(
                child: Column(
                  children: [
                    // Top left: Raw JSON
                    Expanded(child: _buildJsonDisplay()),
                    // Divider
                    Container(height: 1, color: Colors.grey[300]),
                    // Bottom left: Parameters
                    Expanded(child: _buildParametersDisplay()),
                  ],
                ),
              ),
              // Divider
              Container(width: 1, color: Colors.grey[300]),
              // Right side: Script
              Expanded(child: _buildScriptDisplay()),
            ],
          ),
        ),
      ],
    );
  }

  /// Build the rule selector dropdown at the top
  Widget _buildRuleSelector() {
    if (getRulesModel() == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('No rules available'),
      );
    }

    final visibleIndices = _visibleRuleIndices;
    final hasMatches = visibleIndices.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _searchPanelOpen = !_searchPanelOpen),
            child: Row(
              children: [
                const Icon(Icons.search, color: Colors.white),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Search scripts',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Icon(
                  _searchPanelOpen ? Icons.expand_less : Icons.expand_more,
                  color: Colors.white,
                ),
              ],
            ),
          ),
          if (_searchPanelOpen)
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Search script text',
                        hintStyle: const TextStyle(color: Colors.white54),
                        filled: true,
                        fillColor: Theme.of(context).cardColor,
                        border: OutlineInputBorder(
                          borderSide: BorderSide(
                            color: Theme.of(context).dividerColor,
                          ),
                        ),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.search, color: Colors.white),
                          onPressed: _applySearch,
                        ),
                      ),
                      onSubmitted: (_) => _applySearch(),
                    ),
                  ),
                  if (_searchQuery.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.clear, color: Colors.white),
                      onPressed: () {
                        _searchController.clear();
                        _updateSearchQuery('');
                      },
                    ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Sort by date'),
              const SizedBox(width: 8),
              Switch(
                value: _sortByLastModified,
                onChanged: (value) {
                  setState(() {
                    _sortByLastModified = value;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _loadTagFile,
                icon: const Icon(Icons.label_outline),
                label: Text(
                  _loadedTagFileName == null ? 'Load tags' : 'Reload tags',
                ),
              ),
              if (_availableTags.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: _showTagSelection,
                  icon: const Icon(Icons.filter_list),
                  label: Text(
                    _selectedTags.isEmpty
                        ? 'Filter by tag'
                        : 'Tags: ${_selectedTags.length}',
                  ),
                ),
              if (_selectedTags.isNotEmpty)
                TextButton(
                  onPressed: () => _updateSelectedTags({}),
                  child: const Text('Clear tag filter'),
                ),
              OutlinedButton.icon(
                onPressed: _exportScripts,
                icon: const Icon(Icons.download),
                label: const Text('Export scripts'),
              ),
            ],
          ),
          if (_loadedTagFileName != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Tags loaded from $_loadedTagFileName',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          const SizedBox(height: 12),
          if (!hasMatches)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                getRulesModel()!.items.isEmpty
                    ? 'No rules available'
                    : 'No matching scripts found',
                style: const TextStyle(color: Colors.white70),
              ),
            )
          else
            Row(
              children: [
                const Text('Select Rule:'),
                const SizedBox(width: 16),
                Expanded(
                  child: DropdownButton<int>(
                    isExpanded: true,
                    itemHeight: null,
                    value: _selectedRuleIndex,
                    items: visibleIndices.map((index) {
                      final rule = getRulesModel()!.items[index];
                      final displayName = rule.description.isNotEmpty
                          ? rule.description
                          : 'Rule $index';
                      final lastModified = formatRuleDate(rule.lastChangeDate);
                      final ruleTags =
                          (_ruleTags[rule.id] ?? const <String>{}).toList()
                            ..sort();
                      return DropdownMenuItem<int>(
                        value: index,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(displayName),
                                  Text(
                                    'Modified: $lastModified',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (ruleTags.isNotEmpty)
                              Flexible(
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 8),
                                  child: Wrap(
                                    alignment: WrapAlignment.end,
                                    spacing: 2,
                                    runSpacing: 1,
                                    children: ruleTags.map((tag) {
                                      return Chip(
                                        label: Text(tag),
                                        labelStyle: const TextStyle(
                                          fontSize: 10,
                                          color: Colors.white,
                                        ),
                                        backgroundColor: Colors.deepPurple,
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: const VisualDensity(
                                          horizontal: -4,
                                          vertical: -4,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 2,
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    }).toList(),
                    dropdownColor: Theme.of(context).cardColor,
                    style: const TextStyle(color: Colors.white),
                    onChanged: (newIndex) {
                      if (newIndex != null) {
                        setState(() {
                          _selectedRuleIndex = newIndex;
                        });
                      }
                    },
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// Build the raw JSON display area
  Widget _buildJsonDisplay() {
    if (_selectedRule == null) {
      return const Center(child: Text('No rule selected'));
    }

    final jsonMap = _selectedRule!.toJson();
    final jsonString = const JsonEncoder.withIndent('  ').convert(jsonMap);

    return Container(
      color: Theme.of(context).cardColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Theme.of(context).dividerColor),
              ),
            ),
            child: const Text(
              'Rule JSON',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: HighlightView(
                  jsonString,
                  language: 'json',
                  theme: atomOneDarkTheme,
                  padding: const EdgeInsets.all(8),
                  textStyle: const TextStyle(
                    fontFamily: 'Courier New',
                    fontSize: 11,
                    color: Colors.white70,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Build the parameters display area
  Widget _buildParametersDisplay() {
    if (_selectedRule == null) {
      return const Center(child: Text('No rule selected'));
    }

    final rule = _selectedRule!;
    final params = rule.parameterValues;

    return Container(
      color: Theme.of(context).cardColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Theme.of(context).dividerColor),
              ),
            ),
            child: Text(
              'Parameters (${params.length})',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
          Expanded(
            child: params.isEmpty
                ? const Center(
                    child: Text(
                      'No parameters',
                      style: TextStyle(color: Color(0xFF9E9E9E)),
                    ),
                  )
                : SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: params.entries.map((entry) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.key,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                    color: Colors.white70,
                                  ),
                                ),
                                Text(
                                  entry.value.toString(),
                                  style: const TextStyle(
                                    fontFamily: 'Courier New',
                                    fontSize: 11,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildScriptText(String script) {
    if (_searchQuery.isEmpty) {
      return SelectableText(
        script,
        style: const TextStyle(
          fontFamily: 'Courier New',
          fontSize: 11,
          color: Colors.white70,
        ),
      );
    }

    final query = _searchQuery.toLowerCase();
    final matches = RegExp(
      RegExp.escape(query),
      caseSensitive: false,
    ).allMatches(script);
    if (matches.isEmpty) {
      return SelectableText(
        script,
        style: const TextStyle(
          fontFamily: 'Courier New',
          fontSize: 11,
          color: Colors.white70,
        ),
      );
    }

    final spans = <TextSpan>[];
    var lastEnd = 0;
    for (final match in matches) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: script.substring(lastEnd, match.start)));
      }
      spans.add(
        TextSpan(
          text: script.substring(match.start, match.end),
          style: const TextStyle(
            backgroundColor: Colors.yellow,
            color: Colors.black,
            fontFamily: 'Courier New',
            fontSize: 11,
          ),
        ),
      );
      lastEnd = match.end;
    }
    if (lastEnd < script.length) {
      spans.add(TextSpan(text: script.substring(lastEnd)));
    }

    return SelectableText.rich(
      TextSpan(
        style: const TextStyle(
          fontFamily: 'Courier New',
          fontSize: 11,
          color: Colors.white70,
        ),
        children: spans,
      ),
    );
  }

  /// Build the script display area
  Widget _buildScriptDisplay() {
    if (_selectedRule == null) {
      return const Center(child: Text('No rule selected'));
    }

    final rule = _selectedRule!;
    final script = rule.pipeline
        .where((stage) => stage.script != null)
        .map((stage) => stage.script!)
        .toList();

    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Theme.of(context).dividerColor),
              ),
            ),
            child: Text(
              'Scripts (${script.length})',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
          Expanded(
            child: script.isEmpty
                ? const Center(
                    child: Text(
                      'No scripts in pipeline',
                      style: TextStyle(color: Color(0xFF9E9E9E)),
                    ),
                  )
                : SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: script.length == 1
                          ? _buildScriptText(script[0])
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: List.generate(
                                script.length,
                                (index) => Padding(
                                  padding: const EdgeInsets.only(bottom: 16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Script ${index + 1}:',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      _buildScriptText(script[index]),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  /// Build the floating action button based on state
  Widget? _buildFloatingActionButton() {
    if (_appState == AppState.unloaded) {
      return FloatingActionButton(
        onPressed: () => _showLoadOptions(),
        tooltip: 'Load JSON',
        child: const Icon(Icons.add),
      );
    } else {
      return FloatingActionButton(
        onPressed: _unloadModel,
        tooltip: 'Unload',
        child: const Icon(Icons.close),
      );
    }
  }

  /// Show options for loading a model
  void _showLoadOptions() async {
    try {
      fp.FilePickerResult? result = await fp.FilePicker.pickFiles(
        type: fp.FileType.custom,
        allowedExtensions: ['json'],
        dialogTitle: 'Select JSON Rules File',
        withData: true,
      );

      if (result != null) {
        final file = result.files.single;
        if (file.bytes == null) {
          throw Exception('Unable to read selected file bytes.');
        }

        final contents = utf8.decode(file.bytes!);

        final json = jsonDecode(contents) as Map<String, dynamic>;
        final model = AutomationRuleList.fromJson(json);
        _loadModel(model, fileName: file.name);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Loaded ${model.items.length} rules')),
          );
        }
      }
    } catch (e) {
      debugPrint('Error loading file: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error loading file: $e')));
      }
    }
  }

  void _loadTagFile() async {
    try {
      final result = await fp.FilePicker.pickFiles(
        type: fp.FileType.custom,
        allowedExtensions: ['json'],
        dialogTitle: 'Select JSON Tags File',
        withData: true,
      );

      if (result != null) {
        final file = result.files.single;
        if (file.bytes == null) {
          throw Exception('Unable to read selected file bytes.');
        }

        final json =
            jsonDecode(utf8.decode(file.bytes!)) as Map<String, dynamic>;
        final ruleTags = parseRuleTags(json);
        final availableTags = ruleTags.values.expand((tags) => tags).toSet();
        final selectedTags = _selectedTags.intersection(availableTags);
        setState(() {
          _ruleTags = ruleTags;
          _selectedTags = selectedTags;
          _loadedTagFileName = file.name;
        });

        final visible = _calculateVisibleRuleIndices(_searchQuery);
        if (_selectedRuleIndex == null ||
            !visible.contains(_selectedRuleIndex)) {
          setState(() {
            _selectedRuleIndex = visible.isNotEmpty ? visible.first : null;
          });
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Loaded ${availableTags.length} tags')),
          );
        }
      }
    } catch (e) {
      debugPrint('Error loading tags file: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error loading tags file: $e')));
      }
    }
  }

  Future<void> _exportScripts() async {
    final model = getRulesModel();
    if (model == null || model.items.isEmpty) return;

    final ruleIndices = _loadedTagFileName == null
        ? sortRuleIndices(
            model,
            List<int>.generate(model.items.length, (index) => index),
            sortByLastModified: _sortByLastModified,
          )
        : _visibleRuleIndices;
    if (ruleIndices.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No matching ARs to export')),
        );
      }
      return;
    }

    try {
      final directoryPath = await fp.FilePicker.getDirectoryPath(
        dialogTitle: 'Select Export Folder',
      );
      if (directoryPath == null) return;

      final usedNames = <String, int>{};
      for (final index in ruleIndices) {
        final rule = model.items[index];
        final name = rule.name.trim().isEmpty
            ? (rule.description.trim().isEmpty ? rule.id : rule.description)
            : rule.name;
        final baseName = sanitizeExportFileName(name);
        final occurrence = (usedNames[baseName] ?? 0) + 1;
        usedNames[baseName] = occurrence;
        final fileName = occurrence == 1
            ? '$baseName.js'
            : '$baseName ($occurrence).js';
        final file = File('$directoryPath${Platform.pathSeparator}$fileName');
        final contents = buildJavaScriptExport(
          rule,
          _ruleTags[rule.id] ?? const <String>{},
        );
        await file.writeAsBytes(Uint8List.fromList(utf8.encode(contents)));
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Exported ${ruleIndices.length} ARs to $directoryPath',
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('Error exporting scripts: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error exporting scripts: $e')));
      }
    }
  }
}
