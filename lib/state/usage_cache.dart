import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'local_file_web.dart' if (dart.library.io) 'cache_file_io.dart';
import 'vault.dart';

/// 电脑已经分批压缩的用量记录。旧插件只有一组全量数据，不带日期摘要。
class UsageSnapshot {
  UsageSnapshot(this.since, this.at, this.days, this.blocks);

  final int since;
  final int at;
  final Map<String, String> days;
  final Map<String, List<String>> blocks;

  Map<String, Object> toJson() => {'since': since, 'at': at, 'days': days, 'blocks': blocks};

  static UsageSnapshot decode(Uint8List bytes) {
    final data = jsonDecode(utf8.decode(bytes)) as Map;
    final days = Map<String, String>.from(data['days'] as Map);
    final blocks = {
      for (final entry in (data['blocks'] as Map).entries) entry.key as String: List<String>.from(entry.value as List),
    };
    if (!days.keys.every(blocks.containsKey)) throw const FormatException();
    return UsageSnapshot(data['since'] as int, data['at'] as int, days, blocks);
  }
}

Uint8List _encode(UsageSnapshot value) => utf8.encode(jsonEncode(value));

/// 只在收到 done 后整份替换。按配对公钥分文件，删除排在最后一次写入之后。
class UsageCache {
  UsageCache(this.vault, String id) : name = 'usage-${base64Url.encode(utf8.encode(id))}.json';

  final Vault vault;
  final String name;
  UsageSnapshot? value;
  Future<void> _writing = Future.value();
  bool _removed = false;
  late final ready = _read();

  Future<void> _read() async {
    if (!vault.keeps) return;
    try {
      final bytes = await readLocal(name);
      if (bytes != null) value = await compute(UsageSnapshot.decode, bytes);
    } catch (_) {
      // 缺失或损坏时下次取全量，不把记录写进日志。
    }
  }

  Future<void> save(UsageSnapshot next, {bool unchanged = false}) {
    if (_removed) return _writing;
    value = next;
    // 无变化时只更新内存中的扫描时间，避免每隔几秒重写整份记录。
    if (!vault.keeps || unchanged) return _writing;
    return _writing = _writing.then((_) async {
      if (_removed) return;
      try {
        await writeLocal(name, await compute(_encode, next));
      } catch (_) {
        // 磁盘不可用时保留内存里的结果。
      }
    });
  }

  Future<void> remove() async {
    _removed = true;
    await _writing;
    if (vault.keeps) await deleteLocal(name).onError((_, _) {});
  }
}
