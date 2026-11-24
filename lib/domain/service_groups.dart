class ServiceGroup {
  const ServiceGroup(this.id, this.name, this.domainSuffixes);

  final String id;
  final String name;
  final List<String> domainSuffixes;
}

// A deliberately bounded, versioned subset of the pinned Flowseal host lists.
const serviceGroups = <ServiceGroup>[
  ServiceGroup('discord', 'Discord', [
    'discord.com',
    'discord.gg',
    'discord.media',
    'discordapp.com',
    'discordapp.net',
    'discordcdn.com',
  ]),
  ServiceGroup('youtube', 'YouTube', [
    'youtube.com',
    'youtu.be',
    'youtube-nocookie.com',
    'googlevideo.com',
    'ytimg.com',
  ]),
];

ServiceGroup? serviceGroupById(String id) {
  for (final group in serviceGroups) {
    if (group.id == id) return group;
  }
  return null;
}
