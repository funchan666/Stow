import 'dart:math' as math;

typedef Json = Map<String, dynamic>;

class Issue implements Exception {
  final String message;
  const Issue(this.message);
  static const invalid = Issue(
    'The service returned incomplete data. Try again.',
  );
  static const refresh = Issue('Refresh your drive to check access.');
  static const locked = Issue(
    'This file is locked. Free up space or upgrade to open it.',
  );
  static const unsaved = Issue('Save this file to My drive first.');
  static const space = Issue(
    'Not enough cloud space. Free up space and try again.',
  );
  static const cancelled = Issue('Transfer stopped.');
}

Json mapOf(dynamic raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : throw Issue.invalid;
Json fields(dynamic value) => value is Map ? mapOf(value) : {};
List<Json> rows(dynamic value) =>
    value is List ? value.map(mapOf).toList() : throw Issue.invalid;
String? text(dynamic raw) {
  if (raw is num) return raw.toString();
  return raw is String && raw.trim().isNotEmpty ? raw : null;
}

String requiredText(dynamic value) => text(value) ?? (throw Issue.invalid);
int? count(dynamic raw) {
  final n = int.tryParse(text(raw) ?? '', radix: 10);
  return n != null && n >= 0 ? n : null;
}

int requiredCount(dynamic raw) => count(raw) ?? (throw Issue.invalid);
bool? flag(dynamic value) => switch (value) {
  true || 1 || '1' || 'true' => true,
  false || 0 || '0' || 'false' => false,
  _ => null,
};

String? https(dynamic v) {
  if (v is! String || v.contains(RegExp(r'\s'))) return null;
  final uri = Uri.tryParse(v);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty)
    return null;
  return v;
}

String? code(dynamic v) {
  var s = text(v);
  if (s == null) return null;
  if (https(s) != null) s = Uri.parse(s).pathSegments.lastOrNull;
  if (s == null ||
      s == '.' ||
      s == '..' ||
      !RegExp(r'^[A-Za-z0-9_~.-]{1,256}$').hasMatch(s))
    return null;
  return s;
}

String? searchCode(dynamic value) {
  final raw = text(value)?.trim();
  if (raw == null || raw.contains(RegExp(r'\s'))) return null;
  if (!raw.contains('/')) return code(raw);
  try {
    final uri = Uri.parse(raw.contains('://') ? raw : 'https://$raw');
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    if (uri.scheme == 'stow' && uri.host == 'open' && !uri.hasPort) {
      return code(uri.queryParameters['link']);
    }
    if (uri.scheme != 'https') return null;
    return code(uri.queryParameters['link']) ??
        code(uri.pathSegments.where((part) => part.isNotEmpty).lastOrNull);
  } on FormatException {
    return null;
  }
}

DateTime? dateOf(dynamic value) {
  final n = count(value);
  if (n != null) {
    if (n > 8640000000000000) return null;
    return DateTime.fromMillisecondsSinceEpoch(n > 10000000000 ? n : n * 1000);
  }
  var s = text(value);
  if (s == null) return null;
  if (!RegExp(r'([Zz]|[+-]\d\d:?\d\d)$').hasMatch(s)) s += '+08:00';
  return DateTime.tryParse(s)?.toLocal();
}

int sumBytes(Iterable<int?> values) {
  var sum = 0;
  for (final value in values) {
    if (value == null || value < 0 || sum > 0x7fffffffffffffff - value)
      throw Issue.refresh;
    sum += value;
  }
  return sum;
}

String bytes(int? amount) {
  if (amount == null) return '—';
  var size = amount.toDouble();
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB', 'EB'];
  var i = 0;
  while (size >= 1000 && i < units.length - 1) {
    size /= 1000;
    i++;
  }
  final digits = size >= 100 || size == size.truncateToDouble() ? 0 : 1;
  return size.toStringAsFixed(digits) + ' ' + units[i];
}

