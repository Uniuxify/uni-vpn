import 'service_groups.dart';

import 'dart:convert';

import 'ip_address.dart';

enum ConditionKind {
  domain,
  domainSuffix,
  ip,
  cidr,
  geosite,
  geoip,
  serviceGroup,
  protocol,
  process;

  String get dimension => switch (this) {
    domain || domainSuffix || geosite || serviceGroup => 'domain',
    ip || cidr || geoip => 'ip',
    protocol => 'protocol',
    process => 'process',
  };
}

enum ExitKind { direct, block, vless }

enum NodeKind { source, selector, processor, exit }

bool sameRoutingPolicy(RoutingPolicy first, RoutingPolicy second) {
  final a = first.toJson()..remove('nodePositions');
  final b = second.toJson()..remove('nodePositions');
  return jsonEncode(a) == jsonEncode(b);
}

int _nextPathId = 0;

class Condition {
  const Condition(this.kind, this.value);
  final ConditionKind kind;
  final String value;

  Map<String, Object?> toJson() => {'kind': kind.name, 'value': value};
  factory Condition.fromJson(Map<String, dynamic> json) => Condition(
    ConditionKind.values.byName(json['kind'] as String),
    json['value'] as String,
  );
}

class GraphNode {
  const GraphNode({
    required this.id,
    required this.kind,
    required this.label,
    this.conditions = const [],
    this.processor,
    this.exit,
    this.profileId,
  });
  final String id;
  final NodeKind kind;
  final String label;
  final List<Condition> conditions;
  final String? processor;
  final ExitKind? exit;
  final String? profileId;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'label': label,
    'conditions': conditions.map((condition) => condition.toJson()).toList(),
    'processor': processor,
    'exit': exit?.name,
    'profileId': profileId,
  };

  factory GraphNode.fromJson(Map<String, dynamic> json) => GraphNode(
    id: json['id'] as String,
    kind: NodeKind.values.byName(json['kind'] as String),
    label: json['label'] as String,
    conditions: ((json['conditions'] as List?) ?? [])
        .map((item) => Condition.fromJson(item as Map<String, dynamic>))
        .toList(),
    processor: json['processor'] as String?,
    exit: json['exit'] == null
        ? null
        : ExitKind.values.byName(json['exit'] as String),
    profileId: json['profileId'] as String?,
  );
}

class GraphEdge {
  const GraphEdge(this.from, this.to);
  final String from;
  final String to;
  Map<String, Object?> toJson() => {'from': from, 'to': to};
  factory GraphEdge.fromJson(Map<String, dynamic> json) =>
      GraphEdge(json['from'] as String, json['to'] as String);
}

class RoutePath {
  const RoutePath({
    required this.id,
    required this.name,
    required this.enabled,
    required this.priority,
    required this.nodes,
    required this.edges,
  });
  final String id;
  final String name;
  final bool enabled;
  final int priority;
  final List<GraphNode> nodes;
  final List<GraphEdge> edges;

  RoutePath copyWith({bool? enabled, int? priority}) => RoutePath(
    id: id,
    name: name,
    enabled: enabled ?? this.enabled,
    priority: priority ?? this.priority,
    nodes: nodes,
    edges: edges,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    'priority': priority,
    'nodes': nodes.map((node) => node.toJson()).toList(),
    'edges': edges.map((edge) => edge.toJson()).toList(),
  };

  factory RoutePath.fromJson(Map<String, dynamic> json) => RoutePath(
    id: json['id'] as String,
    name: json['name'] as String,
    enabled: json['enabled'] as bool,
    priority: json['priority'] as int,
    nodes: (json['nodes'] as List)
        .map((item) => GraphNode.fromJson(item as Map<String, dynamic>))
        .toList(),
    edges: (json['edges'] as List)
        .map((item) => GraphEdge.fromJson(item as Map<String, dynamic>))
        .toList(),
  );
}

const otherRoutingNodeId = 'fallback:other';

class ZapretNode {
  const ZapretNode({
    required this.id,
    required this.name,
    this.exit = ExitKind.direct,
    this.profileId,
  });

