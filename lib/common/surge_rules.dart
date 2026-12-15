/// Surge's internal rule sets as `rules/ruleset.md` lists them.
const surgeBuiltInRuleSets = {
  'LAN': [
    'DOMAIN-SUFFIX,local',
    'IP-CIDR,0.0.0.0/8',
    'IP-CIDR,10.0.0.0/8',
    'IP-CIDR,100.64.0.0/10',
    'IP-CIDR,127.0.0.0/8',
    'IP-CIDR,169.254.0.0/16',
    'IP-CIDR,172.16.0.0/12',
    'IP-CIDR,192.0.0.0/24',
    'IP-CIDR,192.0.2.0/24',
    'IP-CIDR,192.168.0.0/16',
    'IP-CIDR,224.0.0.0/4',
    'IP-CIDR6,::1/128',
    'IP-CIDR6,fc00::/7',
    'IP-CIDR6,fe80::/10',
  ],
  'SYSTEM': [
    'DOMAIN,api.smoot.apple.com',
    'DOMAIN,captive.apple.com',
    'DOMAIN,xp.apple.com',
    'DOMAIN,configuration.apple.com',
    'DOMAIN,guzzoni.apple.com',
    'DOMAIN,smp-device-content.apple.com',
    'DOMAIN,aod.itunes.apple.com',
    'DOMAIN,mesu.apple.com',
    'DOMAIN,api.smoot.apple.cn',
    'DOMAIN,gs-loc.apple.com',
    'DOMAIN,mvod.itunes.apple.com',
    'DOMAIN,streamingaudio.itunes.apple.com',
    'DOMAIN-SUFFIX,ess.apple.com',
    'DOMAIN-SUFFIX,push-apple.com.akadns.net',
    'DOMAIN-SUFFIX,push.apple.com',
    'DOMAIN-SUFFIX,lcdn-locator.apple.com',
    'DOMAIN-SUFFIX,lcdn-registration.apple.com',
    'DOMAIN-SUFFIX,ls.apple.com',
    'PROCESS-NAME,trustd',
    'PROCESS-NAME,netbiosd',
  ],
};

final _portComparison = RegExp(r'^(>=|=>|<=|=<|>|<)\s*(\d{1,5})$');

/// `>=443` and the like as the range of ports they cover.
String? surgePortRange(String value) {
  final match = _portComparison.firstMatch(value.trim());
  final port = int.tryParse(match?.group(2) ?? '');
  if (match == null || port == null || port > 65535) {
    return null;
  }
  final (low, high) = switch (match.group(1)!) {
    '>=' || '=>' => (port, 65535),
    '>' => (port + 1, 65535),
    '<=' || '=<' => (0, port),
    _ => (0, port - 1),
  };
  return low > high ? null : '$low-$high';
}
