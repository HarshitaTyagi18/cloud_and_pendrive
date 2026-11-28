import 'dart:typed_data';
import 'package:screenshot/screenshot.dart';
import 'package:http/http.dart' as http;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../widgets/video_player_widget.dart';

class ScreenshotService {
  /// Global screenshot controller to capture frame buffers wrapped in the Screenshot widget.
  static final ScreenshotController screenshotController = ScreenshotController();

  /// Captures the current player screen repaint boundary and sends PNG bytes to `/screenshot`.
  static Future<void> captureAndUpload(String screenId) async {
    ui.Image? baseImage;
    ui.Image? compositeImage;
    final Map<int, ui.Image> videoFrames = {};

    try {
      final Uint8List? baseImageBytes = await screenshotController.capture(pixelRatio: 0.8);
      if (baseImageBytes == null) {
        print('[ScreenshotService] Screenshot capture failed: baseImageBytes is null.');
        return;
      }

      try {
        final captured = await VideoFrameRegistry.instance.captureAllFrames();
        videoFrames.addAll(captured);
      } catch (e) {
        print('[ScreenshotService] Video frames capture skipped: $e');
      }

      if (videoFrames.isEmpty) {
        await _upload(screenId, baseImageBytes);
        return;
      }

      // We have video frames to composite
      final ui.Codec baseCodec = await ui.instantiateImageCodec(baseImageBytes);
      final ui.FrameInfo baseFrameInfo = await baseCodec.getNextFrame();
      baseImage = baseFrameInfo.image;

      final ui.PictureRecorder recorder = ui.PictureRecorder();
      final Canvas canvas = Canvas(recorder);

      // Draw the base UI image
      canvas.drawImage(baseImage, Offset.zero, Paint());

      // Composite each active video frame
      for (final entry in videoFrames.entries) {
        final int itemId = entry.key;
        final ui.Image frameImage = entry.value;

        try {
          final GlobalKey? key = VideoFrameRegistry.instance.keyFor(itemId);
          if (key != null && key.currentContext != null) {
            final RenderBox? box = key.currentContext!.findRenderObject() as RenderBox?;
            if (box != null && box.hasSize) {
              final Offset position = box.localToGlobal(Offset.zero);
              final Size size = box.size;

              final Rect videoRect = Rect.fromLTWH(
                position.dx * 0.8,
                position.dy * 0.8,
                size.width * 0.8,
                size.height * 0.8,
              );

              final Rect srcRect = Rect.fromLTWH(0, 0, frameImage.width.toDouble(), frameImage.height.toDouble());
              canvas.drawImageRect(frameImage, srcRect, videoRect, Paint());
            }
          }
        } catch (e) {
          print('[ScreenshotService] Error drawing frame for item $itemId: $e');
        }
      }

      final ui.Picture picture = recorder.endRecording();
      compositeImage = await picture.toImage(baseImage.width, baseImage.height);
      final ByteData? byteData = await compositeImage.toByteData(format: ui.ImageByteFormat.png);

      if (byteData != null) {
        await _upload(screenId, byteData.buffer.asUint8List());
      } else {
        await _upload(screenId, baseImageBytes);
      }
    } catch (e) {
      print('[ScreenshotService] Screenshot capture composite error: $e');
    } finally {
      // Ensure all native image buffers are disposed cleanly to prevent memory leaks
      baseImage?.dispose();
      compositeImage?.dispose();
      for (final frame in videoFrames.values) {
        try {
          frame.dispose();
        } catch (_) {}
      }
    }
  }

  /// Sends the captured binary PNG bytes using multipart/form-data via http.
  static Future<bool> _upload(String screenId, Uint8List bytes) async {
    try {
      final uri = Uri.parse('https://viewsys.co.in/api/player/screenshot');
      final request = http.MultipartRequest('POST', uri);
      request.headers['Accept'] = 'application/json';
      request.fields['screen_id'] = screenId;
      request.files.add(
        http.MultipartFile.fromBytes(
          'image',
          bytes,
          filename: 'screen_${screenId}_${DateTime.now().millisecondsSinceEpoch}.png',
        ),
      );

      final response = await request.send().timeout(const Duration(seconds: 15));
      final responseBody = await response.stream.bytesToString();

      if (response.statusCode == 200) {
        print('Screenshot uploaded successfully via http: $responseBody');
        return true;
      } else {
        print('Screenshot upload failed with status: ${response.statusCode}, Data: $responseBody');
      }
    } catch (e) {
      print('Screenshot upload exception via http: $e');
    }
    return false;
  }
}
