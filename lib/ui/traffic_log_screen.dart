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
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final entry = entries[index];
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