  final String id;
  final String name;
  final ExitKind exit;
  final String? profileId;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'exit': exit.name,
    'profileId': profileId,
  };

  factory ZapretNode.fromJson(Map<String, dynamic> json) => ZapretNode(
    id: json['id'] as String,
    name: json['name'] as String,
    exit: ExitKind.values.byName(json['exit'] as String),
    profileId: json['profileId'] as String?,
  );
}

class RoutingPolicy {
  const RoutingPolicy({
    this.version = 1,
    this.defaultExit = ExitKind.direct,
    this.defaultProfileId,
    this.paths = const [],
    this.zapretNodes = const [],
    this.nodePositions = const {},
  });
  final int version;
  final ExitKind defaultExit;
  final String? defaultProfileId;
  final List<RoutePath> paths;
  final List<ZapretNode> zapretNodes;
  final Map<String, NodePosition> nodePositions;

  RoutingPolicy copyWith({
    List<RoutePath>? paths,
    List<ZapretNode>? zapretNodes,
  }) => RoutingPolicy(
    version: version,
    defaultExit: defaultExit,
    defaultProfileId: defaultProfileId,
    paths: paths ?? this.paths,
    zapretNodes: zapretNodes ?? this.zapretNodes,
    nodePositions: nodePositions,
  );

  RoutingPolicy withDefaultExit(ExitKind exit, {String? profileId}) =>
      RoutingPolicy(
        version: version,
        defaultExit: exit,
        defaultProfileId: exit == ExitKind.vless ? profileId : null,
        paths: paths,
        zapretNodes: zapretNodes,
        nodePositions: nodePositions,
      );

  Map<String, Object?> toJson() => {
    'version': version,
    'defaultExit': defaultExit.name,
    'defaultProfileId': defaultProfileId,
    'paths': paths.map((path) => path.toJson()).toList(),
    if (zapretNodes.isNotEmpty)
      'zapretNodes': zapretNodes.map((node) => node.toJson()).toList(),
    'nodePositions': nodePositions.map(
      (id, point) => MapEntry(id, point.toJson()),
    ),
  };

  factory RoutingPolicy.fromJson(Map<String, dynamic> json) => RoutingPolicy(
    version: json['version'] as int,
    defaultExit: ExitKind.values.byName(json['defaultExit'] as String),
    defaultProfileId: json['defaultProfileId'] as String?,
    paths: (json['paths'] as List)
        .map((item) => RoutePath.fromJson(item as Map<String, dynamic>))
        .toList(),
    zapretNodes: ((json['zapretNodes'] as List?) ?? [])
        .map((item) => ZapretNode.fromJson(item as Map<String, dynamic>))
        .toList(),
    nodePositions: ((json['nodePositions'] as Map<String, dynamic>?) ?? {}).map(
      (id, point) =>
          MapEntry(id, NodePosition.fromJson(point as Map<String, dynamic>)),
    ),
  );

  RoutingPolicy withNodePosition(String id, NodePosition position) {
    if (id.isEmpty ||
        !position.x.isFinite ||
        !position.y.isFinite ||
        position.x < 0 ||
        position.y < 0 ||
        position.x > 10000 ||
        position.y > 10000) {
      throw const FormatException('Invalid canvas position.');
    }
    return RoutingPolicy(
      version: version,
      defaultExit: defaultExit,
      defaultProfileId: defaultProfileId,
      paths: paths,
      zapretNodes: zapretNodes,
      nodePositions: {...nodePositions, id: position},
    );
  }

  List<ZapretNode> get availableZapretNodes {
    final nodes = {for (final node in zapretNodes) node.id: node};
    for (final path in paths) {
      final analysis = analyzePath(path);
      if (analysis.processor case final processor?) {
        nodes.putIfAbsent(
          processor.id,
          () => ZapretNode(
            id: processor.id,
            name: processor.label,
            exit: analysis.exit.exit!,
            profileId: analysis.exit.profileId,
          ),
        );
      }
    }
    return nodes.values.toList();
  }
}

RoutePath routeThroughZapret(RoutePath path, ZapretNode node) => createPath(
  name: path.name,
  conditions: analyzePath(path).selector.conditions,
  exit: node.exit,
  profileId: node.profileId,
  zapretNode: node,
  priority: path.priority,
  existingId: path.id,
).copyWith(enabled: path.enabled);

