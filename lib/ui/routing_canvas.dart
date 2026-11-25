import 'package:material_ui/material_ui.dart';

import '../domain/policy.dart';
import '../domain/profile.dart';
import '../domain/service_groups.dart';

class RoutingCanvas extends StatefulWidget {
  const RoutingCanvas({
    super.key,
    required this.policy,
    required this.profiles,
    required this.onMove,
    required this.onEdit,
  });
  final RoutingPolicy policy;
  final List<VlessProfile> profiles;
  final Future<void> Function(String, NodePosition) onMove;
  final void Function(RoutePath) onEdit;

  @override
  State<RoutingCanvas> createState() => _RoutingCanvasState();
}

class _RoutingCanvasState extends State<RoutingCanvas> {
  final _transform = TransformationController();
  final _draft = <String, Offset>{};
  bool _draggingNode = false;
  static const _nodeSize = Size(170, 64);

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nodes =
        <String, ({String label, Offset position, RoutePath? path})>{};
    final links = <(String, String)>[];
    void add(String id, String label, Offset fallback, [RoutePath? path]) {
      final saved = widget.policy.nodePositions[id];
      nodes[id] = (
        label: label,
        position:
            _draft[id] ?? (saved == null ? fallback : Offset(saved.x, saved.y)),
        path: path,
      );
    }

    add('pc', 'PC', const Offset(20, 130));
    add('exit:direct', 'Direct', const Offset(640, 30));
    add('exit:block', 'Block', const Offset(640, 130));
    for (var i = 0; i < widget.profiles.length; i++) {
      final profile = widget.profiles[i];
      add(
        'exit:vless:${profile.id}',
        'Proxy: ${profile.name}',
        Offset(640, 230 + i * 90),
      );
    }
    final paths = [...widget.policy.paths]
      ..sort((a, b) => a.priority.compareTo(b.priority));
    for (var i = 0; i < paths.length; i++) {
      final path = paths[i];
      final analysis = analyzePath(path);
      final selector = analysis.selector;
      add(
        selector.id,
        '${path.enabled ? '' : 'Disabled: '}${path.name}\n${selector.conditions.map((c) => c.kind == ConditionKind.serviceGroup ? 'service:${serviceGroupById(c.value)?.name ?? c.value}' : '${c.kind.name}:${c.value}').join(' AND ')}',
        Offset(230, 30 + i * 150),
        path,
      );
      links.add(('pc', selector.id));
      var previous = selector.id;
      if (analysis.processor case final processor?) {
        add(processor.id, 'Zapret', Offset(440, 100 + i * 150), path);
        links.add((previous, processor.id));
        previous = processor.id;
      }
      final exit = analysis.exit;
      final target = exit.exit == ExitKind.vless
          ? 'exit:vless:${exit.profileId}'
          : 'exit:${exit.exit!.name}';
      if (nodes.containsKey(target)) links.add((previous, target));
    }
    var width = 900.0;
    var height = 500.0;
    for (final node in nodes.values) {
      if (node.position.dx + 220 > width) width = node.position.dx + 220;
      if (node.position.dy + 110 > height) height = node.position.dy + 110;
    }
    return Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Drag nodes to arrange. Tap a path node to edit.'),
            ),
            IconButton(
              tooltip: 'Reset graph view',
              onPressed: () => _transform.value = Matrix4.identity(),
              icon: const Icon(Icons.center_focus_strong),
            ),
          ],
        ),
        SizedBox(
          height: 220,
          child: ClipRect(
            child: InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              panEnabled: !_draggingNode,
              alignment: Alignment.topLeft,
              minScale: .25,
              maxScale: 2,
              child: SizedBox(
                width: width,
                height: height,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _Edges([
                          for (final link in links)
                            (
                              nodes[link.$1]!.position +
                                  Offset(_nodeSize.width, _nodeSize.height / 2),
                              nodes[link.$2]!.position +
                                  Offset(0, _nodeSize.height / 2),
                            ),
                        ]),
                      ),
                    ),
                    for (final entry in nodes.entries)
                      Positioned(
                        left: entry.value.position.dx,
                        top: entry.value.position.dy,
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          key: ValueKey('canvas-node:${entry.key}'),
                          onPointerDown: (_) =>
                              setState(() => _draggingNode = true),
                          onPointerCancel: (_) => setState(() {
                            _draggingNode = false;
                            _draft.remove(entry.key);
                          }),
                          onPointerMove: (details) => setState(() {
                            final next =
                                (_draft[entry.key] ?? entry.value.position) +
                                details.delta /
                                    _transform.value.getMaxScaleOnAxis();
                            _draft[entry.key] = Offset(
                              next.dx.clamp(0, 9800),
                              next.dy.clamp(0, 9800),
                            );
                          }),
                          onPointerUp: (_) async {
                            setState(() => _draggingNode = false);
                            final position = _draft[entry.key];
                            if (position == null) return;
                            try {
                              await widget.onMove(
                                entry.key,
                                NodePosition(position.dx, position.dy),
                              );
                            } catch (error) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('$error')),
                                );
                              }
                            } finally {
                              if (mounted) {
                                setState(() => _draft.remove(entry.key));
                              }
                            }
                          },
                          child: SizedBox.fromSize(
                            size: _nodeSize,
                            child: OutlinedButton(
                              onPressed: entry.value.path == null
                                  ? null
                                  : () => widget.onEdit(entry.value.path!),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    entry.value.label.split('\n').first,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (entry.value.label.contains('\n'))
                                    Text(
                                      entry.value.label.split('\n').last,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Edges extends CustomPainter {
  _Edges(this.edges);
  final List<(Offset, Offset)> edges;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFFBF5D)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (final (start, end) in edges) {
      canvas.drawPath(
        Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(
            start.dx + 65,
            start.dy,
            end.dx - 65,
            end.dy,
            end.dx,
            end.dy,
          ),
        paint,
      );
      canvas.drawPath(
        Path()
          ..moveTo(end.dx - 8, end.dy - 5)
          ..lineTo(end.dx, end.dy)
          ..lineTo(end.dx - 8, end.dy + 5),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Edges oldDelegate) => true;
}
