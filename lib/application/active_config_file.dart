import 'dart:io';

class ActiveConfigFile {
  const ActiveConfigFile(this.file);
  final File file;

  Future<void> removeStale() async {
    try {
      await file.delete();
    } on PathNotFoundException {
      return;
    } on FileSystemException {
      throw StateError(
        'Could not remove the temporary Xray configuration. Close any program using it and retry cleanup.',
      );
    }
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