RoutePath routeToExit(RoutePath path, ExitKind exit, String? profileId) =>
    createPath(
      name: path.name,
      conditions: analyzePath(path).selector.conditions,
      exit: exit,
      profileId: profileId,
      priority: path.priority,
      existingId: path.id,
    ).copyWith(enabled: path.enabled);

RoutingPolicy setZapretNode(RoutingPolicy policy, ZapretNode node) =>
    policy.copyWith(
      zapretNodes: [
        ...policy.zapretNodes.where((item) => item.id != node.id),
        node,
      ],
      paths: [
        for (final path in policy.paths)
          if (analyzePath(path).processor?.id == node.id)
            routeThroughZapret(path, node)
          else
            path,
      ],
    );

class NodePosition {
  const NodePosition(this.x, this.y);
  final double x;
  final double y;

  Map<String, Object?> toJson() => {'x': x, 'y': y};
  factory NodePosition.fromJson(Map<String, dynamic> json) {
    final point = NodePosition(
      (json['x'] as num).toDouble(),
      (json['y'] as num).toDouble(),
    );
    if (!point.x.isFinite ||
        !point.y.isFinite ||
        point.x < 0 ||
        point.y < 0 ||
        point.x > 10000 ||
        point.y > 10000) {
      throw const FormatException('Invalid canvas position.');
    }
    return point;
  }
}

RoutingPolicy movePath(RoutingPolicy policy, String pathId, int direction) {
  if (direction != -1 && direction != 1) {
    throw ArgumentError.value(direction, 'direction', 'Use -1 or 1.');
  }
  final ordered = [...policy.paths]
    ..sort((a, b) => a.priority.compareTo(b.priority));
  final index = ordered.indexWhere((path) => path.id == pathId);
  if (index < 0) throw ArgumentError.value(pathId, 'pathId', 'Unknown path.');
  final target = index + direction;
  if (target < 0 || target >= ordered.length) return policy;
  final first = ordered[index];
  final second = ordered[target];
  return policy.copyWith(
    paths: [
      for (final path in policy.paths)
        if (path.id == first.id)
          path.copyWith(priority: second.priority)
        else if (path.id == second.id)
          path.copyWith(priority: first.priority)
        else
          path,
    ],
  );
}

RoutingPolicy reconnectPath(
  RoutingPolicy policy,
  String pathId,
  ExitKind exit, {
  String? profileId,
}) {
  final path = policy.paths.firstWhere(
    (path) => path.id == pathId,
    orElse: () => throw const FormatException('Unknown routing path.'),
  );
  final analysis = analyzePath(path);
  if (analysis.processor case final processor?) {
    final next = setZapretNode(
      policy,
      ZapretNode(
        id: processor.id,
        name: processor.label,
        exit: exit,
        profileId: profileId,
      ),
    );
    validatePolicy(next);
    return next;
  }
  final previous = analysis.exit;
  final replacement = GraphNode(
    id: previous.id,
    kind: NodeKind.exit,
    label: exit == ExitKind.vless
        ? 'VLESS proxy'
        : exit == ExitKind.direct
        ? 'Direct'
        : 'Block',
    exit: exit,
    profileId: exit == ExitKind.vless ? profileId : null,
  );
  final changed = RoutePath(
    id: path.id,
    name: path.name,
    enabled: path.enabled,
    priority: path.priority,
    nodes: [
      for (final node in path.nodes)
        node.id == previous.id ? replacement : node,
    ],
    edges: path.edges,
  );
  final next = policy.copyWith(
    paths: [
      for (final item in policy.paths) item.id == pathId ? changed : item,
    ],
  );
  validatePolicy(next);
  return next;
}

class RouteAnalysis {
  const RouteAnalysis(
    this.selector,
    this.processor,
    this.exit,
    this.displayNodes,
  );
  final GraphNode selector;
  final GraphNode? processor;
  final GraphNode exit;
  final List<GraphNode> displayNodes;
}

bool _validDomain(String input) {
  if (input.length > 253) return false;
  return RegExp(
    r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$',
    caseSensitive: false,
  ).hasMatch(input);
}

bool _validIp(String input) {
  return parseIpAddress(input) != null;
}

