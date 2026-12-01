import 'package:material_ui/material_ui.dart';

import '../application/app_controller.dart';
import '../application/traffic_log.dart';

class TrafficLogScreen extends StatefulWidget {
  const TrafficLogScreen({
    super.key,
    required this.log,
    required this.controller,
  });

  final TrafficLog log;
  final AppController controller;

  @override
  State<TrafficLogScreen> createState() => _TrafficLogScreenState();
}

class _TrafficLogScreenState extends State<TrafficLogScreen> {
  bool _showTime = false;
  String _destinationFilter = '';
  String? _routeFilter;

  bool get _hasFilter => _destinationFilter.isNotEmpty || _routeFilter != null;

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
      listenable: Listenable.merge([widget.log, widget.controller]),
      builder: (context, _) {
        final entries = widget.log.entries;
        final showEvents = _routeFilter == 'xray-events';
        final events = widget.controller.coreDiagnostics;
        final off =
            widget.controller.status == ConnectionStatus.disconnected ||
            widget.controller.status == ConnectionStatus.error;
        final empty = (showEvents ? events.isEmpty : entries.isEmpty) && off
            ? 'Connection is off. Nothing to log.'
            : 'No records';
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
            if (!showEvents)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  decoration: const InputDecoration(
                    labelText: 'Filter destinations',
                    hintText: 'Host, IP, port, or protocol',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) => setState(
                    () => _destinationFilter = value.trim().toLowerCase(),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: DropdownButtonFormField<String>(
                initialValue: '',
                decoration: const InputDecoration(labelText: 'Filter routes'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('All routes')),
                  const DropdownMenuItem(
                    value: 'xray-events',
                    child: Text('Xray events'),
                  ),
                  const DropdownMenuItem(
                    value: 'Direct',
                    child: Text('Direct'),
                  ),
                  const DropdownMenuItem(value: 'Proxy', child: Text('Proxy')),
                  const DropdownMenuItem(value: 'Block', child: Text('Block')),
                  if (!widget.controller.isAndroid) ...const [
                    DropdownMenuItem(
                      value: 'Zapret → Direct',
                      child: Text('Zapret → Direct'),
                    ),
                    DropdownMenuItem(
                      value: 'Zapret → Proxy',
                      child: Text('Zapret → Proxy'),
                    ),
                  ],
                ],
                onChanged: (value) =>
                    setState(() => _routeFilter = value == '' ? null : value),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Expanded(child: Text('Newest first')),
                  TextButton(
                    onPressed: showEvents
                        ? events.isEmpty
                              ? null
                              : widget.controller.clearCoreDiagnostics
                        : entries.isEmpty
                        ? null
                        : widget.log.clear,
                    child: const Text('Clear logs'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: (showEvents ? events.isEmpty : visibleEntries.isEmpty)
                  ? Center(
                      child: Text(
                        empty,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.grey,
                          fontSize: 17,
                        ),
                      ),
                    )
                  : showEvents
                  ? ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        for (final event in events)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: Text(
                              [
                                if (_showTime)
                                  '[${event.lastSeen.toLocal().toIso8601String().substring(0, 16).replaceFirst('T', ' ')}]',
                                '${event.issue.message} (${event.count})',
                              ].join(' '),
                            ),
                          ),
                      ],
                    )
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
