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

  Future<void> write(String content) async {
    await file.writeAsString(content, flush: true);
  }
}