bool isValidCondition(Condition condition) {
  final value = condition.value.trim();
  switch (condition.kind) {
    case ConditionKind.domain:
    case ConditionKind.domainSuffix:
      return _validDomain(value);
    case ConditionKind.ip:
      return _validIp(value);
    case ConditionKind.cidr:
      final parts = value.split('/');
      if (parts.length != 2 || !_validIp(parts[0])) return false;
      final prefix = int.tryParse(parts[1]);
      return prefix != null &&
          prefix >= 0 &&
          prefix <= (parts[0].contains(':') ? 128 : 32);
    case ConditionKind.geosite:
    case ConditionKind.geoip:
      return RegExp(
        r'^[a-z0-9][a-z0-9-]{0,79}$',
        caseSensitive: false,
      ).hasMatch(value);
    case ConditionKind.serviceGroup:
      return serviceGroupById(value) != null;
    case ConditionKind.protocol:
      return const {'http', 'tls', 'quic', 'bittorrent'}.contains(value);
    case ConditionKind.process:
      return RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_. -]{0,127}$').hasMatch(value);
  }
}

RouteAnalysis analyzePath(RoutePath path) {
  if (path.id.isEmpty || path.name.trim().isEmpty || path.priority < 0) {
    throw FormatException('Path needs an ID, name, and non-negative priority.');
  }
  final ids = path.nodes.map((node) => node.id).toSet();
  if (ids.length != path.nodes.length || ids.contains('')) {
    throw FormatException('Path ${path.name} has duplicate or empty node IDs.');
  }
  final sources = path.nodes
      .where((node) => node.kind == NodeKind.source)
      .toList();
  final selectors = path.nodes
      .where((node) => node.kind == NodeKind.selector)
      .toList();
  final processors = path.nodes
      .where((node) => node.kind == NodeKind.processor)
      .toList();
  final exits = path.nodes.where((node) => node.kind == NodeKind.exit).toList();
  if (sources.length != 1 ||
      selectors.length != 1 ||
      processors.length > 1 ||
      exits.length != 1) {
    throw FormatException(
      'Path ${path.name} needs one source, selector, and exit, and at most one processor.',
    );
  }
  final selector = selectors.single;
  final processor = processors.isEmpty ? null : processors.single;
  final exit = exits.single;
  if (selector.conditions.isEmpty ||
      selector.conditions.any((condition) => !isValidCondition(condition))) {
    throw FormatException('Path ${path.name} has an invalid selector.');
  }
  final dimensions = selector.conditions
      .map((condition) => condition.kind.dimension)
      .toSet();
  if (dimensions.length != selector.conditions.length) {
    throw FormatException(
      'Path ${path.name} has an AND list Xray cannot express faithfully.',
    );
  }
  if (processor != null &&
      (processor.processor != 'zapret' ||
          (exit.exit != ExitKind.direct && exit.exit != ExitKind.vless))) {
    throw FormatException(
      'Path ${path.name}: Zapret requires Direct or VLESS proxy.',
    );
  }
  if (exit.exit == ExitKind.vless &&
      (exit.profileId == null || exit.profileId!.isEmpty)) {
    throw FormatException('Path ${path.name}: VLESS exit needs a profile.');
  }
  if (path.edges.length != path.nodes.length - 1) {
    throw FormatException('Path ${path.name} must be a single chain.');
  }
  final incoming = <String, String>{};
  final outgoing = <String, String>{};
  for (final edge in path.edges) {
    if (!ids.contains(edge.from) ||
        !ids.contains(edge.to) ||
        edge.from == edge.to ||
        incoming.containsKey(edge.to) ||
        outgoing.containsKey(edge.from)) {
      throw FormatException('Path ${path.name} has an invalid edge or fork.');
    }
    incoming[edge.to] = edge.from;
    outgoing[edge.from] = edge.to;
  }
  if (incoming.containsKey(sources.single.id)) {
    throw FormatException('Path ${path.name} must start at the PC.');
  }
  final displayNodes = <GraphNode>[sources.single];
  final visited = <String>{sources.single.id};
  while (outgoing.containsKey(displayNodes.last.id)) {
    final nextId = outgoing[displayNodes.last.id]!;
    if (visited.contains(nextId)) {
      throw FormatException('Path ${path.name} contains a cycle.');
    }
    visited.add(nextId);
    displayNodes.add(path.nodes.firstWhere((node) => node.id == nextId));
  }
  if (visited.length != path.nodes.length) {
    throw FormatException('Path ${path.name} has disconnected nodes.');
  }
  final order = displayNodes.map((node) => node.kind).toList();
  final validOrder =
      order.length == 3 &&
          order[0] == NodeKind.source &&
          ((order[1] == NodeKind.selector && order[2] == NodeKind.exit) ||
              (order[1] == NodeKind.exit && order[2] == NodeKind.selector)) ||
      order.length == 4 &&
          order[0] == NodeKind.source &&
          ((order[1] == NodeKind.selector &&
                  order[2] == NodeKind.processor &&
                  order[3] == NodeKind.exit) ||
              (order[1] == NodeKind.processor &&
                  order[2] == NodeKind.exit &&
                  order[3] == NodeKind.selector));
  if (!validOrder) {
    throw FormatException('Path ${path.name} has an unsupported node order.');
  }
  return RouteAnalysis(selector, processor, exit, displayNodes);
}

