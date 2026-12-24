import 'dart:io';

/// The file is deliberately editable by the user and contains plaintext.
abstract interface class PassphraseStore {
  Future<String?> read();
  Future<void> write(String passphrase);
}

class FilePassphraseStore implements PassphraseStore {
  FilePassphraseStore({File? file})
    : file =
          file ??
          File(
            '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}telemetry_passphrase.txt',
          );

  final File file;

  @override
  Future<String?> read() async {
    if (!await file.exists()) return null;
    if (await file.length() > 4096) {
      throw const FormatException('File too large');
    }
    final value = (await file.readAsString())
        .replaceFirst(RegExp(r'^\uFEFF'), '')
        .replaceFirst(RegExp(r'[\r\n]+$'), '');
    return value.trim().isEmpty ? null : value;
  }

  @override
  Future<void> write(String passphrase) async {
    // Write next to the destination so rename does not cross filesystems.
    final temp = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temp.writeAsString(passphrase, flush: true);
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}
