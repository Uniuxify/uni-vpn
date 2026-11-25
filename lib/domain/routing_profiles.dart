import 'policy.dart';

const legacyRoutingProfileId = 'current-routing';

class NamedRoutingProfile {
  const NamedRoutingProfile({
    required this.id,
    required this.name,
    required this.policy,
  });

  final String id;
  final String name;
  final RoutingPolicy policy;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'policy': policy.toJson(),
  };

  factory NamedRoutingProfile.fromJson(Map<String, dynamic> json) =>
      NamedRoutingProfile(
        id: json['id'] as String,
        name: json['name'] as String,
        policy: RoutingPolicy.fromJson(json['policy'] as Map<String, dynamic>),
      );
}

class RoutingProfiles {
  RoutingProfiles({
    required this.activeId,
    required List<NamedRoutingProfile> profiles,
  }) : profiles = List.unmodifiable(profiles) {
    final ids = <String>{};
    final names = <String>{};
    for (final profile in profiles) {
      final name = profile.name.trim();
      if (profile.id.isEmpty ||
          !ids.add(profile.id) ||
          name.isEmpty ||
          name.length > 60 ||
          name != profile.name ||
          !names.add(name.toLowerCase())) {
        throw const FormatException(
          'Routing profiles need unique IDs and names of 1–60 characters.',
        );
      }
      validatePolicy(profile.policy);
    }
    if (!ids.contains(activeId)) {
      throw const FormatException('The selected routing profile is missing.');
    }
  }

  final String activeId;
  final List<NamedRoutingProfile> profiles;
  NamedRoutingProfile get active =>
      profiles.firstWhere((profile) => profile.id == activeId);

  RoutingProfiles select(String id) =>
      RoutingProfiles(activeId: id, profiles: profiles);

  RoutingProfiles add(String name) {
    var suffix = profiles.length + 1;
    while (profiles.any((profile) => profile.id == 'routing-$suffix')) {
      suffix++;
    }
    final profile = NamedRoutingProfile(
      id: 'routing-$suffix',
      name: name.trim(),
      policy: const RoutingPolicy(),
    );
    return RoutingProfiles(
      activeId: profile.id,
      profiles: [...profiles, profile],
    );
  }

  RoutingProfiles replaceActive(RoutingPolicy policy) => RoutingProfiles(
    activeId: activeId,
    profiles: [
      for (final profile in profiles)
        if (profile.id == activeId)
          NamedRoutingProfile(
            id: profile.id,
            name: profile.name,
            policy: policy,
          )
        else
          profile,
    ],
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'activeId': activeId,
    'profiles': profiles.map((profile) => profile.toJson()).toList(),
  };

  factory RoutingProfiles.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('Unsupported routing profiles version.');
    }
    return RoutingProfiles(
      activeId: json['activeId'] as String,
      profiles: [
        for (final profile in json['profiles'] as List)
          NamedRoutingProfile.fromJson(profile as Map<String, dynamic>),
      ],
    );
  }
}
