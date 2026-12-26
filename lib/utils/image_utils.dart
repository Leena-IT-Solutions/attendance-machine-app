import 'dart:io';
import 'dart:isolate';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;

/// Parameter class to pass necessary data to the background isolate.
/// Since `CameraImage` has platform-specific references and cannot easily
/// cross isolate boundaries on all systems, we extract the raw bytes and dimensions.
class YUVConversionParams {
  final int width;
  final int height;
  final List<Uint8List> planeBytes;
  final List<int> planeBytesPerRow;
  final List<int?> planeBytesPerPixel;
  final double boundingBoxLeft;
  final double boundingBoxTop;
  final double boundingBoxRight;
  final double boundingBoxBottom;
  final int sensorOrientation;
  final bool isFrontCamera;
  final bool isIOS;

  YUVConversionParams({
    required this.width,
    required this.height,
    required this.planeBytes,
    required this.planeBytesPerRow,
    required this.planeBytesPerPixel,
    required this.boundingBoxLeft,
    required this.boundingBoxTop,
    required this.boundingBoxRight,
    required this.boundingBoxBottom,
    required this.sensorOrientation,
    required this.isFrontCamera,
    required this.isIOS,
  });
}

class ImageUtils {
  /// Converts a [CameraImage] into a properly packed [InputImage] for Google ML Kit.
  ///
  /// Fixes the Medium resolution (720x480) failure on Android where hardware ISPs
  /// pad `bytesPerRow` to a multiple of 64 (e.g. 768 bytes for width 720).
  /// ML Kit's `InputImage.fromByteArray(..., NV21)` ignores `bytesPerRow` and requires
  /// tightly-packed rows (`stride == width`) plus interleaved `V, U` chroma pairs.
  static InputImage? cameraImageToInputImage(
    CameraImage image,
    CameraDescription camera,
  ) {
    final rotation = InputImageRotationValue.fromRawValue(
      camera.sensorOrientation,
    );
    if (rotation == null || image.planes.isEmpty) return null;

    final int width = image.width;
    final int height = image.height;

    if (Platform.isIOS) {
      final plane = image.planes.first;
      return InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(width.toDouble(), height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.bgra8888,
          bytesPerRow: plane.bytesPerRow,
        ),
      );
    }