class Entry {
  Entry({
    required this.id,
    required this.name,
    this.folder = false,
    this.node,
    this.parent,
    this.flowId,
    this.source,
    this.virtual,
    this.aliases = const {},
    this.size,
    this.date,
    this.file,
    this.previewFile,
    this.stream,
    this.cover,
    this.coverHint,
    this.personal = false,
    this.mime,
    this.isMovie = false,
    this.local,
    this.sort,
    this.token,
  });
  final String id, name;
  final int? node, parent;
  final bool folder, personal;
  bool isMovie;
  final String? flowId, source, virtual, mime, local, sort, token, coverHint;
  final Set<String> aliases;
  final DateTime? date;
  String? file, previewFile, stream, cover;
  int? size;
  String get starKey => token ?? id;
  bool get offline => local?.startsWith('Offline/') == true;
  bool get device => local?.startsWith('Local/') == true;
  String get ext =>
      name.contains('.') ? name.split('.').last.toLowerCase() : '';
  String? get lookup => source ?? virtual ?? coverHint;
  static const _videoTypes = {
    'mp4',
    'mov',
    'avi',
    'mkv',
    'webm',
    'm3u8',
    'm4v',
    'mpeg',
    'mpg',
    '3gp',
    'ts',
  };
  bool get video =>
      !folder &&
      (isMovie ||
          stream != null ||
          mime?.startsWith('video/') == true ||
          _videoTypes.contains(ext) ||
          (offline && _videoTypes.contains(local!.split('.').last.toLowerCase())));
  bool get audio =>
      !folder &&
      (mime?.startsWith('audio/') == true ||
          {
            'mp3',
            'm4a',
            'aac',
            'flac',
            'wav',
            'aiff',
            'caf',
            'ogg',
            'opus',
            'alac',
          }.contains(ext));
  bool get photo =>
      !folder &&
      (mime?.startsWith('image/') == true ||
          {
            'heic',
            'heif',
            'png',
            'jpeg',
            'jpg',
            'gif',
            'webp',
            'bmp',
            'tiff',
            'tif',
            'avif',
          }.contains(ext));
  String get art {
    if (folder) return 'PineFolder';
    if (video) return 'PaperMovie';
    if (audio) return 'PaperSound';
    if (photo) return 'PaperPhoto';
    return switch (ext) {
      'pdf' => 'PaperPDF',
      'zip' || 'tar' || 'rar' || '7z' || 'gz' => 'PaperArchive',
      'csv' || 'xlsx' || 'xls' || 'numbers' => 'PaperGrid',
      'doc' || 'docx' || 'rtf' || 'pages' || 'txt' || 'md' => 'PaperType',
      _ => 'PaperPlain',
    };
  }

  factory Entry.read(
    Json raw, {
    bool cloud = false,
    bool hit = false,
    String? fallback,
  }) {
    final ad = fields(raw['advertisementInfo']),
        extra = fields(raw['extraInfo']);
    final end = dateOf(ad['expireTime']);
    if (end != null && !end.isAfter(DateTime.now()))
      throw const Issue('This link has expired.');
    final row = raw['netDiskInfo'] is Map ? mapOf(raw['netDiskInfo']) : raw;
    final link = hit ? searchCode : code;
    final outerLanding = hit && !identical(raw, row)
        ? link(raw['landingPage'])
        : null;
    final landing = link(row['landingPage']) ?? outerLanding;
    final save =
        code(row['flow_virtual_net_disk']) ??
        code(raw['flow_virtual_net_disk']) ??
        landing;
    final own = link(row['externalLinks']);
    final external = link(raw['externalLinks']);
    final shortLinks = [
      for (final fields in [raw, row]) ...[
        link(fields['shortLink']),
        link(fields['shortlink']),
      ],
    ].whereType<String>();
    final aliases = <String?>{
      save,
      own,
      landing,
      outerLanding,
      external,
      ...shortLinks,
      link(extra['externalLinks']),
      link(ad['externalLinks']),
    }.whereType<String>().toSet();
    if (fallback != null && aliases.isNotEmpty && !aliases.contains(fallback))
      throw Issue.invalid;
    final node = cloud ? requiredCount(row['id']) : null;
    final parent = cloud ? requiredCount(row['parentId']) : null;
    final folder =
        flag(row['isFolder']) ??
        flag(raw['isFolder']) ??
        (hit ? false : throw Issue.invalid);
    final shareCode = hit
        ? shortLinks.firstOrNull ?? landing ?? own ?? external
        : landing ?? shortLinks.firstOrNull;
    final source = cloud
        ? own
        : (fallback ??
              shareCode ??
              save ??
              own ??
              aliases.firstOrNull);
    final key = node?.toString() ?? source ?? text(row['id']);
    var name =
        text(row['customName']) ??
        text(row['name']) ??
        text(row['videoName']) ??
        text(raw['videoName']) ??
        text(raw['name']) ??
        text(raw['folderName']) ??
        text(extra['channelName']);
    if (node == 0 || key == null || (name == null && !hit)) throw Issue.invalid;
    if (!cloud && name == 'ROOT') name = text(raw['folderName']);
    final originals = [
      'originUrl',
      'fileUrl',
    ].map((k) => https(row[k])).whereType<String>();
    final preview = https(row['previewUrl']);
    final addresses = [...originals, ?preview];
    bool playlist(String s) =>
        Uri.parse(s).path.toLowerCase().endsWith('.m3u8');
    final kind = count(row['videoType']) ?? count(raw['videoType']);
    final movie =
        {1, 2, 4}.contains(kind) ||
        addresses.any((s) {
          final path = Uri.parse(s).path.toLowerCase();
          return path.contains('.') &&
              _videoTypes.contains(path.split('.').last);
        }) ||
        [row, raw].any(
          (m) => text(m['videoId']) != null || text(m['videoName']) != null,
        );
    final entry = Entry(
      id: (cloud ? 'cloud:' : 'share:') + key,
      name: name ?? 'Shared files',
      folder: folder,
      node: node,
      parent: parent,
      flowId: cloud ? text(row['flowNetDiskId']) : null,
      source: source,
      virtual: save,
      coverHint: cloud && !folder ? code(raw['externalLinks']) : null,
      aliases: aliases,
      size: count(
        row['fileSize'] ??
            (cloud && (raw['id'] == null || count(raw['id']) == node)
                ? raw['fileSize']
                : null),
      ),
      date: dateOf(row['createTime']),
      mime: (text(row['mimeType']) ?? text(raw['mimeType']))?.toLowerCase(),
      sort: text(extra['sortOrder']),
      file: originals.where((s) => !playlist(s)).firstOrNull,
      previewFile: preview != null && !playlist(preview) ? preview : null,
      stream: https(row['m3u8Url']) ?? addresses.where(playlist).firstOrNull,
      isMovie: movie,
      personal:
          cloud &&
          folder &&
          own == null &&
          text(row['flowNetDiskId']) == null &&
          count(row['childrenSyncStatus']) != 1,
    );
    if (entry.video) {
      final keys = [
        'coverImage',
        if (kind == 2) 'shortCover',
        'cover',
        if (kind != 2) 'shortCover',
        'videoCover',
        'coverUrl',
      ];
      entry.cover = keys
          .map((k) => https(row[k]) ?? https(raw[k]))
          .whereType<String>()
          .firstOrNull;
    }
    return entry;
  }

