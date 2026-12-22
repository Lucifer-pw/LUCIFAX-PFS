import 'dart:typed_data';

class FileDropListener {
  final Function(Uint8List bytes, String fileName) onFileDropped;
  final Function(bool isDraggingOver)? onDragStateChanged;
  final bool allowPdf;

  FileDropListener({
    required this.onFileDropped,
    this.onDragStateChanged,
    this.allowPdf = false,
  });

  void dispose() {}
}
