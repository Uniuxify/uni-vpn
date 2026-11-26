import 'package:material_ui/material_ui.dart';

import '../application/traffic_log.dart';

class TrafficLogScreen extends StatefulWidget {
  const TrafficLogScreen({super.key, required this.log});

  final TrafficLog log;

  @override
  State<TrafficLogScreen> createState() => _TrafficLogScreenState();
}

class _TrafficLogScreenState extends State<TrafficLogScreen> {
  bool _showTime = false;
  bool _captureMatchingOnly = false;
  String _destinationFilter = '';
  String? _routeFilter;

  bool get _hasFilter => _destinationFilter.isNotEmpty || _routeFilter != null;

  void _updateFilters(VoidCallback update) {
    setState(() {
      update();
      if (!_hasFilter) _captureMatchingOnly = false;
    });
    widget.log.setCaptureFilter(
      destination: _captureMatchingOnly ? _destinationFilter : '',
      route: _captureMatchingOnly ? _routeFilter : null,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.log.setRecording(true);
  }

  @override
  void dispose() {
    widget.log.setRecording(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Live traffic logs')),
    body: ListenableBuilder(
      listenable: widget.log,
      builder: (context, _) {
        final entries = widget.log.entries;
        final visibleEntries = !_hasFilter
            ? entries
            : entries
                  .where(
                    (entry) => entry.matchesFilters(
                      destinationQuery: _destinationFilter,
                      routeFilter: _routeFilter,
                    ),
                  )
                  .toList(growable: false);
        final colors = Theme.of(context).colorScheme;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              title: const Text('Show time'),
              value: _showTime,
              onChanged: (value) => setState(() => _showTime = value),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                decoration: const InputDecoration(
                  labelText: 'Filter destinations',
                  hintText: 'Host, IP, port, or protocol',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (value) => _updateFilters(
                  () => _destinationFilter = value.trim().toLowerCase(),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: DropdownButtonFormField<String>(
                initialValue: '',
                decoration: const InputDecoration(labelText: 'Filter routes'),
                items: const [
                  DropdownMenuItem(value: '', child: Text('All routes')),
                  DropdownMenuItem(value: 'Direct', child: Text('Direct')),
                  DropdownMenuItem(value: 'Proxy', child: Text('Proxy')),
                  DropdownMenuItem(value: 'Block', child: Text('Block')),
                  DropdownMenuItem(
                    value: 'Zapret → Direct',
                    child: Text('Zapret → Direct'),
                  ),
                  DropdownMenuItem(
                    value: 'Zapret → Proxy',
                    child: Text('Zapret → Proxy'),
                  ),
                ],
                onChanged: (value) => _updateFilters(
                  () => _routeFilter = value == '' ? null : value,
                ),
              ),
            ),
            CheckboxListTile(
              title: const Text('Capture matching traffic only'),
              dense: true,
              value: _captureMatchingOnly,
              onChanged: !_hasFilter
                  ? null
                  : (enabled) => _updateFilters(
                      () => _captureMatchingOnly = enabled == true,
                    ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Newest first. Up to 500 connections while this screen is open.',
                    ),
                  ),
                  TextButton(
                    onPressed: entries.isEmpty ? null : widget.log.clear,
                    child: const Text('Clear logs'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? const Center(child: Text('Waiting for Xray traffic…'))
                  : visibleEntries.isEmpty
                  ? const Center(child: Text('No matching connections.'))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      itemCount: visibleEntries.length,
                      itemBuilder: (context, index) {
                        final entry = visibleEntries[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_showTime)
                                Text(
                                  '[${entry.timestamp}]',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              SelectableText(entry.destination),
                              Text(
                                entry.route,
                                style: TextStyle(color: colors.primary),
                              ),
                              if (entry.proxyName case final name?)
                                Text(
                                  'Proxy profile $name',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    ),
  );
}
