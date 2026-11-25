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
    required this.onReconnect,
    this.onEditOther,
    this.showZapret = true,
    this.onExpand,
    this.canvasHeight = 190,
  });
  final RoutingPolicy policy;
  final List<VlessProfile> profiles;
  final Future<void> Function(String, NodePosition) onMove;
  final void Function(RoutePath) onEdit;
  final Future<void> Function(String, ExitKind, String?) onReconnect;
  final VoidCallback? onEditOther;
  final bool showZapret;
  final VoidCallback? onExpand;
  final double canvasHeight;

  @override
  State<RoutingCanvas> createState() => _RoutingCanvasState();
}

class _RoutingCanvasState extends State<RoutingCanvas> {
  final _transform = TransformationController();
  final _draft = <String, Offset>{};
  bool _draggingNode = false;
  String? _connectingPath;
  final _viewport = GlobalKey();

  Future<void> _connect(String pathId, String endpoint) async {
    try {
      final exit = endpoint == 'exit:direct'
          ? ExitKind.direct
          : endpoint == 'exit:block'
          ? ExitKind.block
          : ExitKind.vless;
      await widget.onReconnect(
        pathId,
        exit,
        exit == ExitKind.vless
            ? endpoint.substring('exit:vless:'.length)
            : null,
      );
      if (mounted) setState(() => _connectingPath = null);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  static const _nodeSize = Size(170, 64);

  void _zoom(double factor) {
    final size = _viewport.currentContext!.size!;
    final center = Offset(size.width / 2, size.height / 2);
    final scene = _transform.toScene(center);
    final scale = (_transform.value.entry(0, 0) * factor).clamp(.01, 2.0);
    _transform.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(
        center.dx - scene.dx * scale,
        center.dy - scene.dy * scale,
        0,
      );
  }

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
    add(otherRoutingNodeId, 'Other', Offset(230, 30 + paths.length * 150));
    links.add(('pc', otherRoutingNodeId));
    String fallback = 'exit:${widget.policy.defaultExit.name}';
    if (widget.policy.defaultExit == ExitKind.vless) {
      final proxy = 'exit:vless:${widget.policy.defaultProfileId}';
      fallback = nodes.containsKey(proxy) ? proxy : 'missing:other-proxy';
      if (fallback != proxy) {
        add(
          fallback,
          'Proxy profile required',
          Offset(640, 230 + widget.profiles.length * 90),
        );
      }
    }
    if (nodes.containsKey(fallback)) links.add((otherRoutingNodeId, fallback));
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
        if (!widget.showZapret) continue;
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
            IconButton(
              tooltip: 'Zoom out',
              onPressed: () => _zoom(1 / 1.25),
              icon: const Icon(Icons.remove),
            ),
            IconButton(
              tooltip: 'Zoom in',
              onPressed: () => _zoom(1.25),
              icon: const Icon(Icons.add),
            ),
            const Spacer(),
            if (widget.onExpand != null)
              IconButton(
                tooltip: 'Expand graph',
                onPressed: widget.onExpand,
                icon: const Icon(Icons.open_in_full),
              ),
            IconButton(
              tooltip: 'Fit graph',
              onPressed: () {
                final size = _viewport.currentContext!.size!;
                final scale =
                    (size.width / width < size.height / height
                            ? size.width / width
                            : size.height / height)
                        .clamp(.01, 2.0);
                _transform.value = Matrix4.diagonal3Values(scale, scale, 1);
              },
              icon: const Icon(Icons.fit_screen),
            ),
            IconButton(
              tooltip: 'Reset graph view',
              onPressed: () => _transform.value = Matrix4.identity(),
              icon: const Icon(Icons.center_focus_strong),
            ),
          ],
        ),
        SizedBox(
          key: _viewport,
          height: widget.canvasHeight,
          child: ClipRect(
            child: InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              panEnabled: !_draggingNode,
              alignment: Alignment.topLeft,
              minScale: .01,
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
                                details.delta / _transform.value.entry(0, 0);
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
                              style: OutlinedButton.styleFrom(
                                disabledForegroundColor: const Color(
                                  0xFFFFBF5D,
                                ),
                              ),
                              onPressed: entry.key == otherRoutingNodeId
                                  ? widget.onEditOther
                                  : entry.value.path == null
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
                    for (final entry in nodes.entries)
                      if (entry.key.startsWith('exit:'))
                        Positioned(
                          left: entry.value.position.dx - 18,
                          top: entry.value.position.dy + 14,
                          child: DragTarget<String>(
                            onAcceptWithDetails: (details) =>
                                _connect(details.data, entry.key),
                            builder: (context, candidates, rejected) =>
                                IconButton(
                                  tooltip: 'Connect to ${entry.value.label}',
                                  onPressed: _connectingPath == null
                                      ? null
                                      : () => _connect(
                                          _connectingPath!,
                                          entry.key,
                                        ),
                                  icon: Icon(
                                    Icons.input,
                                    color:
                                        candidates.isNotEmpty ||
                                            _connectingPath != null
                                        ? const Color(0xFFFFBF5D)
                                        : null,
                                  ),
                                ),
                          ),
                        )
                      else if (entry.key == otherRoutingNodeId ||
                          (entry.value.path != null &&
                              (analyzePath(entry.value.path!).processor?.id ??
                                      analyzePath(entry.value.path!)
                                          .selector
                                          .id) ==
                                  entry.key))
                        Positioned(
                          left: entry.value.position.dx + 150,
                          top: entry.value.position.dy + 14,
                          child: Draggable<String>(
                            data: entry.value.path?.id ?? otherRoutingNodeId,
                            feedback: const Material(child: Icon(Icons.link)),
                            child: IconButton(
                              tooltip:
                                  'Reconnect ${entry.value.path?.name ?? 'Other'}',
                              onPressed: () => setState(
                                () => _connectingPath =
                                    entry.value.path?.id ?? otherRoutingNodeId,
                              ),
                              icon: const Icon(Icons.link),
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