void validatePolicy(RoutingPolicy policy) {
  if (policy.version != 1) {
    throw const FormatException('Unsupported policy version.');
  }
  if (policy.defaultExit == ExitKind.vless && policy.defaultProfileId == '') {
    throw const FormatException('Other needs a valid proxy profile ID.');
  }
  final ids = <String>{};
  final priorities = <int>{};
  final nodes = <String, ZapretNode>{};
  for (final node in policy.zapretNodes) {
    if (node.id.isEmpty ||
        nodes.containsKey(node.id) ||
        node.name.trim().isEmpty ||
        node.exit == ExitKind.block ||
        (node.exit == ExitKind.vless) != (node.profileId?.isNotEmpty == true)) {
      throw const FormatException(
        'Zapret nodes need a unique ID, name, and a Direct or VLESS proxy exit.',
      );
    }
    nodes[node.id] = node;
  }
  for (final path in policy.paths) {
    if (!ids.add(path.id) || !priorities.add(path.priority)) {
      throw const FormatException('Path IDs and priorities must be unique.');
    }
    final analysis = analyzePath(path);
    final node = nodes[analysis.processor?.id];
    if (node != null &&
        (node.exit != analysis.exit.exit ||
            node.profileId != analysis.exit.profileId ||
            node.name != analysis.processor?.label)) {
      throw const FormatException(
        'A route disagrees with its Zapret node settings.',
      );
    }
  }
}

RoutePath createPath({
  required String name,
  required List<Condition> conditions,
  required ExitKind exit,
  required int priority,
  String? profileId,
  bool zapret = false,
  ZapretNode? zapretNode,
  String? existingId,
}) {
  final id =
      existingId ?? '${DateTime.now().microsecondsSinceEpoch}-${_nextPathId++}';
  final source = GraphNode(
    id: '$id:source',
    kind: NodeKind.source,
    label: 'PC',
  );
  final selector = GraphNode(
    id: '$id:selector',
    kind: NodeKind.selector,
    label: name,
    conditions: conditions,
  );
  final destinationLast =
      conditions.length == 1 &&
      [
        ConditionKind.domain,
        ConditionKind.domainSuffix,
      ].contains(conditions.single.kind);
  final nodes = <GraphNode>[source];
  if (!destinationLast) nodes.add(selector);
  if (zapret || zapretNode != null) {
    nodes.add(
      GraphNode(
        id: zapretNode?.id ?? '$id:zapret',
        kind: NodeKind.processor,
        label: zapretNode?.name ?? 'Zapret',
        processor: 'zapret',
      ),
    );
  }
  nodes.add(
    GraphNode(
      id: '$id:exit',
      kind: NodeKind.exit,
      label: exit == ExitKind.vless
          ? 'VLESS proxy'
          : exit == ExitKind.block
          ? 'Block'
          : 'Direct',
      exit: exit,
      profileId: profileId,
    ),
  );
  if (destinationLast) nodes.add(selector);
  return RoutePath(
    id: id,
    name: name,
    enabled: true,
    priority: priority,
    nodes: nodes,
    edges: [
      for (var i = 1; i < nodes.length; i++)
        GraphEdge(nodes[i - 1].id, nodes[i].id),
    ],
  );
}
