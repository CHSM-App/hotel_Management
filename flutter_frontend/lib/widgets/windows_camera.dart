import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

/// Webcam capture on Windows, where image_picker has no camera. Returns the
/// photos taken (empty if cancelled). Single mode closes on the first shot;
/// [multiple] stays open for several cards until Done.
Future<List<XFile>> captureWithWindowsCamera(
  BuildContext context, {
  String title = 'Capture ID',
  bool multiple = false,
}) async {
  final shots = await showDialog<List<XFile>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CameraDialog(title: title, multiple: multiple),
  );
  return shots ?? const [];
}

class _CameraDialog extends StatefulWidget {
  final String title;
  final bool multiple;
  const _CameraDialog({required this.title, required this.multiple});

  @override
  State<_CameraDialog> createState() => _CameraDialogState();
}

class _CameraDialogState extends State<_CameraDialog> {
  /// Kept for the session, so an external webcam is chosen once.
  static String? _lastCamera;

  List<CameraDescription> _cameras = [];
  CameraDescription? _selected;
  int? _id;
  double _ratio = 16 / 9;
  String? _error;
  bool _busy = true;
  final _shots = <XFile>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _cameras = await CameraPlatform.instance.availableCameras();
      if (_cameras.isEmpty) {
        _fail('No camera found. Plug in a webcam and try again.');
        return;
      }
      await _open(
        _cameras.firstWhere(
          (c) => c.name == _lastCamera,
          orElse: () => _cameras.first,
        ),
      );
    } catch (e) {
      _failToOpen(e);
    }
  }

  static const _openError =
      'Could not start the camera. Close other apps using it, and check '
      'Windows Settings > Privacy > Camera.';

  /// The code in brackets tells a missing plugin ("channel-error") apart from
  /// a camera that Windows would not hand over.
  void _failToOpen(Object e) {
    debugPrint('Windows camera: $e');
    final code = e is CameraException ? e.code : e.runtimeType.toString();
    _fail('$_openError ($code)');
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _busy = false;
    });
  }

  Future<void> _open(CameraDescription camera) async {
    setState(() {
      _busy = true;
      _error = null;
      _selected = camera;
    });
    final old = _id;
    _id = null;
    try {
      if (old != null) await CameraPlatform.instance.dispose(old);
      final id = await CameraPlatform.instance.createCameraWithSettings(
        camera,
        const MediaSettings(resolutionPreset: ResolutionPreset.veryHigh),
      );
      final ready = CameraPlatform.instance.onCameraInitialized(id).first;
      await CameraPlatform.instance.initializeCamera(id);
      final event = await ready;
      // The dialog may have been closed while the camera was starting.
      if (!mounted) {
        await CameraPlatform.instance.dispose(id);
        return;
      }
      _lastCamera = camera.name;
      setState(() {
        _id = id;
        _ratio = event.previewWidth / event.previewHeight;
        _busy = false;
      });
    } catch (e) {
      _failToOpen(e);
    }
  }

  Future<void> _capture() async {
    final id = _id;
    if (id == null) return;
    setState(() => _busy = true);
    try {
      final raw = await CameraPlatform.instance.takePicture(id);
      // The plugin saves into the user's Pictures folder; an ID card must not
      // be left lying there, so move it to temp.
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/id-${DateTime.now().microsecondsSinceEpoch}.jpg';
      await File(raw.path).copy(path);
      await File(raw.path).delete();
      if (!mounted) return;
      final shot = XFile(path, mimeType: 'image/jpeg');
      if (!widget.multiple) {
        Navigator.of(context).pop([shot]);
        return;
      }
      setState(() {
        _shots.add(shot);
        _busy = false;
      });
    } catch (_) {
      _fail('Could not capture the photo. Try again.');
    }
  }

  @override
  void dispose() {
    final id = _id;
    if (id != null) CameraPlatform.instance.dispose(id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = _id;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 880,
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            if (_cameras.length > 1)
              DropdownButton<CameraDescription>(
                value: _selected,
                isExpanded: true,
                items: [
                  for (final c in _cameras)
                    DropdownMenuItem(
                      value: c,
                      // The name carries a long device path in <>; hide it.
                      child: Text(c.name.split('<').first.trim()),
                    ),
                ],
                onChanged: _busy ? null : (c) => _open(c!),
              ),
            Expanded(
              child: Center(
                child: _error != null
                    ? Text(_error!, textAlign: TextAlign.center)
                    : id == null
                    ? const CircularProgressIndicator()
                    : AspectRatio(
                        aspectRatio: _ratio,
                        child: CameraPlatform.instance.buildPreview(id),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.multiple && _shots.isNotEmpty
                  ? '${_shots.length} photo${_shots.length == 1 ? '' : 's'} taken'
                  : 'Hold the card flat, fill the frame, avoid glare.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (_error == null)
          FilledButton.icon(
            onPressed: _busy || id == null ? null : _capture,
            icon: const Icon(Icons.photo_camera_outlined, size: 18),
            label: const Text('Capture'),
          ),
        if (widget.multiple && _shots.isNotEmpty)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_shots),
            child: Text('Done (${_shots.length})'),
          ),
      ],
    );
  }
}
