import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Fix 25: locked-app icons live as PNG files in the app's cache directory
/// instead of one large base64 string in SharedPreferences, which every
/// native prefs read had to load.
class IconFileCache {
  IconFileCache(this.directory);

  final Directory directory;

  static String _fileNameFor(String pkg) =>
      "${base64Url.encode(utf8.encode(pkg)).replaceAll('=', '')}.png";

  File _fileFor(String pkg) => File("${directory.path}/${_fileNameFor(pkg)}");

  Future<Map<String, Uint8List>> read(Set<String> packages) async {
    final out = <String, Uint8List>{};
    for (final pkg in packages) {
      try {
        final file = _fileFor(pkg);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) out[pkg] = bytes;
        }
      } catch (_) {}
    }
    return out;
  }

  Future<void> write(Map<String, Uint8List> icons) async {
    try {
      await directory.create(recursive: true);
    } catch (_) {
      return;
    }
    for (final entry in icons.entries) {
      try {
        await _fileFor(entry.key).writeAsBytes(entry.value, flush: false);
      } catch (_) {}
    }
  }

  /// Deletes icon files for apps that are no longer locked.
  Future<void> retainOnly(Set<String> packages) async {
    final keep = packages.map(_fileNameFor).toSet();
    try {
      if (!await directory.exists()) return;
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (name.endsWith(".png") && !keep.contains(name)) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }
}