    final Uint8List nv21Bytes = _packCameraImageToNv21(image);
    return InputImage.fromBytes(
      bytes: nv21Bytes,
      metadata: InputImageMetadata(
        size: Size(width.toDouble(), height.toDouble()),
        rotation: rotation,
        format: InputImageFormat.nv21,
        bytesPerRow: width,
      ),
    );
  }

  /// Packs 1-, 2-, or 3-plane YUV420 [CameraImage] buffers into a tightly-packed
  /// NV21 buffer (`width * height + 2 * (width ~/ 2) * (height ~/ 2)` bytes),
  /// stripping any hardware row-stride padding (such as 768 -> 720 on Medium preset).
  static Uint8List _packCameraImageToNv21(CameraImage image) {
    final int width = image.width;
    final int height = image.height;
    final int ySize = width * height;
    final int uvWidth = width >> 1;
    final int uvHeight = height >> 1;
    final int uvSize = uvWidth * uvHeight * 2;
    final int totalSize = ySize + uvSize;

    final planes = image.planes;
    final yPlane = planes[0];
    final Uint8List yBytes = yPlane.bytes;
    final int yRowStride = yPlane.bytesPerRow;

    // 1-plane already packed NV21 fast path
    if (planes.length == 1 && yRowStride == width && yBytes.length >= totalSize) {
      return yBytes.length == totalSize
          ? yBytes
          : Uint8List.sublistView(yBytes, 0, totalSize);
    }

    final Uint8List nv21 = Uint8List(totalSize);

    // 1. Copy Y luminance plane, stripping row-stride padding when yRowStride > width
    if (yRowStride == width && yBytes.length >= ySize) {
      nv21.setRange(0, ySize, yBytes, 0);
    } else {
      int dstOffset = 0;
      int srcOffset = 0;
      for (int row = 0; row < height; row++) {
        final int available = yBytes.length - srcOffset;
        if (available <= 0) break;
        final int copyLen = available < width ? available : width;
        nv21.setRange(dstOffset, dstOffset + copyLen, yBytes, srcOffset);
        dstOffset += width;
        srcOffset += yRowStride;
      }
    }

    // 2. Copy and interleave VU chroma plane (NV21 = V, U, V, U...)
    if (planes.length == 2) {
      final uvPlane = planes[1];
      final Uint8List uvBytes = uvPlane.bytes;
      final int uvRowStride = uvPlane.bytesPerRow;
      final int rowBytes = uvWidth * 2;

      if (uvRowStride == rowBytes && uvBytes.length >= uvSize) {
        nv21.setRange(ySize, ySize + uvSize, uvBytes, 0);
      } else {
        int dstOffset = ySize;
        int srcOffset = 0;
        for (int row = 0; row < uvHeight; row++) {
          final int available = uvBytes.length - srcOffset;
          if (available <= 0) break;
          final int copyLen = available < rowBytes ? available : rowBytes;
          nv21.setRange(dstOffset, dstOffset + copyLen, uvBytes, srcOffset);
          dstOffset += rowBytes;
          srcOffset += uvRowStride;
        }
      }
    } else if (planes.length >= 3) {
      final uPlane = planes[1];
      final vPlane = planes[2];
      final Uint8List uBytes = uPlane.bytes;
      final Uint8List vBytes = vPlane.bytes;
      final int uRowStride = uPlane.bytesPerRow;
      final int vRowStride = vPlane.bytesPerRow;
      final int uPixelStride = uPlane.bytesPerPixel ?? 1;
      final int vPixelStride = vPlane.bytesPerPixel ?? 1;

      int dst = ySize;
      for (int row = 0; row < uvHeight; row++) {
        final int vRowStart = row * vRowStride;
        final int uRowStart = row * uRowStride;
        for (int col = 0; col < uvWidth; col++) {
          final int vIdx = vRowStart + col * vPixelStride;
          final int uIdx = uRowStart + col * uPixelStride;
          nv21[dst++] = vIdx < vBytes.length ? vBytes[vIdx] : 128;
          nv21[dst++] = uIdx < uBytes.length ? uBytes[uIdx] : 128;
        }
      }
    }

    return nv21;
  }

  /// Converts a [CameraImage] in YUV420 format and crops the face bounding box
  /// asynchronously using a background [Isolate].
  static Future<img.Image> convertAndCropYUV420Async(
    CameraImage image,
    dynamic boundingBox, {
    int sensorOrientation = 90,
    bool isFrontCamera = false,
  }) async {
    final params = YUVConversionParams(
      width: image.width,
      height: image.height,
      planeBytes: image.planes.map((p) => p.bytes).toList(),
      planeBytesPerRow: image.planes.map((p) => p.bytesPerRow).toList(),
      planeBytesPerPixel: image.planes.map((p) => p.bytesPerPixel).toList(),
      boundingBoxLeft: boundingBox.left.toDouble(),
      boundingBoxTop: boundingBox.top.toDouble(),
      boundingBoxRight: boundingBox.right.toDouble(),
      boundingBoxBottom: boundingBox.bottom.toDouble(),
      sensorOrientation: sensorOrientation,
      isFrontCamera: isFrontCamera,
      isIOS: Platform.isIOS,
    );

    return Isolate.run(() => _convertAndCropYUV420Isolate(params));
  }

  /// Synchronous fallback helper for YUV-to-RGB conversion and cropping.
  /// Also updated to fix the iOS NV12 color channel swap bug.
  static img.Image convertAndCropYUV420(
    CameraImage image,
    dynamic boundingBox, {
    int sensorOrientation = 90,
    bool isFrontCamera = false,
  }) {
    final params = YUVConversionParams(
      width: image.width,
      height: image.height,
      planeBytes: image.planes.map((p) => p.bytes).toList(),
      planeBytesPerRow: image.planes.map((p) => p.bytesPerRow).toList(),
      planeBytesPerPixel: image.planes.map((p) => p.bytesPerPixel).toList(),
      boundingBoxLeft: boundingBox.left.toDouble(),
      boundingBoxTop: boundingBox.top.toDouble(),
      boundingBoxRight: boundingBox.right.toDouble(),
      boundingBoxBottom: boundingBox.bottom.toDouble(),
      sensorOrientation: sensorOrientation,
      isFrontCamera: isFrontCamera,
      isIOS: Platform.isIOS,
    );

    return _convertAndCropYUV420Isolate(params);
  }

  /// The internal pixel processing logic that runs inside the isolate.
  static img.Image _convertAndCropYUV420Isolate(YUVConversionParams params) {
    final int width = params.width;
    final int height = params.height;

    int rawLeft = params.boundingBoxLeft.toInt();
    int rawTop = params.boundingBoxTop.toInt();
    int rawRight = params.boundingBoxRight.toInt();
    int rawBottom = params.boundingBoxBottom.toInt();

    // Map bounding box from rotated (upright) space back to raw landscape coordinate space
    if (params.sensorOrientation == 90) {
      rawLeft = params.boundingBoxTop.toInt();
      rawRight = params.boundingBoxBottom.toInt();
      rawTop = height - 1 - params.boundingBoxRight.toInt();
      rawBottom = height - 1 - params.boundingBoxLeft.toInt();
    } else if (params.sensorOrientation == 270) {
      rawLeft = width - 1 - params.boundingBoxBottom.toInt();
      rawRight = width - 1 - params.boundingBoxTop.toInt();
      rawTop = params.boundingBoxLeft.toInt();
      rawBottom = params.boundingBoxRight.toInt();
    } else if (params.sensorOrientation == 180) {
      rawLeft = width - 1 - params.boundingBoxRight.toInt();
      rawRight = width - 1 - params.boundingBoxLeft.toInt();
      rawTop = height - 1 - params.boundingBoxBottom.toInt();
      rawBottom = height - 1 - params.boundingBoxTop.toInt();
    }

    int rawWidth = rawRight - rawLeft;
    int rawHeight = rawBottom - rawTop;

    // Add 10% padding on all sides to avoid extremely tight cuts and match training data
    int paddingX = (rawWidth * 0.10).toInt();
    int paddingY = (rawHeight * 0.10).toInt();

    int left = (rawLeft - paddingX).clamp(0, width - 1);
    int top = (rawTop - paddingY).clamp(0, height - 1);
    int right = (rawRight + paddingX).clamp(0, width - 1);
    int bottom = (rawBottom + paddingY).clamp(0, height - 1);

    int cropWidth = right - left;
    int cropHeight = bottom - top;

    if (cropWidth <= 0 || cropHeight <= 0) {
      return img.Image(width: 1, height: 1);
    }

    final planes = params.planeBytes;
    final int numPlanes = planes.length;

    if (numPlanes == 1 && params.isIOS) {
      // Single-plane BGRA8888 on iOS
      final Uint8List bgra = planes[0];
      final int rowStride = params.planeBytesPerRow[0];
      final int pixelStride = params.planeBytesPerPixel[0] ?? 4;
      final croppedImage = img.Image(width: cropWidth, height: cropHeight);

      for (int y = 0; y < cropHeight; y++) {
        final int rowOffset = (top + y) * rowStride;
        for (int x = 0; x < cropWidth; x++) {
          final int idx = rowOffset + (left + x) * pixelStride;
          if (idx + 2 < bgra.length) {
            final int b = bgra[idx];
            final int g = bgra[idx + 1];
            final int r = bgra[idx + 2];
            croppedImage.setPixelRgb(x, y, r, g, b);
          }
        }
      }

      img.Image rotated = croppedImage;
      if (params.sensorOrientation == 90) {
        rotated = img.copyRotate(croppedImage, angle: 90);
      } else if (params.sensorOrientation == 180) {
        rotated = img.copyRotate(croppedImage, angle: 180);
      } else if (params.sensorOrientation == 270) {
        rotated = img.copyRotate(croppedImage, angle: 270);
      }
      if (params.isFrontCamera) {
        rotated = img.copyFlip(rotated, direction: img.FlipDirection.horizontal);
      }
      return rotated;
    }

    if (numPlanes < 2) {
      debugPrint('--- AI WARNING: Camera sent only 1 plane. ---');
      return img.Image(width: cropWidth, height: cropHeight);
    }

    final yPlane = planes[0];
    final Uint8List uPlane;
    final Uint8List vPlane;

    if (numPlanes == 3) {
      uPlane = planes[1];
      vPlane = planes[2];
    } else {
      // NV21/NV12: both U and V interleaved in plane 1
      uPlane = planes[1];
      vPlane = planes[1];
    }

    final int yRowStride = params.planeBytesPerRow[0];
    final int uRowStride = params.planeBytesPerRow[1];
    final int vRowStride = numPlanes == 3 ? params.planeBytesPerRow[2] : uRowStride;
    final int uPixelStride = params.planeBytesPerPixel[1] ?? 1;
    final int vPixelStride = numPlanes == 3 ? (params.planeBytesPerPixel[2] ?? 1) : uPixelStride;

    final croppedImage = img.Image(width: cropWidth, height: cropHeight);

    for (int y = 0; y < cropHeight; y++) {
      final int actualY = top + y;
      final int uRowOffset = (actualY >> 1) * uRowStride;
      final int vRowOffset = (actualY >> 1) * vRowStride;
      final int yRowOffset = actualY * yRowStride;

      for (int x = 0; x < cropWidth; x++) {
        final int actualX = left + x;
        
        final int yIndex = (yRowOffset + actualX).clamp(0, yPlane.length - 1);
        final int uIndex = (uRowOffset + (actualX >> 1) * uPixelStride).clamp(0, uPlane.length - 1);
        final int vIndex = (vRowOffset + (actualX >> 1) * vPixelStride).clamp(0, vPlane.length - 1);

        final int yp = yPlane[yIndex];

        int up, vp;
        if (numPlanes == 3) {
          up = uPlane[uIndex];
          vp = vPlane[vIndex];
        } else {
          // NV21 or NV12
          final bytes = planes[1];
          if (params.isIOS) {
            // NV12 format on iOS: plane 1 is U, V, U, V...
            up = bytes[uIndex.clamp(0, bytes.length - 1)];
            vp = bytes[(uIndex + 1).clamp(0, bytes.length - 1)];
          } else {
            // NV21 format: plane 1 is V, U, V, U...
            vp = bytes[uIndex.clamp(0, bytes.length - 1)];
            up = bytes[(uIndex + 1).clamp(0, bytes.length - 1)];
          }
        }

        // Standard YUV to RGB integer shift formula
        int r = (yp + (vp * 1436 >> 10) - 179).toInt().clamp(0, 255);
        int g = (yp - (up * 352 >> 10) - (vp * 731 >> 10) + 135).toInt().clamp(0, 255);
        int b = (yp + (up * 1814 >> 10) - 227).toInt().clamp(0, 255);

        croppedImage.setPixelRgb(x, y, r, g, b);
      }
    }

    img.Image rotated = croppedImage;
    if (params.sensorOrientation == 90) {
      rotated = img.copyRotate(croppedImage, angle: 90);
    } else if (params.sensorOrientation == 180) {
      rotated = img.copyRotate(croppedImage, angle: 180);
    } else if (params.sensorOrientation == 270) {
      rotated = img.copyRotate(croppedImage, angle: 270);
    }

    if (params.isFrontCamera) {
      rotated = img.copyFlip(rotated, direction: img.FlipDirection.horizontal);
    }

    return rotated;
  }
}
