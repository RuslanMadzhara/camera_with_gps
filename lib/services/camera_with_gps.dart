import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';

import '../pages/camera_preview_page.dart';

class CameraWithGps {
  static const MethodChannel _channel = MethodChannel('camera_with_gps');

  /// Open the full-screen camera preview.
  /// [allowGallery] — whether to show the gallery button in the camera UI.
  static Future<String?> openCamera(
    BuildContext context, {
    bool allowGallery = true,
  }) async {
    try {
      // Do not block the camera if location permission is denied — the preview
      // page surfaces a warning instead.
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        await Geolocator.requestPermission();
      }

      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        throw Exception('No cameras available on this device.');
      }

      final resultPath = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => CameraPreviewPage(
            cameras: cameras,
            allowGallery: allowGallery,
          ),
        ),
      );

      return resultPath;
    } catch (e) {
      debugPrint('Error opening camera: $e');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to open camera: $e')),
        );
      }
      return null;
    }
  }

  /// Open the camera without gallery access (photo-only flow).
  static Future<String?> openCameraPhotoOnly(BuildContext context) {
    return openCamera(context, allowGallery: false);
  }

  /// Pick an image from the gallery, preserving its EXIF GPS metadata.
  ///
  /// On Android the pick is handled natively (ACTION_PICK on the MediaStore
  /// images collection + `MediaStore.setRequireOriginal()` behind a runtime
  /// `ACCESS_MEDIA_LOCATION` request) so the location tags survive the
  /// Android 10+ media redaction that silently strips GPS from `ImagePicker`
  /// results. If the native pick fails it falls back to [ImagePicker]. iOS and
  /// other platforms use [ImagePicker] directly.
  ///
  /// Note: the returned image is no longer auto-scrubbed — valid GPS is left
  /// intact. Use [removeGps] explicitly if you need to strip it.
  static Future<String?> pickFromGallery() async {
    if (Platform.isAndroid) {
      try {
        // null == user cancelled.
        return await _channel.invokeMethod<String>('pickImageWithGps');
      } on PlatformException catch (e) {
        // Only fall back to ImagePicker when the native picker could not launch
        // at all. Never re-open a second picker after the user already chose an
        // image (e.g. on a copy error) — that caused a double-pick.
        if (e.code == 'NO_PICKER' || e.code == 'NO_ACTIVITY') {
          debugPrint('Native picker unavailable, using ImagePicker: $e');
          try {
            final picker = ImagePicker();
            final picked = await picker.pickImage(source: ImageSource.gallery);
            return picked?.path;
          } catch (e) {
            debugPrint('ImagePicker fallback error: $e');
            return null;
          }
        }
        debugPrint('pickImageWithGps error: $e');
        return null;
      } catch (e) {
        debugPrint('pickFromGallery error: $e');
        return null;
      }
    }

    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery);
      return picked?.path;
    } catch (e) {
      debugPrint('pickFromGallery error: $e');
      return null;
    }
  }

  /// Add GPS EXIF to a saved photo (implemented natively via MethodChannel).
  static Future<bool> addGps({
    required String path,
    required double latitude,
    required double longitude,
  }) async {
    final dynamic result = await _channel.invokeMethod(
      'convertPhoto',
      {
        'path': path,
        'latitude': latitude,
        'longitude': longitude,
      },
    );
    return result == true || (result is String && result.isNotEmpty);
  }

  /// Remove GPS EXIF from a photo — useful if fake coordinates are detected.
  static Future<bool> removeGps({required String path}) async {
    final dynamic result =
        await _channel.invokeMethod('removeGps', {'path': path});
    return result == true || (result is String && result.isNotEmpty);
  }
}
