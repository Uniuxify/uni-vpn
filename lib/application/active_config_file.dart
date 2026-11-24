import 'dart:io';

class ActiveConfigFile {
  const ActiveConfigFile(this.file);
  final File file;

  Future<void> removeStale() async {
    if (await file.exists()) await file.delete();
  }

  Future<T> use<T>(
    String content,
    Future<T> Function(String path) action,
  ) async {
    try {
      await file.writeAsString(content, flush: true);
      return await action(file.path);
    } finally {
      await removeStale();
    }
  }
}
