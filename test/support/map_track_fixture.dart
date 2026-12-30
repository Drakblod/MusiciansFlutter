import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/services/firebase_service.dart';

class TrackPicker extends FilePicker {
  String name = 'demo.wav';
  bool cancel = false;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(withData, isTrue);
    if (cancel) return null;
    return FilePickerResult([
      PlatformFile(
        name: name,
        size: 4,
        bytes: Uint8List.fromList([82, 73, 70, 70]),
      ),
    ]);
  }
}

mixin TrackUploadFixture implements FirebaseService {
  @override
  Future<bool> supportsMapTracks() async => true;

  int audioUploads = 0;
  bool audioFails = false;
  String? audioBand;
  String? audioTitle;
  String? audioInfo;
  @override
  Future<String> uploadMapTrack({
    required Uint8List bytes,
    required String fileName,
    required String contentType,
    required String title,
    required String info,
    String? bandId,
  }) async {
    audioUploads++;
    audioBand = bandId;
    audioTitle = title;
    audioInfo = info;
    expect(contentType, 'audio/wav');
    expect(bytes, [82, 73, 70, 70]);
    if (audioFails) throw StateError('Offline');
    return audioUploads.toString().padLeft(32, '0');
  }
}

TrackPicker installTrackPicker() {
  final picker = TrackPicker();
  FilePicker.platform = picker;
  return picker;
}
