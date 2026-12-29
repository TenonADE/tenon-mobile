import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'vault.dart';

enum UpdateChannel { stable, beta, alpha }

enum UpdateFailure implements Exception { manifest, size, checksum, package, installer }

class AndroidUpdates extends ChangeNotifier {
  AndroidUpdates(this.vault, Map<String, Object?> saved)
    : channel = UpdateChannel.values.where((c) => c.name == saved['channel']).firstOrNull ?? UpdateChannel.stable,
      automatic = saved['automatic'] == true,
      _lastDay = saved['lastDay'] as String?;

  final Vault vault;
  UpdateChannel channel;
  bool automatic;
  String? _lastDay;
  bool checking = false;

  Future<void> save({UpdateChannel? selected, bool? enabled}) {
    channel = selected ?? channel;
    automatic = enabled ?? automatic;
    notifyListeners();
    return vault.saveUpdates({'channel': channel.name, 'automatic': automatic, 'lastDay': ?_lastDay});
  }

  // 先保存日期再联网，断网或中途退出也不会在同一天反复请求。
  Future<bool> claimStartup(DateTime now) async {
    final day = now.toLocal().toIso8601String().split('T').first;
    if (!automatic || _lastDay == day) return false;
    _lastDay = day;
    await save();
    return true;
  }

  void setChecking(bool value) {
    checking = value;
    notifyListeners();
  }
}

// 与桌面端相同的发布版本子集，运行时的内容摘要不能用作 tag。
class _Version implements Comparable<_Version> {
  _Version(this.name, this.channel, this.order);

  final String name;
  final UpdateChannel channel;
  final List<int> order;

  static final _pattern = RegExp(r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-(alpha|beta)\.([1-9]\d*))?$');

  static _Version? parse(String name) {
    final match = _pattern.firstMatch(name);
    if (match == null) return null;
    final channel = UpdateChannel.values.byName(match[4] ?? 'stable');
    final order = [
      for (final i in [1, 2, 3, 5]) int.tryParse(match[i] ?? '0') ?? -1,
    ];
    if (order.any((n) => n < 0 || n > 9007199254740991)) return null;
    return _Version(name, channel, order..insert(3, -channel.index));
  }

  @override
  int compareTo(_Version other) {
    for (var i = 0; i < order.length; i++) {
      final diff = order[i].compareTo(other.order[i]);
      if (diff != 0) return diff;
    }
    return 0;
  }
}

const _repo = 'TenonADE/tenon-releases';
const _apk = 'Tenon-arm64.apk';

Uri _asset(String version, String name) => Uri.https('github.com', '/$_repo/releases/download/v$version/$name');

class AndroidRelease {
  AndroidRelease._(this.version, this.code, this.size, this.sha256);

  final String version;
  final int code;
  final int size;
  final String sha256;
  Uri get url => _asset(version, _apk);

  static Future<AndroidRelease?> latest(http.Client client, UpdateChannel channel, String installed, int code) async {
    final current = _Version.parse(installed);
    if (current == null) throw UpdateFailure.package;
    _Version? best;
    for (var page = 1; ; page++) {
      final index = Uri.https('api.github.com', '/repos/$_repo/releases', {'per_page': '100', 'page': '$page'});
      final entries = jsonDecode(await client.read(index));
      if (entries is! List) throw UpdateFailure.manifest;
      for (final entry in entries) {
        if (entry case {'tag_name': String tag, 'draft': false, 'prerelease': bool pre, 'assets': List assets}) {
          if (!tag.startsWith('v') || !assets.any((a) => a is Map && a['name'] == _apk)) continue;
          final candidate = _Version.parse(tag.substring(1));
          if (candidate == null || pre != (candidate.channel != UpdateChannel.stable)) continue;
          if (candidate.channel.index > channel.index || candidate.compareTo(current) <= 0) continue;
          if (best == null || candidate.compareTo(best) > 0) best = candidate;
        }
      }
      if (entries.length < 100) break;
    }
    if (best == null) return null;
    final manifest = jsonDecode(await client.read(_asset(best.name, 'manifest.json')));
    if (manifest
        case {
          'version': String version,
          'android': {'name': _apk, 'size': int size, 'sha256': String hash, 'versionCode': int next},
        }
        when version == best.name &&
            size > 0 &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) &&
            next > 0 &&
            next <= 2100000000) {
      if (next <= code) return null;
      return AndroidRelease._(version, next, size, hash);
    }
    throw UpdateFailure.manifest;
  }
}
