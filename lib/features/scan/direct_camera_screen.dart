import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../models/skin_scan.dart';
import '../../providers/scan_provider.dart';
import '../../services/app_services.dart';
import '../../services/image_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_text_styles.dart';
import '../../theme/app_theme.dart';
import '../analysis/analyzing_screen.dart';
import 'camera_screen.dart';

/// Opens the phone camera straight away and drives the capture → review →
/// analysis flow. Nothing but a loading state is drawn behind the camera.
///
/// Closing the camera without a photo offers the gallery, so uploading an
/// existing picture stays possible.
class DirectCameraScreen extends StatefulWidget {
  const DirectCameraScreen({super.key});

  @override
  State<DirectCameraScreen> createState() => _DirectCameraScreenState();
}

enum _Fallback { camera, gallery, keepPhoto }

class _DirectCameraScreenState extends State<DirectCameraScreen> {
  int _index = 0;

  /// True while stepping through photos that were all taken earlier.
  bool _reviewingAll = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  ScanProvider get _scans => context.read<ScanProvider>();

  /// Loops until the user leaves this screen or the results open.
  Future<void> _run() async {
    final missing = _scans.nextMissingIndex;
    _reviewingAll = missing == null;
    var needsPhoto = missing != null;
    setState(() => _index = missing ?? 0);

    while (mounted) {
      if (needsPhoto && !await _takePhoto()) {
        _leave();
        return;
      }
      if (!mounted) return;

      final outcome = await Navigator.pushNamed(context, AppRoutes.photoReview,
          arguments: ReviewArgs(_scans.current.captureTargets[_index]));
      if (!mounted) return;

      if (outcome == ReviewOutcome.retake) {
        needsPhoto = true;
        continue;
      }
      if (outcome != ReviewOutcome.continued) {
        _leave();
        return;
      }

      final next = _scans.nextMissingIndex;
      if (next != null) {
        needsPhoto = true;
        setState(() => _index = next);
        continue;
      }
      if (_reviewingAll && _index + 1 < _scans.current.captureTargets.length) {
        needsPhoto = false;
        setState(() => _index++);
        continue;
      }

      final retake = await Navigator.pushNamed(context, AppRoutes.analyzing);
      if (!mounted) return;
      if (retake is! RetakeRequest) {
        _leave();
        return;
      }
      // A quality failure names the photo; otherwise start from the first
      // one and let the user step through the rest.
      final failed = _indexOf(retake.image);
      _reviewingAll = failed == null;
      needsPhoto = true;
      setState(() => _index = failed ?? 0);
    }
  }

  /// Closes this page. Opening the results already removes it from the
  /// stack, so it must not pop the page that replaced it.
  void _leave() {
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.pop(context);
    }
  }

  int? _indexOf(ScanImage? image) {
    if (image == null) return null;
    final i = _scans.current.captureTargets.indexOf(image.region);
    return i < 0 ? null : i;
  }

  /// Returns true once the current target has a photo to review.
  Future<bool> _takePhoto() async {
    final images = context.read<AppServices>().image;
    final target = _scans.current.captureTargets[_index];
    var useGallery = false;

    while (mounted) {
      String? path;
      String? error;
      try {
        path = useGallery
            ? await images.pickFromGallery()
            : await images.capturePhoto();
      } on ImageServiceException catch (e) {
        error = e.message;
      }
      if (!mounted) return false;
      if (path != null) {
        // The old photo is only replaced once a new one exists.
        _scans.setImage(target, path);
        return true;
      }

      setState(() => _asking = true);
      final choice = await _askFallback(target, error);
      if (!mounted) return false;
      setState(() => _asking = false);
      if (choice == null) return false;
      if (choice == _Fallback.keepPhoto) return true;
      useGallery = choice == _Fallback.gallery;
    }
    return false;
  }

  Future<_Fallback?> _askFallback(FaceRegion? target, String? error) {
    final hasPhoto = _scans.current.imageFor(target) != null;
    return showModalBottomSheet<_Fallback>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.sm),
              child: Text(
                  error ?? 'No photo taken: ${target?.label ?? 'Full Face'}',
                  style: AppTextStyles.title),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Open camera'),
              onTap: () => Navigator.pop(context, _Fallback.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Upload from Gallery'),
              onTap: () => Navigator.pop(context, _Fallback.gallery),
            ),
            if (hasPhoto)
              ListTile(
                leading: const Icon(Icons.image_outlined),
                title: const Text('Keep current photo'),
                onTap: () => Navigator.pop(context, _Fallback.keepPhoto),
              ),
            ListTile(
              leading: const Icon(Icons.arrow_back),
              title: const Text('Go back'),
              onTap: () => Navigator.pop(context),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final targets = context.watch<ScanProvider>().current.captureTargets;
    final target =
        targets.isEmpty ? null : targets[_index.clamp(0, targets.length - 1)];
    return Scaffold(
      backgroundColor: AppColors.cameraBackground,
      body: _asking
          ? const SizedBox.shrink()
          : Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(color: Colors.white),
                  const SizedBox(height: AppSpacing.lg),
                  Text('Opening camera: ${target?.label ?? 'Full Face'}',
                      style: AppTextStyles.body.copyWith(color: Colors.white)),
                ],
              ),
            ),
    );
  }
}
