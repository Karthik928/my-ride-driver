import 'package:flutter/foundation.dart';

/// One image chosen from the camera or gallery. Web has no usable file path,
/// so those platforms carry [bytes] instead.
class PickedFileInfo {
  final String path;
  final String name;
  final Uint8List? bytes;

  const PickedFileInfo({required this.path, required this.name, this.bytes});
}