  static const epoch = 978307200;
  factory Entry.stored(Json m) {
    final seconds = m['date'] as num?;
    return Entry(
      id: requiredText(m['id']),
      name: requiredText(m['name']),
      node: count(m['node']),
      parent: count(m['parent']),
      flowId: text(m['flowId']),
      folder: m['folder'] == true,
      personal: m['personal'] == true,
      source: text(m['source']),
      virtual: text(m['virtual']),
      mime: text(m['mime']),
      size: count(m['size']),
      isMovie: m['isMovie'] == true,
      cover: https(m['cover']),
      local: text(m['local']),
      token: text(m['token']),
      aliases: ((m['aliases'] as List?) ?? []).cast<String>().toSet(),
      sort: text(m['sort']),
      date: seconds == null
          ? null
          : DateTime.fromMicrosecondsSinceEpoch(
              ((seconds + epoch) * 1000000).round(),
            ),
    );
  }
  Json stored() => {
    'id': id,
    'name': name,
    'node': node,
    'parent': parent,
    if (flowId != null) 'flowId': flowId,
    'folder': folder,
    'personal': personal,
    'source': source,
    'virtual': virtual,
    'mime': mime,
    'size': size,
    'local': local,
    'isMovie': video,
    if (video && cover != null) 'cover': cover,
    'aliases': aliases.toList(),
    'sort': sort,
    'token': token,
    if (date != null) 'date': date!.microsecondsSinceEpoch / 1000000 - epoch,
  };
}

class Storage {
  final locked = <int>{};
  int? used, available;
  Storage(Map<int, Entry> index, int? capacity) {
    final roots = <int, int>{};
    for (final item in index.values.where((e) => !e.personal)) {
      var root = item.node!, parent = item.parent!;
      final seen = {root};
      while (parent != 0) {
        final ancestor = index[parent];
        if (!seen.add(parent) || ancestor == null) {
          locked.addAll(index.keys);
          return;
        }
        if (!ancestor.personal) root = parent;
        parent = ancestor.parent!;
      }
      roots[item.node!] = root;
    }
    final units = roots.values.toSet().map((n) => index[n]!).toList()
      ..sort((a, b) {
        final order = (a.date?.millisecondsSinceEpoch ?? 0).compareTo(
          b.date?.millisecondsSinceEpoch ?? 0,
        );
        return order == 0 ? a.node!.compareTo(b.node!) : order;
      });
    try {
      used = sumBytes(units.map((e) => e.size));
    } on Issue {
      locked.addAll(roots.keys);
      return;
    }
    if (capacity == null) {
      locked.addAll(roots.keys);
      return;
    }
    available = math.max(0, capacity - used!);
    var left = capacity;
    final blocked = <int>{};
    for (final unit in units) {
      if (blocked.isNotEmpty || unit.size! > left) {
        blocked.add(unit.node!);
      } else {
        left -= unit.size!;
      }
    }
    for (final entry in roots.entries) {
      if (blocked.contains(entry.value)) locked.add(entry.key);
    }
  }
}
